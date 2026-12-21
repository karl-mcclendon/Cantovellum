import AppKit

enum StepSource: Equatable {
    case off, keyboard
}

struct StepChord {
    private var held: Set<Int> = []
    private var pitches: [Int: Int] = [:]
    var isEmpty: Bool { held.isEmpty }

    func isHeld(_ offset: Int) -> Bool { held.contains(offset) }

    mutating func press(_ offset: Int, pitch: Int) {
        held.insert(offset)
        pitches[pitch] = 96
    }

    mutating func release(_ offset: Int) -> [Int: Int]? {
        guard held.remove(offset) != nil, held.isEmpty else { return nil }
        defer { pitches = [:] }
        return pitches
    }
}

extension Workspace {
    static let stepKeys = ["a", "w", "s", "e", "d", "f", "t", "g", "y", "h", "u", "j", "k"]
    static let hitKeys = stepKeys + ["o", "l", "i", "b"]

    func stepPitch(_ offset: Int) -> Int {
        (stepOctave + 1) * 12 + offset
    }

    func setStepSource(_ source: StepSource) {
        if source == .off && stepSource == .off { return }
        if source == .keyboard && panel == .mixer { panel = .score }
        setInput(tool: .pointer, step: source)
        if source == .keyboard, panel == .score, selectedTrack?.percussion != nil { writingInspector = true }
    }

    func toggleStep() {
        NSApp?.keyWindow?.makeFirstResponder(nil)
        if stepSource == .keyboard { exitTool() }
        else { setStepSource(.keyboard) }
    }

    func chooseTool(_ next: EditorTool) {
        setInput(tool: next, step: .off)
    }

    func handleStepKey(_ key: String, down: Bool, repeating: Bool) -> Bool {
        guard stepSource == .keyboard else { return false }
        if ["z", "x", "r"].contains(key) {
            if key != "r", selectedTrack?.percussion != nil { return true }
            if down && !repeating && !stepSuspended {
                switch key {
                case "z": stepOctave = max(-1, stepOctave - 1)
                case "x": stepOctave = min(8, stepOctave + 1)
                default: writeRest()
                }
            }
            return true
        }
        let keys = selectedTrack?.percussion == nil ? Self.stepKeys : Self.hitKeys
        guard let offset = keys.firstIndex(of: key) else { return false }
        if !repeating { receiveStep(offset, down: down) }
        return true
    }

    func tapStepKey(_ offset: Int) {
        guard stepSource == .keyboard, !stepChord.isHeld(offset) else { return }
        receiveStep(offset, down: true)
        receiveStep(offset, down: false)
    }

    private func receiveStep(_ offset: Int, down: Bool) {
        guard !stepSuspended, !showComposition, let track = selectedTrack else { stepChord = StepChord(); return }
        if down {
            guard !stepChord.isHeld(offset) else { return }
            let pitch: Int
            if let hits = track.percussion {
                guard hits.indices.contains(offset) else { return }
                pitch = hits[offset].pitch
            } else {
                guard Self.stepKeys.indices.contains(offset) else { return }
                pitch = stepPitch(offset)
            }
            stepChord.press(offset, pitch: pitch)
            audition(pitch: pitch)
        } else if let notes = stepChord.release(offset) {
            enterStep(notes)
        }
    }

    func enterStep(_ notes: [Int: Int]) {
        guard !notes.isEmpty, !stepSuspended else { return }
        write(notes, at: entryTick, length: duration, step: true)
    }
}
