import Accelerate
import Foundation
import ScoreCore

private let fftLog: vDSP_Length = 11
private let fftSize = 1 << fftLog
private let hop = fftSize / 2

private struct ImpulseShape {
    private static let rate = Double(CustomImpulse.sampleRate)
    private static let fadeIn = (0..<hop).map { sin(Float($0) * .pi / Float(2 * hop)) }
    private static let fadeOut = (0..<hop).map { cos(Float($0) * .pi / Float(2 * hop)) }
    private let aux: AuxChannel
    private let delay: Int
    private let frames: Int
    let length: Int

    init(_ aux: AuxChannel, frames: Int) {
        self.aux = aux
        delay = Int((aux.preDelay * Self.rate / 1_000).rounded())
        let early = min(2 * hop, frames)
        self.frames = early + Int((Double(frames - early) * aux.decay).rounded())
        length = frames == 0 ? 0 : delay + self.frames + Int(2 * Self.rate / aux.lowCut)
    }

    func apply(_ channel: [Float]) throws -> [Float] {
        var result = [Float](repeating: 0, count: length)
        let coefficients = filter(aux.lowCut, highPass: true) + filter(aux.highCut, highPass: false)
        guard let setup = vDSP_biquad_CreateSetup(coefficients, 2) else {
            throw AudioFailure("Could not prepare reverb filters.")
        }
        defer { vDSP_biquad_DestroySetup(setup) }
        result.withUnsafeMutableBufferPointer { buffer in
            let start = buffer.baseAddress! + delay
            if frames == channel.count {
                start.update(from: channel, count: frames)
            } else {
                stretch(channel, into: start)
            }
            var state = [Float](repeating: 0, count: 6)
            vDSP_biquad(setup, &state, start, 1, start, 1, vDSP_Length(length - delay))
        }
        return result
    }

    private func filter(_ frequency: Double, highPass: Bool) -> [Double] {
        let k = tan(.pi * frequency / Self.rate)
        let d = 1 + sqrt(2) * k + k * k
        let gain = (highPass ? 1 : k * k) / d
        return [gain, highPass ? -2 * gain : 2 * gain, gain, 2 * (k * k - 1) / d, (1 - sqrt(2) * k + k * k) / d]
    }

    private func stretch(_ samples: [Float], into output: UnsafeMutablePointer<Float>) {
        let early = 2 * hop
        output.update(from: samples, count: early)
        let padded = samples + [Float](repeating: 0, count: 5 * hop)
        padded.withUnsafeBufferPointer { source in
            let diffuse = source.baseAddress! + early
            for offset in stride(from: 0, to: frames - early, by: hop) {
                let first = Int((Double(offset) / aux.decay).rounded())
                let next = Int((Double(offset + hop) / aux.decay).rounded()) - hop
                let n = vDSP_Length(min(hop, frames - early - offset))
                let destination = output + early + offset
                vDSP_vmul(diffuse + first, 1, Self.fadeOut, 1, destination, 1, n)
                vDSP_vma(diffuse + next, 1, Self.fadeIn, 1, destination, 1, destination, 1, n)
            }
        }
    }
}

private final class Spectra {
    let base: UnsafeMutablePointer<Float>
    private let length: Int

    init(_ partitions: Int = 1) {
        length = fftSize * partitions
        base = .allocate(capacity: length)
        base.initialize(repeating: 0, count: length)
    }

    deinit {
        base.deinitialize(count: length)
        base.deallocate()
    }

    func clear() { vDSP_vclr(base, 1, vDSP_Length(length)) }

    subscript(_ partition: Int) -> DSPSplitComplex {
        let real = base + partition * fftSize
        return DSPSplitComplex(realp: real, imagp: real + hop)
    }

    func transform(_ samples: UnsafePointer<Float>, at partition: Int, setup: FFTSetup) {
        var spectrum = self[partition]
        samples.withMemoryRebound(to: DSPComplex.self, capacity: hop) {
            vDSP_ctoz($0, 2, &spectrum, 1, vDSP_Length(hop))
        }
        vDSP_fft_zrip(setup, &spectrum, 1, fftLog, FFTDirection(FFT_FORWARD))
    }

