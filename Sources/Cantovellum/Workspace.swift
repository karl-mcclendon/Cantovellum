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
    case sketchbook = "Sketchbook"
    case spotting = "Spotting"
    case brief = "Brief"

    var hasScoreTimeline: Bool { self == .score || self == .pianoRoll }
    var editsParts: Bool { hasScoreTimeline || self == .mixer }
}

extension Track {
    func newTieIssue(comparedTo previous: Track?, in score: Score) -> PlaybackIssue? {
        guard notes != previous?.notes, notes.contains(where: \.tieToNext),
              notes.contains(where: { $0.playbackTechnique != nil }) else { return nil }
        let owners = articulationControllerIDs
        let hidden = notes.filter { $0.playbackTechnique != nil && owners[$0.id] != nil }
        guard !hidden.isEmpty else { return nil }
        let priorOwners = previous?.articulationControllerIDs ?? [:]
        var priorChoices = [String: String]()
        for note in previous?.notes ?? [] { priorChoices[note.id] = note.playbackTechnique }
        guard let note = hidden.first(where: {
            priorOwners[$0.id] != owners[$0.id] || priorChoices[$0.id] != $0.playbackTechnique
        }), let first = notes.first(where: { $0.id == owners[note.id] }) else { return nil }
        let pitch = note.spelling ?? score.pitchName(note.pitch)
        let message = "\(name) · \(pitch) has its own articulation. The tie would be controlled by \(score.noteLocation(first)). "
            + "Clear the continuation’s override or untie the notes first."
        return PlaybackIssue(trackID: id, kind: "tie_continuation", tick: note.start, noteIDs: [note.id], message: message)
    }
}

@MainActor
final class Workspace: ObservableObject {
    struct EditCursor {
        let trackID: String
        let notes: Set<String>
        let tick: Int
        let run: [NoteStroke]
        let rest: Bool
    }

    struct Snapshot {
        var score: Score
        var editor: EditCursor
        var sketchID: String?
        var spotID: String?
        var piano: EditCursor?
    }

    struct Entry {
        let name: String
        let snapshot: Snapshot
        let cursor: Int?
        let externalRevision: Int?

        func inverse(_ current: Snapshot, playhead: Int) -> Entry {
            Entry(name: name, snapshot: current, cursor: cursor == nil ? nil : playhead,
                  externalRevision: externalRevision)
        }
    }

