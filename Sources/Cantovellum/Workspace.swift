import AppKit
import Combine
import Orchestra
import ScoreCore
import SwiftUI

enum EditorTool: String, CaseIterable {
    case pointer, pencil, eraser
}

enum EditorPanel: String, CaseIterable {
    case score = "Score"
    case pianoRoll = "Piano Roll"
    case mixer = "Mixer"
}

@MainActor
final class Workspace: ObservableObject {
    struct Snapshot {
        var score: Score
        var trackID: String
        var noteIDs: Set<String>
        var entryTick: Int
    }

    struct Entry {
        let name: String
        let snapshot: Snapshot
        let cursor: Int?
    }

    @Published private(set) var score: Score
    @Published var selectedTrackID: String {
        didSet {
            if oldValue != selectedTrackID { selectedNoteIDs = []; stepChord = StepChord() }
        }
    }
    @Published var selectedNoteIDs: Set<String> = []
    @Published private(set) var playhead = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var isLoading = false
    @Published var snap = 240
    @Published var duration = 240
    @Published var accidental: Int?
    @Published var chord = false
    @Published var nextMarks: [Articulation] = []
    var resolveConflict: (EntryConflict, String, Int, Bool) -> EntryConflict.Choice = {
        $0.resolve($1, tick: $2, rest: $3)
    }
    @Published var entryTick = 0
    @Published var restSelected = false
    @Published var tool: EditorTool = .pointer {
        didSet {
            if tool != .pencil { chord = false; accidental = nil }
            if tool != .pointer { restSelected = false }
        }
    }
    @Published var soundEditor: SoundEditor? {
        didSet {
            hasUnsavedSoundDraft = false
            if soundEditor != nil { setStepSource(.off) }
        }
    }
    var hasUnsavedSoundDraft = false
    var confirmDiscardSound: () -> Bool = {
        let alert = NSAlert()
        alert.messageText = "Discard sound changes?"
        alert.informativeText = "Unsaved patch and articulation changes will be lost."
        alert.addButton(withTitle: "Keep Editing")
        alert.addButton(withTitle: "Discard Changes").hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }
    let sounds: SoundStore
    @Published var zoom = 1.0
    @Published var panel: EditorPanel = .score {
        didSet { if panel == .mixer { setStepSource(.off) } }
    }
    @Published var showSettings = false {
        didSet { if showSettings { setStepSource(.off) } }
    }
    @Published var showComposition = false {
        didSet { if showComposition { setStepSource(.off) } }
    }
    var canPresentSheet: Bool { !showSettings && !showComposition && soundEditor == nil }
    @Published var stepSource = StepSource.off
    @Published var stepOctave = 4
    var stepSession = UUID()
    var stepChord = StepChord()
    var stepConnection: StepConnection?
    var stepInputFocused: () -> Bool = { false }
    @Published var showInspector = true
    @Published var showTimeline = false
    @Published var followPlayhead = true

    @Published private(set) var fileURL: URL?
    @Published private(set) var isDirty = false
    @Published var diskWarning: DiskWarning?
    var reviewPlugins: (PluginReview) -> Bool = { $0.confirm() }
    @Published var renderJob: String?
    @Published var notice: String?
    var fileStamp: FileStamp?
    var commitPluginEdits: (() -> Bool)?
    var closePluginEditors: (() -> Void)?
    let conductor = Conductor()
    private var history: [Entry] = []
    private var future: [Entry] = []
    private var baseline: Score?
    private var noticeTask: Task<Void, Never>?
    private var subscriptions = Set<AnyCancellable>()

    init(score: Score = .demo(), sounds: SoundStore? = nil) {
        self.sounds = sounds ?? SoundStore()
        self.score = score
        baseline = score
        selectedTrackID = score.tracks.first?.id ?? ""
        conductor.$isPlaying.removeDuplicates().assign(to: &$isPlaying)
        conductor.$isLoading.removeDuplicates().assign(to: &$isLoading)
        conductor.$tick.removeDuplicates().assign(to: &$playhead)
        conductor.$errorMessage.compactMap { $0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.report($0) }
            .store(in: &subscriptions)
    }

    var selectedTrack: Track? { score.tracks.first { $0.id == selectedTrackID } }
    var selectedNotes: [Note] { selectedTrack?.notes.filter { selectedNoteIDs.contains($0.id) } ?? [] }
    var undoName: String? { history.last?.name }
    var redoName: String? { future.last?.name }
    private var snapshot: Snapshot {
        Snapshot(score: score, trackID: selectedTrackID, noteIDs: selectedNoteIDs, entryTick: entryTick)
    }

