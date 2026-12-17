import AVFoundation
import Accelerate
import Combine

struct MasterBlock {
    struct Channel {
        var peak: Float = 0
        var clipped = false
    }

    var left = Channel()
    var right = Channel()
    var clippedSamples = 0

    static func process(_ buffer: AVAudioPCMBuffer, remaining: Int?, countClips: Bool) -> MasterBlock {
        let count = Int(buffer.frameLength)
        var result = MasterBlock()
        var low = Float(-0.99), high = Float(0.99)
        for channel in 0..<2 {
            let samples = buffer.floatChannelData![channel]
            var peak: Float = 0
            vDSP_maxmgv(samples, 1, &peak, vDSP_Length(count))
            let clipped = peak > high
            if clipped {
                if countClips {
                    for i in 0..<count where abs(samples[i]) > high { result.clippedSamples += 1 }
                }
                peak = high
                vDSP_vclip(samples, 1, &low, &high, samples, 1, vDSP_Length(count))
            }
            if let remaining, remaining < count + 480 {
                for index in max(0, remaining - 480)..<count {
                    samples[index] *= Float(remaining - index - 1) / 480
                }
                vDSP_maxmgv(samples, 1, &peak, vDSP_Length(count))
            }
            let measured = Channel(peak: peak, clipped: clipped)
            if channel == 0 { result.left = measured } else { result.right = measured }
        }
        return result
    }
}

public struct MeterLevels: Equatable, Sendable {
    public struct Channel: Equatable, Sendable {
        public private(set) var dbFS: Double?
        public private(set) var clipped = false
        private var clipUntil = 0

        fileprivate mutating func update(_ input: MasterBlock.Channel, frame: Int, decay: Double) {
            let peak = input.peak > 0 ? 20 * log10(Double(input.peak)) : -.infinity
            let level = max(peak, (dbFS ?? -.infinity) - decay)
            dbFS = level >= -60 ? level : nil
            if input.clipped { clipUntil = frame + MusicalTime.sampleRate * 3 / 2 }
            clipped = frame < clipUntil
        }
    }

    public fileprivate(set) var left = Channel()
    public fileprivate(set) var right = Channel()
}

struct MeterTimeline {
    private var queued: [(frame: Int, block: MasterBlock)] = []
    private var previous = 0
    private var levels = MeterLevels()

    mutating func enqueue(_ block: MasterBlock, at frame: Int) {
        queued.append((frame, block))
    }

    mutating func read(at frame: Int) -> MeterLevels {
        var current = MasterBlock()
        let due = queued.prefix { $0.frame <= frame }
        for item in due {
            current.left.peak = max(current.left.peak, item.block.left.peak)
            current.right.peak = max(current.right.peak, item.block.right.peak)
            current.left.clipped = current.left.clipped || item.block.left.clipped
            current.right.clipped = current.right.clipped || item.block.right.clipped
        }
        queued.removeFirst(due.count)
        let decay = 24 * Double(frame - previous) / Double(MusicalTime.sampleRate)
        levels.left.update(current.left, frame: frame, decay: decay)
        levels.right.update(current.right, frame: frame, decay: decay)
        previous = frame
        return levels
    }
}

@MainActor public final class MasterMeter: ObservableObject {
    @Published public private(set) var levels = MeterLevels()

    func display(_ next: MeterLevels) {
        if next != levels { levels = next }
    }
}
