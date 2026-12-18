import AppKit
import SwiftUI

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

    func stepPitch(_ offset: Int) -> Int {
        (stepOctave + 1) * 12 + offset
    }

    func setStepSource(_ source: StepSource) {
        stepChord = StepChord()
        stepSource = source
        guard source == .keyboard else { return }
        tool = .pointer
        restSelected = false
        if isPlaying || isLoading { conductor.stop() }
        if panel == .mixer { panel = .score }
        conductor.seek(to: entryTick)
        selectedNoteIDs = []
    }

    func toggleStep() {
        NSApp?.keyWindow?.makeFirstResponder(nil)
        if stepSource == .keyboard { exitTool() }
        else { setStepSource(.keyboard) }
    }

    func chooseTool(_ next: EditorTool) {
        if stepSource != .off { setStepSource(.off) }
        tool = next
    }

    func handleStepKey(_ key: String, down: Bool, repeating: Bool) -> Bool {
        guard stepSource == .keyboard else { return false }
        if ["z", "x", "r"].contains(key) {
            if down && !repeating {
                switch key {
                case "z": stepOctave = max(-1, stepOctave - 1)
                case "x": stepOctave = min(8, stepOctave + 1)
                default: writeRest()
                }
            }
            return true
        }
        guard let offset = Self.stepKeys.firstIndex(of: key) else { return false }
        if !repeating { receiveStep(offset, down: down) }
        return true
    }

    func tapStepKey(_ offset: Int) {
        guard stepSource == .keyboard, Self.stepKeys.indices.contains(offset), !stepChord.isHeld(offset) else { return }
        receiveStep(offset, down: true)
        receiveStep(offset, down: false)
    }

    private func receiveStep(_ offset: Int, down: Bool) {
        guard !isPlaying, !isLoading, !showComposition, selectedTrack != nil else { stepChord = StepChord(); return }
        if down {
            guard !stepChord.isHeld(offset) else { return }
            let pitch = stepPitch(offset)
            stepChord.press(offset, pitch: pitch)
            audition(pitch: pitch)
        } else if let notes = stepChord.release(offset) {
            enterStep(notes)
        }
    }

    func enterStep(_ notes: [Int: Int]) {
        guard !notes.isEmpty else { return }
        write(notes, at: entryTick, length: duration, step: true)
    }
}

struct StepControl: View {
    var compact = false
    @EnvironmentObject private var w: Workspace

    var body: some View {
        Button(action: w.toggleStep) {
            HStack(spacing: 4) {
                Image(systemName: "pianokeys")
                if !compact { Text("Step") }
            }
            .padding(.horizontal, 6)
            .frame(minWidth: 24, minHeight: 26)
            .contentShape(Rectangle())
            .background(w.stepSource == .off ? Color.studioRaised : .studioAccent)
            .foregroundStyle(w.stepSource == .off ? Color.white : .studioBase)
        }
        .buttonStyle(.plain)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .disabled(w.selectedTrack == nil)
        .help("Computer keyboard step entry  ⌘K")
        .accessibilityLabel("Step input")
        .accessibilityValue(w.stepSource == .keyboard ? "On" : "Off")
    }
}