    func edit(_ name: String, recordPosition: Bool = false, _ change: (inout Score) -> Void) {
        var result = score
        change(&result)
        guard result != score else { return }
        do {
            try result.validate()
            record(name, cursor: recordPosition ? playhead : nil)
            publish(result)
        } catch {
            report(error.localizedDescription)
        }
    }

    private func record(_ name: String, cursor: Int? = nil) {
        history.append(Entry(name: name, snapshot: snapshot, cursor: cursor))
        if history.count > 120 { history.removeFirst() }
        future.removeAll()
    }

    func editTrack(_ id: String, _ name: String, recordPosition: Bool = false, _ change: (inout Track) -> Void) {
        guard let index = score.tracks.firstIndex(where: { $0.id == id }) else { return }
        edit(name, recordPosition: recordPosition) {
            change(&$0.tracks[index])
            $0.tracks[index].clearBrokenTies()
        }
    }

    func editSelectedNotes(_ name: String, _ change: (inout Note) -> Void) {
        editTrack(selectedTrackID, name) { track in
            for i in track.notes.indices where selectedNoteIDs.contains(track.notes[i].id) {
                change(&track.notes[i])
            }
        }
    }

    private func publish(_ result: Score) {
        score = result
        reconcileSelection()
        isDirty = result != baseline
        if entryTick > result.lengthTicks { entryTick = result.lengthTicks }
        if playhead > result.lengthTicks { seek(to: result.lengthTicks) }
        conductor.update(result)
    }

    private func reconcileSelection() {
        if selectedTrack == nil { selectedTrackID = score.tracks.first?.id ?? "" }
        if !selectedNoteIDs.isEmpty {
            selectedNoteIDs.formIntersection(selectedTrack?.notes.map(\.id) ?? [])
        }
    }

    func undo() {
        guard commitPluginEdits?() != false else { return }
        closePluginEditors?()
        guard let entry = history.popLast() else { return }
        future.append(Entry(name: entry.name, snapshot: snapshot, cursor: entry.cursor == nil ? nil : playhead))
        restore(entry.snapshot)
        if let cursor = entry.cursor { seek(to: cursor) }
    }

    func redo() {
        guard commitPluginEdits?() != false else { return }
        closePluginEditors?()
        guard let entry = future.popLast() else { return }
        history.append(Entry(name: entry.name, snapshot: snapshot, cursor: entry.cursor == nil ? nil : playhead))
        restore(entry.snapshot)
        if let cursor = entry.cursor { seek(to: cursor) }
    }

    private func restore(_ old: Snapshot) {
        var revised = old.score
        revised.revision = score.revision
        revised.schemaVersion = score.schemaVersion
        selectedTrackID = old.trackID
        selectedNoteIDs = old.noteIDs
        entryTick = old.entryTick
        restSelected = false
        notice = nil
        publish(revised)
    }

    @discardableResult
    func replace(with next: Score, url: URL? = nil, stamp: FileStamp? = nil, imported: Bool = false,
                 action: DocumentRead = .open) -> Bool {
        let reload = action != .open
        let sameProject = reload && score.id == next.id
        if reload, let review = PluginReview(next, comparingTo: sameProject ? score : nil, url: url,
                                             loadLibrary: sounds.libraryForReview) {
            guard action != .poll, reviewPlugins(review) else {
                fileStamp = stamp
                diskWarning = .plugins
                return false
            }
        }
        closePluginEditors?()
        setStepSource(.off)
        if !reload {
            if soundEditor != nil { soundEditor = nil }
            conductor.stop()
            selectedTrackID = next.tracks.first?.id ?? ""
            selectedNoteIDs = []
            panel = .score
            tool = .pointer
            nextMarks = []
            entryTick = 0
            restSelected = false
        }
        let undoable = (action == .poll || action == .review) && sameProject && !isDirty && score != next
        if undoable {
            record("External Revision \(next.revision)")
        } else {
            history.removeAll()
            future.removeAll()
        }
        baseline = imported ? nil : next
        fileURL = url
        fileStamp = stamp
        diskWarning = nil
        notice = nil
        publish(next)
        if !reload { seek(to: 0) }
        if reload { showNotice("Reloaded revision \(next.revision)" + (undoable ? "   ·   ⌘Z to undo" : "")) }
        return true
    }

    func didSave(_ saved: Score, to url: URL) {
        baseline = saved
        fileURL = url
        fileStamp = nil
        diskWarning = nil
        score = saved
        isDirty = false
        showNotice("Saved revision \(saved.revision)")
    }

    func matchesBaseline(_ value: Score) -> Bool { baseline == value }

    func selectTrack(_ id: String) {
        guard selectedTrackID != id, score.tracks.contains(where: { $0.id == id }) else { return }
        selectedTrackID = id
        restSelected = false
    }

