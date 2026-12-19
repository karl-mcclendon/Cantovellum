import AVFoundation

final class ConvolutionUnit: AUAudioUnit {
    private static let component = AudioComponentDescription(
        componentType: kAudioUnitType_Effect, componentSubType: 0x63766972,
        componentManufacturer: 0x436E746F, componentFlags: 0, componentFlagsMask: 0
    )
    private static let registration: Void = registerSubclass(
        ConvolutionUnit.self, as: component, name: "Cantovellum: Convolution", version: 1
    )

    static func matches(_ description: AudioComponentDescription) -> Bool {
        description.componentType == component.componentType &&
            description.componentSubType == component.componentSubType &&
            description.componentManufacturer == component.componentManufacturer
    }

    static func make(_ processor: Convolution) async throws -> AVAudioUnit {
        _ = registration
        let node = try await AVAudioUnit.instantiate(with: component, options: .loadInProcess)
        try node.withAUAudioUnit { unit in
            guard let effect = unit as? ConvolutionUnit else {
                throw AudioFailure("Could not load the convolution processor.")
            }
            effect.state.processor = processor
        }
        return node
    }

    private let state = RenderState()
    private var inputs: AUAudioUnitBusArray!
    private var outputs: AUAudioUnitBusArray!

    override init(componentDescription: AudioComponentDescription, options: AudioComponentInstantiationOptions) throws {
        try super.init(componentDescription: componentDescription, options: options)
        let input = try AUAudioUnitBus(format: AudioGraph.format)
        let output = try AUAudioUnitBus(format: AudioGraph.format)
        input.supportedChannelCounts = [2]
        output.supportedChannelCounts = [2]
        inputs = AUAudioUnitBusArray(audioUnit: self, busType: .input, busses: [input])
        outputs = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [output])
    }

    override var inputBusses: AUAudioUnitBusArray { inputs }
    override var outputBusses: AUAudioUnitBusArray { outputs }
    override var tailTime: TimeInterval { Double(state.processor?.tailFrames ?? 0) / AudioGraph.format.sampleRate }

    override func shouldChange(to format: AVAudioFormat, for bus: AUAudioUnitBus) -> Bool {
        super.shouldChange(to: format, for: bus) && format.isStandard && format.channelCount == 2 &&
            format.sampleRate == AudioGraph.format.sampleRate
    }

    override func reset() {
        super.reset()
        state.processor?.reset()
    }

    private final class RenderState {
        var processor: Convolution?
        let samples = UnsafeMutablePointer<Float>.allocate(capacity: 2 * AudioGraph.block)
        let input = AudioBufferList.allocate(maximumBuffers: 2)

        deinit {
            samples.deallocate()
            input.unsafeMutablePointer.deallocate()
        }
    }

    override var internalRenderBlock: AUInternalRenderBlock {
        { [state] flags, time, frames, bus, output, _, pull in
            guard bus == 0 else { return kAudioUnitErr_InvalidElement }
            guard frames <= AudioGraph.block else { return kAudioUnitErr_TooManyFramesToProcess }
            guard let pull, let processor = state.processor else { return kAudioUnitErr_Uninitialized }
            let buffers = UnsafeMutableAudioBufferListPointer(output)
            guard buffers.count == 2 else { return kAudioUnitErr_FormatNotSupported }
            let bytes = frames * UInt32(MemoryLayout<Float>.stride)
            state.input.unsafeMutablePointer.pointee.mNumberBuffers = 2
            for channel in 0..<2 {
                if buffers[channel].mData == nil {
                    buffers[channel].mData = UnsafeMutableRawPointer(state.samples + channel * AudioGraph.block)
                } else if buffers[channel].mDataByteSize < bytes {
                    return kAudioUnitErr_InvalidParameter
                }
                buffers[channel].mDataByteSize = bytes
                state.input[channel] = buffers[channel]
            }
            var inputFlags = flags.pointee
            let status = pull(&inputFlags, time, frames, 0, state.input.unsafeMutablePointer)
            guard status == noErr else { return status }
            guard state.input.count == 2 else { return kAudioUnitErr_FormatNotSupported }
            for channel in 0..<2 {
                let destination = buffers[channel].mData!
                if inputFlags.contains(.unitRenderAction_OutputIsSilence) {
                    memset(destination, 0, Int(bytes))
                } else if let source = state.input[channel].mData, state.input[channel].mDataByteSize >= bytes {
                    if source != destination { memcpy(destination, source, Int(bytes)) }
                } else {
                    return kAudioUnitErr_InvalidParameter
                }
            }
            processor.process(buffers[0].mData!.assumingMemoryBound(to: Float.self),
                              buffers[1].mData!.assumingMemoryBound(to: Float.self), count: Int(frames))
            flags.pointee.remove(.unitRenderAction_OutputIsSilence)
            return noErr
        }
    }
}