    @Published private(set) var score: Score {
        didSet {
            if agentActivity != nil { clearAgentActivity() }
            if oldValue.tempo != score.tempo || oldValue.spots != score.spots {
                orderedSpots = score.spotsByTime
            }
        }
    }
    private(set) var orderedSpots: [Spot]
    @Published var selectedTrackID: String {
        didSet {
            if oldValue != selectedTrackID {
                properties = nil
                selectedNoteIDs = []
                entryRun = []
                stepChord = StepChord()
                if selectedTrack?.percussion != nil { accidental = nil }
            }
        }
    }
    @Published var selectedNoteIDs: Set<String> = [] {
        didSet {
            if oldValue != selectedNoteIDs { navigationAnchor = nil }
            if selectedNoteIDs.isEmpty && properties == .notes { properties = nil }
        }
    }
    @Published private(set) var playhead = 0 {
        didSet {
            if playIntroOnce && !isPreviewing && playhead >= score.loopStart { playIntroOnce = false }
        }
    }
    @Published private(set) var isPlaying = false
    @Published private(set) var isLoading = false
    @Published private(set) var loadingProgress: InstrumentLoadingProgress?
    @Published var snap = 240
    @Published var duration = 240
    @Published var accidental: Int?
    @Published var chord = false
    @Published var nextMarks: [Articulation] = []
    @Published var expandedMarkingSections: Set<String> = []
    var resolveConflict: (EntryConflict, String, Int, KeySignature) -> EntryConflict.Choice = {
        $0.resolve($1, tick: $2, key: $3)
    }
    @Published var entryTick = 0
    @Published var entryRun = [NoteStroke]()
    @Published var writingInspector = false
    var navigationAnchor: (fixed: String, moving: String)?
    @Published private(set) var playIntroOnce = false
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
            if soundEditor != nil { properties = nil; setStepSource(.off) }
        }
    }
    @Published var playbackIssue: PlaybackIssue? {
        didSet { if playbackIssue != nil { properties = nil } }
    }
    var hasUnsavedSoundDraft = false
    var confirmDiscardSound: () -> Bool = {
        let alert = NSAlert()
        alert.messageText = "Discard changes in Instrument Setup?"
        alert.informativeText = "Unsaved changes to instruments and palettes will be lost."
        alert.addButton(withTitle: "Keep Editing")
        alert.addButton(withTitle: "Discard Changes").hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }
    var confirmSketchDeletion: (Motif) -> Bool = { sketch in
        let alert = NSAlert()
        alert.messageText = "Delete “\(sketch.sketchTitle)”?"
        alert.informativeText = "This deletes the sketch and its links. Notes in the score and spotting directions stay in place."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Delete Sketch").hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }
    var confirmSpotDirectionsRemoval: (Spot, Int) -> Bool = { spot, count in
        let alert = NSAlert()
        alert.messageText = "Delete “\(spot.displayTitle)”?"
        let affected = count == 1 ? "one sketch" : "\(count) sketches"
        alert.informativeText = "This also removes directions at this spot for \(affected). The sketches and score notes stay in place."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Delete Spot").hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }
    let sounds: SoundStore
    let isPianoSketch: Bool
    var onEdited: ((Score, EditCursor) -> Void)?
    @Published var sketchID: String?
    @Published var sketchDirection: SketchDirectionDraft?
    @Published var spotID: String?
    var pendingSpotFocus: String?
    @Published var spotRevealID = UUID()
    @Published var pianoEditor: Workspace?
    @Published var revisionReview: RevisionReview?
    @Published var agentActivity: AgentActivity?
    var activityTimeout: Task<Void, Never>?
    @Published private var preview: (origin: Int, source: Score, revision: Bool)?
    var isPreviewing: Bool { preview != nil }
    var comparingRevision: Bool { preview?.revision == true }
    var transportScore: Score { preview?.source ?? score }
    var returnPosition: Int { preview?.origin ?? playhead }
    var hasTransport: Bool { panel != .sketchbook || pianoEditor != nil || isPreviewing }
    var showsSpotMarkers: Bool { panel.hasScoreTimeline && !isPianoSketch && !score.spots.isEmpty }
    var noteEditor: Workspace? { panel == .sketchbook ? pianoEditor : panel.hasScoreTimeline ? self : nil }
    var transport: Workspace { panel == .sketchbook && !isPreviewing ? pianoEditor ?? self : self }
    @Published var zoom = 1.0
    @Published var panel: EditorPanel = .score {
        didSet {
            guard panel != oldValue else { return }
            stepChord = StepChord()
            properties = nil
            endTextEdit()
            stopPreview()
            if oldValue == .spotting { pendingSpotFocus = nil }
            if !panel.hasScoreTimeline { setStepSource(.off) }
            if panel == .sketchbook { conductor.stop() }
            if panel == .sketchbook || oldValue == .sketchbook { syncPianoEditor() }
        }
    }
    @Published var showSettings = false {
        didSet { if showSettings { properties = nil; noteEditor?.setStepSource(.off) } }
    }
    @Published var showComposition = false {
        didSet { if showComposition { properties = nil; setStepSource(.off) } }
    }
    var editingSound: Bool { soundEditor != nil }
    var canPresentSheet: Bool { loadingProgress == nil && !showSettings && !showComposition && !editingSound && sketchDirection == nil }
    @Published var stepSource = StepSource.off
    @Published var stepOctave = 4
    @Published var stepChord = StepChord()
    @Published var properties: PropertyTarget?
    @Published var mixerAuxID: String?
    @Published var showTimeline = false
    @Published var followPlayhead = true

    @Published private(set) var fileURL: URL?
    @Published private(set) var isDirty = false
    @Published var diskWarning: DiskWarning? {
        didSet {
            if diskWarning != nil, agentActivity != nil { clearAgentActivity() }
        }
    }
    var reviewPlugins: (PluginReview) -> Bool = { $0.confirm() }
    @Published var renderJob: String?
    var lastBounceFormat: BounceFormat = .wav
    @Published var notice: String?
    var fileStamp: FileStamp?
    var commitPluginEdits: (() -> Bool)?
    var closePluginEditors: (() -> Void)?
    let conductor: Conductor
    private var deferredPlugins: [Plugin] = []
    private var history: [Entry] = []
    private var future: [Entry] = []
    private var baseline: Score?
    private var textEdit: (key: String, time: ContinuousClock.Instant)?
    private var noticeTask: Task<Void, Never>?
    private var subscriptions = Set<AnyCancellable>()

    init(score: Score = .demo(), sounds: SoundStore? = nil, conductor: Conductor? = nil, isPianoSketch: Bool = false) {
        let conductor = conductor ?? Conductor()
        self.conductor = conductor
        self.isPianoSketch = isPianoSketch
        self.sounds = sounds ?? SoundStore()
        self.score = score
        orderedSpots = score.spotsByTime
        baseline = score
        selectedTrackID = score.tracks.first?.id ?? ""
        conductor.$isPlaying.removeDuplicates().assign(to: &$isPlaying)
        conductor.$isLoading.removeDuplicates().assign(to: &$isLoading)
        conductor.$loadingProgress.removeDuplicates().assign(to: &$loadingProgress)
        conductor.$tick.removeDuplicates().assign(to: &$playhead)
        conductor.$isPlaying.combineLatest(conductor.$isLoading)
            .filter { !$0 && !$1 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.isPreviewing, !self.isPlaying, !self.isLoading else { return }
                self.stopPreview()
            }
            .store(in: &subscriptions)
        conductor.$errorMessage.compactMap { $0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] message in
                guard let self, self.conductor.errorMessage == message else { return }
                self.report(message)
            }
            .store(in: &subscriptions)
        deferUnrecognizedPlugins(in: score)
        updatePlayback()
    }

    var selectedTrack: Track? { score.tracks.first { $0.id == selectedTrackID } }
    var selectedNotes: [Note] { selectedTrack?.notes.filter { selectedNoteIDs.contains($0.id) } ?? [] }
    var undoName: String? { history.last?.name }
    var redoName: String? { future.last?.name }
    var visibleReview: RevisionReview? {
        guard let revisionReview, score.revision == revisionReview.current.revision else { return nil }
        let entry = isDirty ? future.last : history.last
        return entry?.externalRevision == score.revision ? revisionReview : nil
    }
    var editCursor: EditCursor {
        EditCursor(trackID: selectedTrackID, notes: selectedNoteIDs, tick: entryTick, run: entryRun, rest: restSelected)
    }

    func restoreCursor(_ cursor: EditCursor) {
        stepChord = StepChord()
        selectedTrackID = cursor.trackID
        entryTick = cursor.tick
        entryRun = entering ? cursor.run : []
        selectedNoteIDs = !entering && !cursor.run.isEmpty ? Set(cursor.run.flatMap(\.ids)) : cursor.notes
        restSelected = cursor.rest
        navigationAnchor = nil
    }

    private var snapshot: Snapshot {
        Snapshot(score: score, editor: editCursor, sketchID: sketchID, spotID: spotID, piano: pianoEditor?.editCursor)
    }

    func endTextEdit() { textEdit = nil }

    func editText(_ label: String, key: String, _ change: (inout Score) -> Void) {
        var revised = score
        change(&revised)
        guard revised != score else { return }
        let now = ContinuousClock.now
        if comparingRevision { stopPreview() }
        let continuing = textEdit.map { $0.key == key && $0.time.duration(to: now) <= .seconds(1) } ?? false
        if !continuing { record(label) }
        textEdit = (key, now)
        score = revised
        isDirty = revised != baseline
    }

    func edit(_ name: String, recordPosition: Bool = false, piano: EditCursor? = nil, _ change: (inout Score) -> Void) {
        var result = score
        change(&result)
        guard result != score else { return }
        result.reconcileComposition()
        do {
            try result.validate()
            for part in result.tracks where part.notes.contains(where: \.tieToNext) {
                let prior = score.tracks.first { $0.id == part.id }
                if let issue = part.newTieIssue(comparedTo: prior, in: result) {
                    playbackIssue = issue
                    return
                }
            }
            if let issue = result.newPlaybackIssues(comparedTo: score).first {
                playbackIssue = issue
                return
            }
            if isPianoSketch {
                let prior = editCursor
                publish(result)
                onEdited?(result, prior)
            } else {
                record(name, cursor: recordPosition ? playhead : nil, piano: piano)
                publish(result)
            }
        } catch {
            report(error.localizedDescription)
        }
    }

    private func record(_ name: String, cursor: Int? = nil, externalRevision: Int? = nil, piano: EditCursor? = nil) {
        endTextEdit()
        var prior = snapshot
        if let piano { prior.piano = piano }
        history.append(Entry(name: name, snapshot: prior, cursor: cursor, externalRevision: externalRevision))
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
        guard let part = selectedTrack else { return }
        var revised = part.notes
        var moved = Set<String>()
        for i in revised.indices where selectedNoteIDs.contains(revised[i].id) {
            change(&revised[i])
            if NoteOnset(revised[i]) != NoteOnset(part.notes[i]) { moved.insert(revised[i].id) }
        }
        if !moved.isEmpty {
            let fixed = revised.filter { !moved.contains($0.id) }
            guard accepts(revised.filter { moved.contains($0.id) }, alongside: fixed) else { return }
        }
        editTrack(part.id, name) { $0.notes = revised }
        if correcting, let end = selectedNotes.map({ $0.start + $0.duration }).max() { entryTick = end }
    }

    func updatePianoScore(_ newScore: Score) {
        guard isPianoSketch, newScore != score else { return }
        publish(newScore)
    }

    private func publish(_ result: Score) {
        stopPreview()
        if playbackIssue != nil { playbackIssue = nil }
        let previousSketches = score.motifs
        if selectedTrack?.percussion != result.tracks.first(where: { $0.id == selectedTrackID })?.percussion {
            stepChord = StepChord()
        }
        score = result
        reconcileSelection(previousSketches: previousSketches)
        isDirty = result != baseline
        if entryTick > result.lengthTicks { entryTick = result.lengthTicks }
        if playhead > result.lengthTicks { seek(to: result.lengthTicks) }
        if panel == .sketchbook { syncPianoEditor() }
        updatePlayback()
    }

    private func deferUnrecognizedPlugins(in score: Score) {
        lazy var library = sounds.libraryForReview()
        deferredPlugins = score.tracks.flatMap { track -> [Plugin] in
            guard var instrument = track.instrument else { return track.effects }
            instrument.bypass = false
            return library?.allowsInstrument(instrument) == true ? track.effects : [instrument] + track.effects
        } + score.auxes.flatMap(\.effects)
    }

    func canPreload(_ plugin: Plugin) -> Bool {
        guard !plugin.bypass else { return false }
        return sounds.isTrusted(plugin) || !deferredPlugins.contains(where: plugin.matchesPreset)
    }

    private func allowPreload(of plugins: [Plugin]) {
        deferredPlugins.removeAll { plugin in
            plugins.contains { !$0.bypass && $0.matchesPreset(plugin) }
        }
    }

    private func updatePlayback() {
        if isPlaying || isLoading {
            conductor.update(playbackScore)
        } else {
            conductor.preload(score.resolvingMissingInstruments(allowing: canPreload), allowing: canPreload)
        }
    }

    func invalidateAudioUnit(trackID: String, effectIndex: Int?) {
        conductor.invalidateAudioUnit(trackID: trackID, effectIndex: effectIndex)
        if !isPlaying && !isLoading { conductor.preload(score.resolvingMissingInstruments(allowing: canPreload), allowing: canPreload) }
    }

    private func reconcileSelection(previousSketches: [Motif]) {
        if let spotID, !score.spots.contains(where: { $0.id == spotID }) {
            self.spotID = nil
            pendingSpotFocus = nil
        }
        if let sketchID, selectedSketch == nil {
            let index = previousSketches.firstIndex { $0.id == sketchID } ?? 0
            self.sketchID = score.motifs.isEmpty ? nil : score.motifs[min(index, score.motifs.count - 1)].id
        }
        if let mixerAuxID, !score.auxes.contains(where: { $0.id == mixerAuxID }) {
            self.mixerAuxID = nil
        }
        if selectedTrack == nil { selectedTrackID = score.tracks.first?.id ?? "" }
        if !selectedNoteIDs.isEmpty {
            selectedNoteIDs.formIntersection(selectedTrack?.notes.map(\.id) ?? [])
        }
    }

    func undo() {
        guard commitPluginEdits?() != false else { return }
        closePluginEditors?()
        guard let entry = history.popLast() else { return }
        future.append(entry.inverse(snapshot, playhead: playhead))
        restore(entry.snapshot)
        if let cursor = entry.cursor { seek(to: cursor) }
    }

    func redo() {
        guard commitPluginEdits?() != false else { return }
        closePluginEditors?()
        guard let entry = future.popLast() else { return }
        history.append(entry.inverse(snapshot, playhead: playhead))
        restore(entry.snapshot)
        if let cursor = entry.cursor { seek(to: cursor) }
    }

    private func restore(_ old: Snapshot) {
        endTextEdit()
        var revised = old.score
        revised.revision = score.revision
        revised.schemaVersion = score.schemaVersion
        restoreCursor(old.editor)
        sketchID = old.sketchID
        spotID = old.spotID
        notice = nil
        publish(revised)
        if let piano = pianoEditor, let cursor = old.piano, sketchID == old.sketchID {
            piano.restoreCursor(cursor)
        }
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
            allowPreload(of: review.assignments.map(\.plugin))
        }
        closePluginEditors?()
        endTextEdit()
        stopPreview()
        pianoEditor?.setStepSource(.off)
        pianoEditor?.conductor.stop()
        setStepSource(.off)
        if !sameProject {
            conductor.reset()
            deferredPlugins = []
            sketchID = nil
            spotID = nil
            pendingSpotFocus = nil
        }
        if !reload {
            properties = nil
            deferUnrecognizedPlugins(in: next)
            mixerAuxID = nil
            if soundEditor != nil { soundEditor = nil }
            selectedTrackID = next.tracks.first?.id ?? ""
            selectedNoteIDs = []
            panel = .score
            tool = .pointer
            nextMarks = []
            entryTick = 0
            restSelected = false
        }
        let undoable = (action == .poll || action == .review) && sameProject && !isDirty && score != next
        revisionReview = undoable ? RevisionReview(previous: score, current: next) : nil
        if undoable {
            record("External Revision \(next.revision)", externalRevision: next.revision)
        } else {
            history.removeAll()
            future.removeAll()
        }
        entryRun = []
        playIntroOnce = false
        baseline = imported ? nil : next
        fileURL = url
        fileStamp = stamp
        diskWarning = nil
        notice = nil
        publish(next)
        if !reload { conductor.seek(to: 0) }
        if reload { showNotice("Reloaded revision \(next.revision)" + (undoable ? "   ·   ⌘Z to undo" : "")) }
        return true
    }

    func didSave(_ saved: Score, to url: URL) {
        endTextEdit()
        if comparingRevision { stopPreview() }
        revisionReview = nil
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
        if let end = selectedNotes.map({ $0.start + $0.duration }).max() { entryTick = end }
    }

    func affectedNotes(for issue: PlaybackIssue) -> Set<String> {
        guard let part = score.tracks.first(where: { $0.id == issue.trackID }) else { return [] }
        return Set(issue.noteIDs).intersection(part.notes.map(\.id))
    }

    func selectPlaybackNotes(_ ids: Set<String>, on trackID: String) {
        guard let part = score.tracks.first(where: { $0.id == trackID }) else { return }
        let notes = part.notes.filter { ids.contains($0.id) }
        guard let first = notes.min(by: { $0.start < $1.start }) else { return }
        playbackIssue = nil
        if !panel.hasScoreTimeline { panel = .score }
        chooseTool(.pointer)
        selectNote(first.id, trackID: trackID)
        selectedNoteIDs = Set(notes.map(\.id))
        entryTick = first.start
        showNoteProperties()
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
        if let track = score.tracks.first(where: { $0.id == target }), track.percussion != nil {
            guard let hit = track.percussionHit(pitch) else {
                showNotice("Key \(pitch) is outside \(track.name). Choose an assigned hit.")
                return
            }
            guard !track.notes.contains(where: { $0.start == onset && $0.pitch == pitch }) else {
                showNotice("\(hit.name) already starts here.")
                return
            }
        }
        let note = Note(pitch: min(127, max(0, pitch)), start: onset,
                        duration: min(score.lengthTicks - onset, max(1, duration ?? self.duration)),
                        velocity: min(127, max(1, velocity)))
        editTrack(target, "Add Note") { $0.notes.append(note) }
        guard score.tracks.first(where: { $0.id == target })?.notes.contains(note) == true else { return }
        selectNote(note.id, trackID: target)
        audition(note: note, trackID: target)
    }

    func moveSelectedNotes(ticks: Int, semitones: Int) {
        let notes = selectedNotes
        guard let first = notes.first else { return }
        guard semitones == 0 || selectedTrack?.percussion == nil else {
            showNotice("Choose a hit in Note Properties to change percussion sounds.")
            return
        }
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
        guard let start = selectedNotes.map(\.start).min() else { return }
        editTrack(selectedTrackID, "Delete Notes") { track in
            track.notes.removeAll { selectedNoteIDs.contains($0.id) }
        }
        if selectedNoteIDs.isEmpty { placeCaret(at: start) }
    }

    private func accepts(_ proposed: [Note], alongside existing: [Note]) -> Bool {
        var onsets = Set(existing.map(NoteOnset.init))
        for note in proposed {
            if let part = selectedTrack, part.percussion != nil, part.percussionHit(note.pitch) == nil {
                showNotice("Key \(note.pitch) is outside \(part.name). Choose an assigned hit.")
                return false
            }
            guard onsets.insert(NoteOnset(note)).inserted else {
                showNotice("\(selectedTrack?.percussionHit(note.pitch)?.name ?? "That pitch") already starts here.")
                return false
            }
        }
        return true
    }

    func insert(_ source: [Note], at tick: Int) {
        guard let start = source.map(\.start).min(), let track = selectedTrack else { return }
        let offset = max(0, tick) - start
        let notes = source.map { note -> Note in
            var copy = note
            copy.id = UUID().uuidString
            copy.start += offset
            return copy
        }
        guard notes.allSatisfy({ $0.start <= score.lengthTicks - $0.duration }) else {
            showNotice("Extend the score or move the caret earlier to fit these notes.")
            return
        }
        guard accepts(notes, alongside: track.notes) else { return }
        editTrack(selectedTrackID, "Insert Notes") { $0.notes.append(contentsOf: notes) }
        guard let first = notes.first, selectedTrack?.notes.contains(where: { $0.id == first.id }) == true else { return }
        let end = notes.map { $0.start + $0.duration }.max() ?? entryTick
        noteEntered(at: start + offset, end: end, ids: Set(notes.map(\.id)), adding: false)
    }

    func duplicateSelection() {
        let notes = selectedNotes
        guard let end = notes.map({ $0.start + $0.duration }).max() else { return }
        insert(notes, at: end)
    }

    func toggleLoop() {
        playIntroOnce = false
        edit("Toggle Cycle") { $0.loopEnabled.toggle() }
    }

    var canPlayIntro: Bool { score.loopEnabled && score.loopStart > 0 }

    func toggleLoopIntro() {
        guard canPlayIntro else { return }
        playIntroOnce = false
        let rewind = !score.loopIntro && !isPlaying && !isLoading
        edit("Play Intro Before Cycle", recordPosition: rewind) { $0.loopIntro.toggle() }
        if rewind { seek(to: 0) }
    }

    func loopSelection() {
        guard let range = phraseRange else { return }
        setCycle(range)
    }

    func setCycle(_ range: Range<Int>) {
        guard !range.isEmpty, range.lowerBound >= 0, range.upperBound <= score.lengthTicks else { return }
        edit("Set Cycle") {
            $0.loopStart = range.lowerBound
            $0.loopEnd = range.upperBound
            $0.loopEnabled = true
        }
        seek(to: range.lowerBound)
    }

    func audition(pitch: Int, trackID: String? = nil, velocity: Int = 96) {
        audition(note: Note(pitch: pitch, start: min(entryTick, score.lengthTicks - 1), duration: duration,
                            velocity: velocity), trackID: trackID)
    }

    func audition(note: Note, trackID: String? = nil) {
        guard !isPlaying, !isLoading else { return }
        let source = score.resolvingMissingInstruments()
        guard let track = source.tracks.first(where: { $0.id == (trackID ?? selectedTrackID) }),
              track.percussion == nil || track.percussionHit(note.pitch) != nil else { return }
        conductor.audition(track, note: note, in: source)
    }

    func seek(to tick: Int) {
        stopPreview()
        stepChord = StepChord()
        let target = min(score.lengthTicks, max(tick, 0))
        playIntroOnce = canPlayIntro && target < score.loopStart && !score.loopIntro
        if isPlaying || isLoading {
            conductor.play(playbackScore, from: target)
        } else {
            conductor.seek(to: target)
        }
    }

    func moveBar(_ delta: Int) {
        seek(to: returnPosition + delta * score.ticksPerBar)
    }

    func seekToBarline(forward: Bool) {
        let bar = max(1, score.ticksPerBar)
        let tick = returnPosition
        let index = forward ? tick / bar + 1 : max(0, tick - 1) / bar
        let target = index * bar
        if target >= score.lengthTicks, !score.loopEnabled, isPlaying || isLoading {
            conductor.stop()
        }
        seek(to: target)
    }

    var playbackScore: Score {
        var copy = score.resolvingMissingInstruments()
        if playIntroOnce && canPlayIntro { copy.loopIntro = true }
        return copy
    }

    func togglePlayback() {
        if isPreviewing { stopPreview(); return }
        stepChord = StepChord()
        if isPlaying || isLoading {
            conductor.stop()
        } else {
            if !deferredPlugins.isEmpty {
                allowPreload(of: score.tracks.compactMap(\.instrument) + score.tracks.flatMap(\.effects)
                             + score.auxes.flatMap(\.effects))
            }
            let tick = playhead >= score.lengthTicks ? 0 : playhead
            conductor.play(playbackScore, from: tick)
        }
    }

    func cancelLoading() {
        if isPreviewing { stopPreview() }
        else if isLoading { conductor.stop() }
    }

    func stop() {
        stopPreview()
        conductor.stop()
        seek(to: 0)
    }

    func listen(to source: Score, from start: Int, to end: Int, revision: Bool = false) {
        let lower = max(0, start)
        let upper = min(source.lengthTicks, end)
        guard lower < upper else { showNotice("This passage is outside the score."); return }
        var excerpt = source
        excerpt.loopEnabled = false
        stopPreview()
        pianoEditor?.conductor.stop()
        noteEditor?.stepChord = StepChord()
        conductor.stop()
        preview = (playhead, excerpt, revision)
        conductor.play(excerpt.resolvingMissingInstruments(), from: lower, until: upper)
    }

    func stopPreview() {
        guard let origin = preview?.origin else { return }
        preview = nil
        conductor.stop()
        conductor.seek(to: origin)
        updatePlayback()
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