    func selectNote(_ id: String, trackID: String, extending: Bool = false) {
        selectTrack(trackID)
        guard selectedTrack?.notes.contains(where: { $0.id == id }) == true else { return }
        restSelected = false
        if extending {
            if !selectedNoteIDs.insert(id).inserted { selectedNoteIDs.remove(id) }
        } else {
            selectedNoteIDs = [id]
        }
    }

    func snapped(_ tick: Int) -> Int {
        let step = max(1, snap)
        let bar = max(1, score.ticksPerBar)
        let value = min(max(tick, 0), score.lengthTicks)
        let lower = value - value % bar % step
        let upper = min(lower + step, value - value % bar + bar, score.lengthTicks)
        return value - lower < upper - value ? lower : upper
    }

    func addNote(pitch: Int, start: Int, duration: Int? = nil, velocity: Int = 96, trackID: String? = nil) {
        let target = trackID ?? selectedTrackID
        let onset = min(max(0, start), score.lengthTicks - 1)
        let note = Note(pitch: min(127, max(0, pitch)), start: onset,
                        duration: min(score.lengthTicks - onset, max(1, duration ?? self.duration)),
                        velocity: min(127, max(1, velocity)))
        editTrack(target, "Add Note") { $0.notes.append(note) }
        selectNote(note.id, trackID: target)
        audition(note: note, trackID: target)
    }

    func moveSelectedNotes(ticks: Int, semitones: Int) {
        let notes = selectedNotes
        guard let first = notes.first else { return }
        let offset = min(score.lengthTicks - notes.map { $0.start + $0.duration }.max()!,
                         max(-notes.map(\.start).min()!, ticks))
        let interval = min(127 - notes.map(\.pitch).max()!, max(-notes.map(\.pitch).min()!, semitones))
        editSelectedNotes("Move Notes") {
            $0.start += offset
            $0.pitch += interval
        }
        if interval != 0, let moved = selectedNotes.first(where: { $0.id == first.id }) {
            audition(note: moved)
        }
    }

    func deleteSelection() {
        editTrack(selectedTrackID, "Delete Notes") { track in
            track.notes.removeAll { selectedNoteIDs.contains($0.id) }
        }
    }

    func insert(_ source: [Note], at tick: Int) {
        guard let start = source.map(\.start).min(), selectedTrack != nil else { return }
        let offset = max(0, tick) - start
        let notes = source.map { note -> Note in
            var copy = note
            copy.id = UUID().uuidString
            copy.start += offset
            return copy
        }
        guard notes.allSatisfy({ $0.start <= score.lengthTicks - $0.duration }) else {
            showNotice("Extend the score or move the playhead earlier to fit these notes.")
            return
        }
        editTrack(selectedTrackID, "Insert Notes") { $0.notes.append(contentsOf: notes) }
        selectedNoteIDs = Set(notes.map(\.id))
    }

    func duplicateSelection() {
        let notes = selectedNotes
        guard let end = notes.map({ $0.start + $0.duration }).max() else { return }
        insert(notes, at: end)
    }

    func toggleLoop() {
        edit("Toggle Cycle") { $0.loopEnabled.toggle() }
    }

    func loopSelection() {
        let notes = selectedNotes
        guard let start = notes.map(\.start).min(), let end = notes.map({ $0.start + $0.duration }).max() else { return }
        edit("Cycle Selection") {
            $0.loopStart = start
            $0.loopEnd = end
            $0.loopEnabled = true
        }
        seek(to: start)
    }

    func audition(pitch: Int, trackID: String? = nil, velocity: Int = 96) {
        audition(note: Note(pitch: pitch, start: min(entryTick, score.lengthTicks - 1), duration: duration,
                            velocity: velocity), trackID: trackID)
    }

    func audition(note: Note, trackID: String? = nil) {
        guard !isPlaying, !isLoading,
              let track = score.tracks.first(where: { $0.id == (trackID ?? selectedTrackID) }) else { return }
        conductor.audition(track, note: note, in: score)
    }

    func seek(to tick: Int) {
        stepChord = StepChord()
        if stepSource != .off { entryTick = min(score.lengthTicks, max(tick, 0)) }
        conductor.seek(to: min(score.lengthTicks, max(tick, 0)))
    }

    func togglePlayback() {
        if stepSource != .off { setStepSource(.off) }
        if isPlaying || isLoading {
            conductor.stop()
        } else {
            let tick = playhead >= score.lengthTicks ? 0 : playhead
            conductor.play(score, from: tick)
        }
    }

    func stop() {
        conductor.stop()
        seek(to: 0)
    }

    func report(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "Cantovellum"
        alert.informativeText = message
        alert.runModal()
    }

    func showNotice(_ message: String) {
        noticeTask?.cancel()
        notice = message
        noticeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { self?.notice = nil }
        }
    }
}
