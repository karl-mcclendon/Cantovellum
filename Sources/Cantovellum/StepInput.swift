import AppKit
import CoreMIDI
import ScoreCore
import SwiftUI

enum StepSource: Equatable {
    case off, keyboard, midi(StepDevice)
}

struct StepDevice: Equatable, Identifiable {
    let id: MIDIEndpointRef
    let name: String

    static func connected() -> [StepDevice] {
        (0..<MIDIGetNumberOfSources()).compactMap { index in
            let device = MIDIGetSource(index)
            var offline: Int32 = 0
            var rawName: Unmanaged<CFString>?
            guard device != 0, MIDIObjectGetStringProperty(device, kMIDIPropertyDisplayName, &rawName) == noErr,
                  let name = rawName?.takeRetainedValue() as String?, !name.lowercased().hasPrefix("cantovellum")
            else { return nil }
            MIDIObjectGetIntegerProperty(device, kMIDIPropertyOffline, &offline)
            return offline == 0 ? StepDevice(id: device, name: name) : nil
        }
    }
}

struct StepMessage: Equatable, Sendable {
    let key: Int
    let pitch: Int
    let velocity: Int

    static func decode(_ list: UnsafePointer<MIDIEventList>) -> [StepMessage] {
        var result: [StepMessage] = []
        withUnsafeMutablePointer(to: &result) { buffer in
            MIDIEventListForEachEvent(list, { context, _, event in
                guard let context, event.type == .channelVoice1 else { return }
                let voice = event.channelVoice1
                guard voice.status == .noteOn || voice.status == .noteOff else { return }
                let pitch = Int(voice.note.number)
                let key = Int(event.group) * 2048 + Int(voice.channel) * 128 + pitch
                let velocity = voice.status == .noteOn ? Int(voice.note.velocity) : 0
                context.assumingMemoryBound(to: [StepMessage].self).pointee.append(
                    StepMessage(key: key, pitch: pitch, velocity: velocity))
            }, buffer)
        }
        return result
    }
}

final class StepConnection {
    private var client = MIDIClientRef()
    private var port = MIDIPortRef()

    init(device: StepDevice, changed: @escaping @Sendable () -> Void,
         receive: @escaping @Sendable ([StepMessage]) -> Void) throws {
        guard StepDevice.connected().contains(device) else { throw ScoreError.invalid("The selected MIDI device is offline.") }
        let status = MIDIClientCreateWithBlock("Cantovellum" as CFString, &client) { _ in changed() }
        guard status == noErr else { throw ScoreError.invalid("Cannot start Core MIDI (\(status)).") }
        let created = MIDIInputPortCreateWithProtocol(client, "Step Input" as CFString, ._1_0, &port) { list, _ in
            let notes = StepMessage.decode(list)
            if !notes.isEmpty { receive(notes) }
        }
        guard created == noErr else { throw ScoreError.invalid("Cannot create MIDI input port (\(created)).") }
        let connected = MIDIPortConnectSource(port, device.id, nil)
        guard connected == noErr else { throw ScoreError.invalid("Cannot connect to \(device.name) (\(connected)).") }
    }

    deinit {
        if port != 0 { MIDIPortDispose(port) }
        if client != 0 { MIDIClientDispose(client) }
    }
}

struct StepChord {
    private var held: Set<Int> = []
    private var pitches: [Int: Int] = [:]
    var isEmpty: Bool { held.isEmpty }

    mutating func process(_ event: StepMessage) -> [Int: Int]? {
        if event.velocity > 0 {
            held.insert(event.key)
            pitches[event.pitch] = event.velocity
            return nil
        }
        guard held.remove(event.key) != nil, held.isEmpty else { return nil }
        defer { pitches = [:] }
        return pitches
    }
}