    func accumulate(_ input: DSPSplitComplex, _ kernel: DSPSplitComplex) {
        var x = input, h = kernel, sum = self[0], destination = sum
        let dc = sum.realp[0] + x.realp[0] * h.realp[0]
        let nyquist = sum.imagp[0] + x.imagp[0] * h.imagp[0]
        vDSP_zvma(&x, 1, &h, 1, &sum, 1, &destination, 1, vDSP_Length(hop))
        sum.realp[0] = dc
        sum.imagp[0] = nyquist
    }
}

final class Convolution {
    private let setup: FFTSetup
    private let partitions: Int
    private let kernels: [Spectra]
    private let history: [Spectra]
    private let windows = [Spectra(), Spectra()]
    private let pending = [Spectra(), Spectra()]
    private let sum = Spectra()
    private let time = Spectra()
    private var cursor = 0
    private var filled = 0
    let tailFrames: Int

    static func tailFrames(_ aux: AuxChannel) -> Int {
        ImpulseShape(aux, frames: ImpulseLoader.frameCount(aux)).length
    }

    convenience init(_ aux: AuxChannel) throws {
        let channels = try ImpulseLoader.channels(aux)
        let shape = ImpulseShape(aux, frames: channels[0].count)
        try self.init(channels: channels.map { try shape.apply($0) })
    }

    init(channels: [[Float]]) throws {
        guard let length = channels.first?.count, length > 0, [1, 2, 4].contains(channels.count),
              channels.allSatisfy({ $0.count == length }),
              let setup = vDSP_create_fftsetup(fftLog, FFTRadix(kFFTRadix2)) else {
            throw AudioFailure("Could not prepare the convolution reverb.")
        }
        self.setup = setup
        tailFrames = length
        let count = (length + hop - 1) / hop
        partitions = count
        history = [Spectra(count), Spectra(count)]
        let scratch = Spectra()
        var scale = 1 / Float(4 * fftSize)
        kernels = channels.map { channel in
            let kernel = Spectra(count)
            channel.withUnsafeBufferPointer { data in
                for p in 0..<count {
                    let offset = p * hop
                    let n = min(hop, length - offset)
                    if n < hop { scratch.clear() }
                    vDSP_vsmul(data.baseAddress! + offset, 1, &scale, scratch.base, 1, vDSP_Length(n))
                    kernel.transform(scratch.base, at: p, setup: setup)
                }
            }
            return kernel
        }
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    func reset() {
        for channel in 0..<2 {
            history[channel].clear()
            windows[channel].clear()
        }
        cursor = 0
        filled = 0
    }

    func process(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, count: Int) {
        var offset = 0
        while offset < count {
            let n = min(count - offset, hop - filled)
            for input in 0..<2 {
                let window = windows[input].base
                let source = input == 0 ? left : right
                (window + hop + filled).update(from: source + offset, count: n)
                history[input].transform(window, at: cursor, setup: setup)
            }
            render(0, into: left + offset, count: n)
            render(1, into: right + offset, count: n)
            filled += n
            offset += n
            if filled == hop {
                for input in 0..<2 {
                    let window = windows[input].base
                    window.update(from: window + hop, count: hop)
                    vDSP_vclr(window + hop, 1, vDSP_Length(hop))
                }
                filled = 0
                cursor = (cursor + 1) % partitions
            }
        }
    }

    private func render(_ output: Int, into destination: UnsafeMutablePointer<Float>, count: Int) {
        let prior = pending[output]
        if filled == 0 {
            prior.clear()
            for input in 0..<2 where input == output || kernels.count == 4 {
                let kernel = path(input, output)
                let source = history[input]
                for p in 1..<partitions {
                    let past = (cursor + partitions - p) % partitions
                    prior.accumulate(source[past], kernel[p])
                }
            }
        }
        sum.base.update(from: prior.base, count: fftSize)
        for input in 0..<2 where input == output || kernels.count == 4 {
            sum.accumulate(history[input][cursor], path(input, output)[0])
        }
        var result = sum[0]
        vDSP_fft_zrip(setup, &result, 1, fftLog, FFTDirection(FFT_INVERSE))
        time.base.withMemoryRebound(to: DSPComplex.self, capacity: hop) {
            vDSP_ztoc(&result, 1, $0, 2, vDSP_Length(hop))
        }
        destination.update(from: time.base + hop + filled, count: count)
    }

    private func path(_ input: Int, _ output: Int) -> Spectra {
        switch kernels.count {
        case 1: return kernels[0]
        case 2: return kernels[output]
        default: return kernels[input * 2 + output]
        }
    }
}