extension Workspace {
    func setStepSource(_ source: StepSource) {
        stepSession = UUID()
        let session = stepSession
        stepSource = .off
        stepChord = StepChord()
        stepConnection = nil
        guard source != .off else { return }
        if isPlaying || isLoading { conductor.stop() }
        if panel == .mixer { panel = .score }
        if case .midi(let device) = source {
            do {
                stepConnection = try StepConnection(device: device) { [weak self] in
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.stepSession == session, !StepDevice.connected().contains(device) else { return }
                        self.setStepSource(.off)
                        self.showNotice("\(device.name) disconnected. Step input stopped.")
                    }
                } receive: { [weak self] notes in
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.stepSession == session else { return }
                        guard self.stepInputFocused() else { self.stepChord = StepChord(); return }
                        for note in notes { self.receiveStep(note) }
                    }
                }
            } catch {
                report(error.localizedDescription)
                return
            }
        }
        stepSource = source
        selectedNoteIDs = []
    }

    func toggleStep() {
        NSApp.keyWindow?.makeFirstResponder(nil)
        setStepSource(stepSource == .off ? .keyboard : .off)
    }

    func handleStepKey(_ key: String, down: Bool, repeating: Bool) -> Bool {
        guard stepSource == .keyboard else { return false }
        if ["z", "x", "r"].contains(key) {
            if down && !repeating {
                switch key {
                case "z": stepOctave = max(-1, stepOctave - 1)
                case "x": stepOctave = min(8, stepOctave + 1)
                default: seek(to: playhead + snap)
                }
            }
            return true
        }
        guard let offset = ["a", "w", "s", "e", "d", "f", "t", "g", "y", "h", "u", "j", "k"].firstIndex(of: key)
        else { return false }
        if !repeating {
            receiveStep(StepMessage(key: offset, pitch: (stepOctave + 1) * 12 + offset, velocity: down ? 96 : 0))
        }
        return true
    }

    private func receiveStep(_ message: StepMessage) {
        guard !isPlaying, !isLoading, !showComposition, selectedTrack != nil else { stepChord = StepChord(); return }
        if message.velocity > 0 { audition(pitch: message.pitch, velocity: message.velocity) }
        if let notes = stepChord.process(message) { enterStep(notes) }
    }

    func enterStep(_ notes: [Int: Int]) {
        guard !notes.isEmpty, let part = selectedTrack else { return }
        guard playhead < score.lengthTicks else {
            showNotice("End of score. Rewind or extend the score to continue.")
            return
        }
        let duration = min(snap, score.lengthTicks - playhead)
        let chord = notes.sorted { $0.key < $1.key }.map {
            Note(pitch: $0.key, start: playhead, duration: duration, velocity: $0.value)
        }
        editTrack(part.id, "Step Entry", recordPosition: true) { $0.notes.append(contentsOf: chord) }
        selectedNoteIDs = Set(chord.map(\.id))
        seek(to: playhead + duration)
    }
}

struct StepControl: View {
    @EnvironmentObject private var w: Workspace
    @State private var options = false
    @State private var devices: [StepDevice]?

    var body: some View {
        HStack(spacing: 1) {
            Button(action: w.toggleStep) {
                HStack(spacing: 4) {
                    Image(systemName: "pianokeys")
                    Text("Step")
                }
                .padding(.horizontal, 6)
                .frame(height: 21)
                .background(w.stepSource == .off ? Color.studioRaised : .studioAccent)
                .foregroundStyle(w.stepSource == .off ? Color.white : .studioBase)
            }
            .help("Step entry  ⌘K")
            Button { options = true } label: {
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                    .frame(width: 17, height: 21)
                    .background(Color.studioRaised)
            }
            .help("Choose step input source")
            .accessibilityLabel("Choose step input source")
            .popover(isPresented: $options) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Step input").font(.headline)
                    Text("Play notes together for a chord. Release all keys to advance by one grid step.")
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Computer keyboard") { choose(.keyboard) }
                    Text("A W S E D F T G Y H U J K").monospaced()
                    Text("Z / X change octave. R inserts a rest.")
                    Divider()
                    Button(devices == nil ? "Find MIDI sources" : "Refresh MIDI sources") {
                        devices = StepDevice.connected()
                    }
                    if let devices {
                        if devices.isEmpty { Text("No MIDI sources connected.").foregroundStyle(.secondary) }
                        ForEach(devices) { device in Button(device.name) { choose(.midi(device)) } }
                    }
                    Divider()
                    Button("Turn off") { choose(.off) }.disabled(w.stepSource == .off)
                }
                .buttonStyle(.bordered)
                .frame(width: 240, alignment: .leading)
                .padding()
            }
        }
        .buttonStyle(.plain)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .disabled(w.selectedTrack == nil)
    }

    private func choose(_ source: StepSource) {
        options = false
        w.setStepSource(source)
    }
}
