import AppKit
import Orchestra
import ScoreCore
import SwiftUI
import XCTest
@testable import Cantovellum

final class SoundLibraryTests: XCTestCase {
    @MainActor
    func testDrumKitSearchAndDefaultUseTheSameInstrumentSlot() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = SoundStore { try SoundLibrary.load(from: url) }
        try store.update { try $0.setDefault(.drumKit) }
        for query in ["GM drum kit", "Drum Kit", "Built-in Drum Kit"] {
            let directory = InstrumentDirectory(library: store.library, search: query)
            XCTAssertEqual(directory.submitted(currentProgram: 117), .drumKit)
            XCTAssertEqual(directory.groups.flatMap(\.sounds), [.drumKit])
        }
        let part = store.makePart(.lookup(117))
        XCTAssertEqual(part.name, "Drum Kit")
        XCTAssertEqual(part.clef, .bass)
        XCTAssertEqual(part.currentSound, .drumKit)
        let workspace = Workspace(score: Score(), sounds: store)
        workspace.addTrack(program: 117)
        XCTAssertEqual(workspace.selectedTrack?.currentSound, .builtIn(program: 117))
        XCTAssertEqual(workspace.selectedTrack?.name, "Melodic Tom")
        workspace.addTrack(program: 117, drumKit: true)
        XCTAssertEqual(workspace.selectedTrack?.currentSound, .drumKit)
        XCTAssertEqual(workspace.selectedTrack?.name, "Drum Kit")
    }

    func testAuditionFallbackFitsActiveBBCPatchesOnly() {
        let bbc = Plugin(subtype: "Sant", manufacturer: "SpFi")
        let expected = [9: 88, 13: 79, 14: 67, 43: 43, 47: 48, 57: 53, 58: 41, 72: 84, 117: 60]
        for fallback in [60, 72] {
            for (program, pitch) in expected {
                var track = Track(program: program, instrument: bbc)
                XCTAssertEqual(track.auditionPitch(fallback: fallback), pitch)
                track.instrument?.bypass = true
                XCTAssertEqual(track.auditionPitch(fallback: fallback), fallback)
            }
            let others: [Plugin?] = [nil, Plugin(subtype: "Sant", manufacturer: "Test"), Plugin(name: "BBC Symphony Orchestra")]
            for other in others {
                XCTAssertEqual(Track(program: 43, instrument: other).auditionPitch(fallback: fallback), fallback)
            }
            XCTAssertEqual(Track(program: 73, instrument: bbc).auditionPitch(fallback: fallback), fallback)
        }
    }

    @MainActor
    func testConcurrentReplacementDoesNotPublishStaleSnapshotOrMissPostSaveDeletion() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = SoundStore {
            let snapshot = try SoundLibrary.load(from: url)
            if snapshot.revision == 2 {
                var writer = snapshot
                try writer.save(SoundPreset(name: "Third", program: 73), makeDefault: true)
            }
            return snapshot
        }
        _ = try store.update { try $0.save(SoundPreset(name: "First", program: 73)) }
        var writer = try SoundLibrary.load(from: url)
        try writer.save(SoundPreset(name: "Second", program: 73))
        var revisions = [Int]()
        let monitor = store.$library.sink { revisions.append($0.revision) }
        defer { monitor.cancel() }
        await store.refreshIfNeeded()
        XCTAssertEqual(revisions, [1])
        await store.refreshIfNeeded()
        await store.refreshIfNeeded()
        XCTAssertEqual(revisions, [1, 3])
        XCTAssertEqual(store.library.defaultSound(for: 73).name, "Third")

        let other = SoundStore { try SoundLibrary.load(from: url) }
        try FileManager.default.removeItem(at: url)
        await other.refreshIfNeeded()
        _ = try other.update { try $0.save(SoundPreset(name: "Another", program: 73)) }
        try FileManager.default.removeItem(at: url)
        await other.refreshIfNeeded()
        XCTAssertTrue(other.library.sounds.isEmpty)
    }

    @MainActor
    func testExternalLibraryRefreshPreservesOpenEditorDraftAndUsesNewDefaultOnlyForNewParts() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = SoundStore { try SoundLibrary.load(from: url) }
        var writer = SoundLibrary(url: url)
        let flute = Instrument.lookup(73)
        let one = try writer.save(SoundPreset(name: "Solo flute", program: 73), makeDefault: true)
        await store.refreshIfNeeded()
        let bob = try Track(name: "Bob", program: 73).applyingSound(one)
        let workspace = Workspace(score: Score(tracks: [bob]), sounds: store)
        workspace.editSound(trackID: bob.id)
        let editor = try XCTUnwrap(workspace.soundEditor)
        var draft = editor.track.currentSound
        draft.setMapping(.init(written: .staccato, technique: "Local edit", gate: 0.3))
        var revisions = [Int]()
        let monitor = store.$library.sink { revisions.append($0.revision) }
        defer { monitor.cancel() }
        await store.refreshIfNeeded()
        await store.refreshIfNeeded()
        XCTAssertEqual(revisions, [1])

        var latest = one
        latest.setMapping(.init(written: .staccato, technique: "New version", gate: 0.6))
        let two = try writer.save(latest)
        let alternate = try writer.save(SoundPreset(name: "Another flute", program: 73), makeDefault: true)
        await store.refreshIfNeeded()
        XCTAssertEqual(revisions, [1, 3])
        XCTAssertEqual(store.library.sounds(for: 73), [two, alternate])
        XCTAssertEqual(store.library.defaultSound(for: 73), alternate)
        XCTAssertEqual(workspace.soundEditor?.id, editor.id)
        XCTAssertEqual(workspace.soundEditor?.track.currentSound, one)
        XCTAssertEqual(workspace.selectedTrack?.currentSound, one)
        XCTAssertFalse(workspace.isDirty)
        XCTAssertThrowsError(try store.update { try $0.save(draft) })
        XCTAssertEqual(draft.mapping(for: .staccato).technique, "Local edit")
        XCTAssertEqual(workspace.makePart(flute).currentSound, alternate)

        workspace.reviewPlugins = { _ in XCTFail("Unexpected review for a saved default."); return false }
        let external = SoundPreset(name: "External flute", program: 73,
                                   instrument: Plugin(subtype: "Fake", manufacturer: "Test", state: Data([1])))
        let expected = try writer.save(external, makeDefault: true)
        await store.refreshIfNeeded()
        XCTAssertEqual(workspace.makePart(flute).currentSound, expected)
        XCTAssertEqual(workspace.selectedTrack, bob)
    }

    @MainActor
    func testRefreshHandlesMalformedDeletedAndRecreatedLibrary() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = SoundStore { try SoundLibrary.load(from: url) }
        try Data("invalid".utf8).write(to: url, options: .atomic)
        await store.refreshIfNeeded()
        XCTAssertNotNil(store.problem)
        XCTAssertEqual(store.library.url, url)
        try FileManager.default.removeItem(at: url)
        await store.refreshIfNeeded()
        XCTAssertNil(store.problem)
        XCTAssertTrue(store.library.sounds.isEmpty)
        var writer = SoundLibrary(url: url)
        let saved = try writer.save(SoundPreset(name: "Restored", program: 73))
        await store.refreshIfNeeded()
        XCTAssertEqual(store.library.sounds, [saved])
    }

    @MainActor
    func testPlayingDirectionCanBeChangedOrClearedOnAnyHeadOfChord() async throws {
        let first = Note(pitch: 60, direction: .pizzicato)
        let second = Note(pitch: 64)
        let later = Note(pitch: 64, start: 480, direction: .pizzicato)
        let workspace = Workspace(score: Score(tracks: [Track(notes: [first, second, later])]))
        workspace.selectedNoteIDs = [second.id]
        workspace.setDirection(.arco)
        XCTAssertEqual(workspace.selectedTrack?.notes.map(\.direction), [nil, .arco, .pizzicato])
        workspace.selectedNoteIDs = [first.id]
        workspace.setDirection(nil)
        XCTAssertEqual(workspace.selectedTrack?.notes.map(\.direction), [nil, nil, .pizzicato])
        workspace.undo()
        XCTAssertEqual(workspace.selectedTrack?.notes.map(\.direction), [nil, .arco, .pizzicato])
    }

    func testRestoringOriginalRowsAndPatchClearsOverridesAfterReload() throws {
        let row = ArticulationMapping(written: .staccato, technique: "Soft", gate: 0.55)
        let original = SoundPreset(name: "Flute", program: 73, revision: 1, instrument: Plugin(state: Data([1])),
                                   patch: "Long", mappings: [row])
        var edited = original
        edited.mappings[0].gate = 0.35
        edited.setMapping(.init(written: .accent, technique: "Accented"))
        edited.patch = "Short"
        edited.capturePatch(Data([2]))
        XCTAssertEqual(edited.localMarks, [.staccato, .accent])
        var restored = try JSONDecoder().decode(SoundPreset.self, from: JSONEncoder().encode(edited))
        restored.patch = original.patch
        restored.capturePatch(Data([1]))
        XCTAssertNil(restored.localPatch)
        restored.setMapping(row)
        XCTAssertEqual(restored.localMarks, [.accent])
        restored.setMapping(original.mapping(for: .accent))
        XCTAssertNil(restored.localMarks)
        XCTAssertEqual(restored, original)
    }

    @MainActor
    func testMappedInstrumentUsesIsolatedEditorAndSuspendsSwitchesOnPatchChange() async throws {
        let original = Data([1, 2, 3])
        var sound = SoundPreset(name: "Mapped flute", program: 73, instrument: Plugin(state: original))
        sound.setMapping(.init(written: .normal, technique: "Long", trigger: .init(kind: .keyswitch, number: 1)))
        sound.setMapping(.init(written: .staccato, technique: "Short", trigger: .init(kind: .keyswitch, number: 2)))
        var track = Track(name: "Bob", program: 73, notes: [Note(pitch: 75, articulation: .staccato)])
        try track.applySound(sound)
        let workspace = Workspace(score: Score(tracks: [track]))
        workspace.editPlugin(in: track)
        XCTAssertNil(workspace.closePluginEditors)
        let editor = try XCTUnwrap(workspace.soundEditor)
        XCTAssertTrue(editor.editPatch)
        var draft = editor.track.currentSound
        draft.capturePatch(original)
        XCTAssertEqual(draft, sound)
        draft.capturePatch(Data([4, 5]))
        XCTAssertEqual(draft.mapping(for: .normal).trigger.kind, .unverified)
        XCTAssertEqual(draft.mapping(for: .staccato).trigger.kind, .unverified)
        XCTAssertEqual(workspace.selectedTrack?.currentSound, sound)
        try track.applySound(draft)
        XCTAssertEqual(track.instrument?.state, Data([4, 5]))
        XCTAssertNil(track.playbackPlan.first?.trigger)
    }

    func testPreflightBlocksKeyswitchConflictAndMissingRestore() throws {
        var sound = SoundPreset(name: "Missing", program: 73, instrument: Plugin(subtype: "Gone", manufacturer: "Fake"))
        sound.setMapping(.init(written: .normal, technique: "Long",
                               trigger: SoundTrigger(kind: .keyswitch, number: 60)))
        let part = Track(name: "Bob", program: 73, notes: [Note(pitch: 60)])
        XCTAssertThrowsError(try part.applyingSound(sound)) { error in
            XCTAssertTrue(error.localizedDescription.contains("keyswitch"))
        }
        sound.instrument?.bypass = true
        let fallback = try part.applyingSound(sound)
        XCTAssertTrue(fallback.currentSound.instrument?.bypass == true)
        sound.instrument?.bypass = false
        XCTAssertThrowsError(try fallback.applyingSound(sound))
        let empty = Track(name: "Bob", program: 73)
        XCTAssertThrowsError(try empty.applyingSound(sound)) { error in
            XCTAssertTrue(error.localizedDescription.contains("unavailable"))
        }
    }

    @MainActor
    func testCompareAndUpdateSelectedVersionsInOneUndo() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        var library = SoundLibrary(url: url)
        let original = try library.save(SoundPreset(name: "Solo", program: 73))
        var alternate = original
        alternate.patch = "Local label"
        alternate.setMapping(.init(written: .staccato, technique: "Short", gate: 0.5))
        let pinned = try JSONDecoder().decode(SoundPreset.self, from: JSONEncoder().encode(alternate))
        XCTAssertEqual(pinned.localMarks, [.staccato])
        XCTAssertEqual(pinned.localPatch, true)
        var update = original
        update.setMapping(.init(written: .accent, technique: "Attack", velocity: 15))
        let saved = try library.save(update)
        XCTAssertNil(saved.localMarks)
        XCTAssertNil(saved.localPatch)
        let bob = try Track(name: "Bob", program: 73, volume: 0.25).applyingSound(pinned)
        let other = try Track(name: "Flute 2", program: 73).applyingSound(original)
        let untouched = try Track(name: "Flute 3", program: 73).applyingSound(original)
        let source = Score(tracks: [bob, other, untouched, Track()])
        let changes = SoundChange.comparison(source.tracks, target: saved)
        XCTAssertEqual(changes.map(\.id), [bob.id, other.id, untouched.id])
        XCTAssertEqual(changes.first?.overrides, ["Patch", "Staccato"])
        XCTAssertTrue(changes.first?.lines.contains { $0.contains("Short") } == true)
        let workspace = Workspace(score: source)
        XCTAssertTrue(try workspace.updateSoundVersion(saved, parts: [bob, other]))
        XCTAssertEqual(workspace.score.tracks[0].currentSound, saved)
        XCTAssertEqual(workspace.score.tracks[0].volume, 0.25)
        XCTAssertEqual(workspace.score.tracks[1].currentSound, saved)
        XCTAssertEqual(workspace.score.tracks[2], untouched)
        XCTAssertThrowsError(try workspace.updateSoundVersion(saved, parts: [untouched, bob]))
        XCTAssertEqual(workspace.score.tracks[2], untouched)
        workspace.undo()
        XCTAssertEqual(workspace.score, source)
    }

    @MainActor
    func testSelectingLibrarySoundSkipsReviewOnlyForCurrentPatch() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        var writer = SoundLibrary(url: url)
        let plugin = Plugin(subtype: "Fake", manufacturer: "Test", state: Data([1]), bypass: true)
        let saved = try writer.save(SoundPreset(name: "Solo flute", program: 73, instrument: plugin))
        let flute = Track(program: 73)
        let store = SoundStore { try SoundLibrary.load(from: url) }
        let workspace = Workspace(score: Score(tracks: [flute]), sounds: store)
        var reviewed = [Plugin]()
        workspace.reviewPlugins = { review in
            reviewed += review.assignments.map(\.plugin)
            return false
        }
        XCTAssertTrue(workspace.useSound(saved, on: flute.id))
        XCTAssertEqual(workspace.selectedTrack?.currentSound, saved)
        XCTAssertTrue(reviewed.isEmpty)
        var changed = saved
        changed.instrument?.state = nil
        XCTAssertFalse(workspace.useSound(changed, on: flute.id))
        XCTAssertEqual(workspace.selectedTrack?.currentSound, saved)
        workspace.undo()
        try writer.remove(saved)
        XCTAssertFalse(workspace.useSound(saved, on: flute.id))
        XCTAssertEqual(workspace.selectedTrack, flute)
        XCTAssertEqual(reviewed, [try XCTUnwrap(changed.instrument), plugin])
    }

    @MainActor
    func testLibraryApprovalUsesExactPluginStateAndSession() async {
        let store = SoundStore { SoundLibrary() }
        let track = Track(name: "Bob", program: 73)
        var sound = SoundPreset(name: "Flute", program: 73, instrument: Plugin(state: Data([1])))
        var reviewed = [PluginReview]()
        var consent = false
        func review(_ prompt: PluginReview) -> Bool {
            reviewed.append(prompt)
            return consent
        }
        XCTAssertFalse(store.approve(sound, for: track, review: review))
        XCTAssertEqual(reviewed.first?.assignments.first?.plugin.state, sound.instrument?.state)
        XCTAssertEqual(reviewed.first?.librarySound, "Flute")
        consent = true
        XCTAssertTrue(store.approve(sound, for: track, review: review))
        consent = false
        XCTAssertTrue(store.approve(sound, for: track, review: review))
        XCTAssertEqual(reviewed.count, 2)
        let another = SoundStore { SoundLibrary() }
        XCTAssertFalse(another.approve(sound, for: track, review: review))
        sound.instrument?.state = Data([2])
        XCTAssertFalse(store.approve(sound, for: track, review: review))
        sound.instrument?.state = Data([1])
        sound.instrument?.subtype = "test"
        XCTAssertFalse(store.approve(sound, for: track, review: review))
        XCTAssertEqual(reviewed.count, 5)
        XCTAssertTrue(store.approve(.builtIn(program: 73), for: track, review: review))
        XCTAssertEqual(reviewed.count, 5)
    }

    @MainActor
    func testInstrumentSetupWithoutPartsUsesSharedDefaultsAcrossProjects() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = SoundStore { try SoundLibrary.load(from: url) }
        let score = Score()
        let workspace = Workspace(score: score, sounds: store)
        XCTAssertNil(workspace.selectedTrack)
        workspace.configureInstruments()
        let editor = try XCTUnwrap(workspace.soundEditor)
        XCTAssertTrue(editor.isGlobal)
        XCTAssertEqual(editor.track.currentSound, .builtIn(program: 0))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))

        let cello = Instrument.lookup(42)
        var sound = SoundPreset(name: "Cello section", program: cello.program)
        sound.setMapping(.init(written: .staccato, technique: "Short", gate: 0.3))
        let saved = try store.update { try $0.save(sound, makeDefault: true) }
        let preview = SoundEditor.preview(for: cello, library: store.library)
        XCTAssertEqual(preview.currentSound, saved)
        XCTAssertEqual(preview.clef, cello.clef)
        let other = Workspace(score: Score(), sounds: SoundStore { try SoundLibrary.load(from: url) })
        let part = other.makePart(cello)
        XCTAssertEqual(part.currentSound, saved)
        try store.update { try $0.setDefault(.builtIn(program: cello.program)) }
        XCTAssertEqual(other.makePart(cello).currentSound, .builtIn(program: cello.program))
        XCTAssertEqual(part.currentSound, saved)
        XCTAssertEqual(workspace.score, score)
        XCTAssertFalse(workspace.isDirty)
        XCTAssertNil(workspace.undoName)
    }

    @MainActor
    func testInstrumentSetupUsesLatestDefaultAndLeavesSelectedPartIntact() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        var writer = SoundLibrary(url: url)
        let pinned = try writer.save(SoundPreset(name: "Solo", program: 73), makeDefault: true)
        let note = Note(pitch: 72, articulation: .staccato)
        var part = Track(name: "Bob", program: 73, clef: .alto, volume: 0.42, pan: 0.22, mute: true,
                         notes: [note], controls: [Control(number: 11)], effects: [Plugin(type: "aufx")])
        try part.applySound(pinned)
        let score = Score(tracks: [part])
        let workspace = Workspace(score: score, sounds: SoundStore { try SoundLibrary.load(from: url) })
        workspace.selectedNoteIDs = [note.id]
        workspace.reviewPlugins = { _ in XCTFail("Browsing should not load an instrument."); return false }
        let unavailable = Plugin(subtype: "Gone", manufacturer: "Test", state: Data([1]))
        let latest = try writer.save(SoundPreset(name: "Section", program: 73, instrument: unavailable), makeDefault: true)
        workspace.configureInstruments()
        let editor = try XCTUnwrap(workspace.soundEditor)
        XCTAssertTrue(editor.isGlobal)
        XCTAssertFalse(editor.focusMapping)
        XCTAssertEqual(editor.mark, .normal)
        XCTAssertNotEqual(editor.track.id, part.id)
        var expected = Track(id: editor.track.id, name: "Flute", program: 73)
        try expected.applySound(latest)
        XCTAssertEqual(editor.track, expected)
        workspace.editSound()
        XCTAssertEqual(workspace.soundEditor?.id, editor.id)
        workspace.soundEditor = nil
        workspace.editSound()
        let local = try XCTUnwrap(workspace.soundEditor)
        XCTAssertFalse(local.isGlobal)
        XCTAssertFalse(local.focusMapping)
        XCTAssertEqual(local.track, part)
        XCTAssertEqual(local.mark, .staccato)
        workspace.configureInstruments()
        XCTAssertEqual(workspace.soundEditor?.id, local.id)
        XCTAssertEqual(workspace.score, score)
        XCTAssertEqual(workspace.selectedNoteIDs, [note.id])
        XCTAssertFalse(workspace.isDirty)
        XCTAssertNil(workspace.undoName)
    }

    @MainActor
    func testInstrumentBrowserFindsEveryInstrumentAndSearchesSavedAlternatives() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        var library = SoundLibrary(url: url)
        let groups = InstrumentDirectory(library: library).groups
        XCTAssertEqual(groups.flatMap(\.sounds), Instrument.all.flatMap { SoundPreset.builtIns(for: $0.program) })
        XCTAssertTrue(groups.allSatisfy { Set($0.sounds.map(\.writtenInstrument.family)).count == 1 })
        try library.save(SoundPreset(name: "Warm", program: 42))
        try library.save(SoundPreset(name: "Soft", program: 73), makeDefault: true)
        let plugin = Plugin(name: "Studio: Chamber Winds", state: Data([1]))
        try library.save(SoundPreset(name: "Section", program: 73, instrument: plugin, patch: "Airy"))
        func programs(_ query: String, savedOnly: Bool = false) -> [Int] {
            let results = InstrumentDirectory(library: library, search: query).groups.flatMap(\.sounds)
            return Set(results.filter { !savedOnly || $0.revision > 0 }.map(\.program)).sorted()
        }
        XCTAssertEqual(programs("", savedOnly: true), [42, 73])
        XCTAssertEqual(programs("violoncello"), [42])
        XCTAssertEqual(programs("  strings  ", savedOnly: true), [42])
        XCTAssertEqual(programs("flute CHAMBER airy section"), [73])
        XCTAssertTrue(programs("soft airy").isEmpty)
        XCTAssertTrue(programs("oboe", savedOnly: true).isEmpty)
    }

    @MainActor
    func testInstrumentSearchOnlyOpensAnUnambiguousSavedSoundOnReturn() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        var library = SoundLibrary(url: url)
        let plugin = Plugin(name: "Studio: Chamber Winds", state: Data([1]))
        let solo = try library.save(SoundPreset(name: "Solo", program: 73, instrument: plugin), makeDefault: true)
        let alternate = try library.save(SoundPreset(name: "Solo breath", program: 73, instrument: plugin, patch: "Airy"))
        let cello = try library.save(SoundPreset(name: "Cello", program: 42, patch: "Airy"))

        func submitted(_ search: String) -> SoundPreset? {
            InstrumentDirectory(library: library, search: search).submitted(currentProgram: 73)
        }

        XCTAssertEqual(submitted("flute AIRY"), alternate)
        XCTAssertEqual(submitted("breath"), alternate)
        XCTAssertEqual(submitted("solo"), solo)
        XCTAssertNil(submitted("chamber winds"))
        XCTAssertNil(submitted("airy"))
        XCTAssertEqual(submitted("cello"), cello)
        XCTAssertNil(submitted("violoncello"))
        XCTAssertNil(submitted("strings"))
        XCTAssertNil(submitted("unknown"))
        XCTAssertNil(submitted(""))
    }

    @MainActor
    func testLibraryCatalogSearchAndSelectionKeepScoreCopiesSeparate() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        var library = SoundLibrary(url: url)
        let source = Plugin(name: "Xfer: Serum", state: Data([1]))
        let tide = try library.save(SoundPreset(name: "Glass Tide", instrument: source, patch: "Tidal"))
        XCTAssertNil(InstrumentDirectory(library: library, search: "piano").key(for: tide))
        var withFallback = tide
        withFallback.program = 73
        XCTAssertFalse(InstrumentSearch("flute").matches(withFallback))
        var change = tide
        change.family = "Ambient"
        change.collection = "My synths"
        change.partName = "Glass Atmosphere"
        change.program = 89
        let revision = try library.save(change)
        let directory = InstrumentDirectory(library: library, current: tide, selected: revision)
        XCTAssertEqual(directory.groups.prefix(2).map(\.id), [.score, .saved("Ambient")])
        let pinned = try XCTUnwrap(directory.key(for: tide))
        let saved = try XCTUnwrap(directory.key(for: revision))
        XCTAssertNotEqual(pinned, saved)
        XCTAssertEqual(directory.sound(for: pinned), tide)
        XCTAssertEqual(directory.sound(for: saved), revision)
        let search = InstrumentDirectory(library: library, search: "serum ambient synths atmosphere tidal")
        XCTAssertEqual(search.submitted(currentProgram: 0), revision)
        var local = revision
        local.patch = "Another patch"
        let variants = InstrumentDirectory(library: library, current: local, selected: local, search: "Glass Tide")
        XCTAssertEqual(variants.groups.flatMap(\.sounds), [local, revision])
        XCTAssertNil(variants.submitted(currentProgram: 89))
        let exact = InstrumentDirectory(library: library, current: revision, selected: revision, search: "Glass Tide")
        XCTAssertEqual(exact.groups.flatMap(\.sounds), [revision])
    }

    func testPluginBrowserGroupsEditionsAndNeverUsesAnAssignedPatchAsANewSource() throws {
        let available = Plugin(subtype: "Sant", manufacturer: "SpFi", name: "BBC Symphony Orchestra")
        var source = available
        source.state = Data([1])
        let core = SoundPreset(name: "BBC Core Flute", instrument: source, collection: "Core")
        source.state = Data([2])
        let discover = SoundPreset(name: "Solo Flute", instrument: source, collection: "Discover")
        let opus = Plugin(subtype: "Opus", manufacturer: "East", name: "EastWest: Opus", state: Data([3]), bypass: true)
        let pipes = SoundPreset(name: "Pipes", instrument: opus)
        let sources = InstrumentSource.sources(installed: [available], saved: [core, discover, pipes], selected: opus)
        XCTAssertEqual(sources.count, 3)
        let bbc = try XCTUnwrap(sources.first { InstrumentSearch("bbcso spitfire").matches($0.plugin) })
        let directory = InstrumentDirectory(library: SoundLibrary(), current: discover, search: "BBCSO Discover")
        XCTAssertEqual(directory.submitted(currentProgram: 0), discover)
        XCTAssertTrue(bbc.available)
        XCTAssertEqual(bbc.instruments, [core, discover])
        XCTAssertEqual(bbc.plugin, available)
        let missing = try XCTUnwrap(sources.first { InstrumentSearch("Opus").matches($0.plugin) })
        XCTAssertFalse(missing.available)
        XCTAssertEqual(missing.instruments, [pipes])
        XCTAssertNil(missing.plugin?.state)
        XCTAssertEqual(missing.plugin?.bypass, false)
        XCTAssertEqual(sources.last?.id, .builtIn)
    }

    @MainActor
    func testNewPartsLoadRevisedSoundsAndPreserveEarlierVersion() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = SoundStore { try SoundLibrary.load(from: url) }
        let flute = Instrument.lookup(73)
        let first = try store.update {
            try $0.save(SoundPreset(name: "Short", program: 73), makeDefault: true)
        }
        let bob = store.makePart(flute)
        var library = try SoundLibrary.load(from: url)
        var updated = first
        updated.setMapping(.init(written: .staccato, technique: "Shorter", match: .fallback, gate: 0.25))
        let second = try library.save(updated)
        XCTAssertEqual(store.makePart(flute).sound, second)
        try store.update { try $0.remove(second) }
        XCTAssertEqual(store.makePart(flute).currentSound, .builtIn(program: 73))
        XCTAssertEqual(bob.sound, first)
    }

    @MainActor
    func testAssignmentAndUndoPreserveWrittenMusicMixAndAutomation() async throws {
        let notes = [Note(pitch: 72, articulation: .staccato), Note(pitch: 72, start: 480)]
        let bob = Track(name: "Bob", program: 73, clef: .alto, volume: 0.42, pan: 0.22, notes: notes,
                        controls: [Control(number: 11)], effects: [Plugin(type: "aufx")])
        let workspace = Workspace(score: Score(tracks: [bob]))
        workspace.selectedNoteIDs = Set(notes.map(\.id))
        let sound = SoundPreset(name: "Soft flute", program: 73, revision: 2)
        XCTAssertTrue(workspace.useSound(sound, on: bob.id))
        var expected = bob
        try expected.applySound(sound)
        XCTAssertEqual(workspace.selectedTrack, expected)
        workspace.toggleSlur()
        XCTAssertTrue(workspace.selectedTrack?.notes.first?.slurStart == true)
        XCTAssertTrue(workspace.selectedTrack?.notes.last?.slurEnd == true)
        workspace.undo()
        workspace.toggleTie()
        XCTAssertTrue(workspace.selectedTrack?.notes.first?.tieToNext == true)
        workspace.undo()
        workspace.undo()
        XCTAssertEqual(workspace.selectedTrack, bob)
        XCTAssertEqual(workspace.selectedNoteIDs, Set(notes.map(\.id)))
    }

    @MainActor
    func testLibraryLayout() async throws {
        _ = NSApplication.shared
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = SoundStore { try SoundLibrary.load(from: url) }
        for advanced in [false, true] {
            var track = Track(name: "Bob", program: 73)
            if advanced {
                var sample = SoundPreset(name: "Flute patch", program: 73, revision: 1, instrument: Plugin())
                sample.applyTemplate(.bbcsoCoreFlute)
                for (number, mark) in [Articulation.normal, .staccato].enumerated() {
                    var row = sample.mapping(for: mark)
                    row.trigger = SoundTrigger(kind: .keyswitch, number: number)
                    sample.setMapping(row)
                }
                try track.applySound(sample)
            }
            let workspace = Workspace(score: Score(tracks: [track]), sounds: store)
            workspace.editSound(mark: .staccato)
            try snapshot(workspace, filename: advanced ? "SoundTriggers.png" : "SoundLibrary.png")
        }
        let solo = try store.update {
            try $0.save(SoundPreset(name: "Solo flute", program: 73, instrument: Plugin(state: Data([1])),
                                    patch: "Concert flute", family: "Woodwinds", collection: "Chamber"), makeDefault: true)
        }
        _ = try store.update { try $0.save(SoundPreset(name: "Flute section", program: 73)) }
        let plugin = Plugin(subtype: "Gone", manufacturer: "Test", name: "EastWest: Opus", state: Data([2]))
        let pipes = SoundPreset(name: "Highland Pipes", program: 0, instrument: plugin, patch: "Pipes")
        let parts = try [solo.makeTrack(name: "Flute I"), solo.makeTrack(name: "Flute II · Principal and Alto Doubling"),
                         pipes.makeTrack(name: "Bagpipes")]
        let workspace = Workspace(score: Score(title: "North Sea", tracks: parts), sounds: store)
        workspace.configureInstruments()
        try snapshot(workspace, filename: "InstrumentSetup.png")
        workspace.soundEditor = nil
        _ = try store.update { try $0.save(solo) }
        workspace.editSound(trackID: parts[1].id)
        try snapshot(workspace, filename: "InstrumentAssigned.png")
        try snapshot(workspace, filename: "InstrumentAssignedCompact.png", compact: true)
        workspace.soundEditor = nil
        workspace.editSound(trackID: parts[2].id)
        try snapshot(workspace, filename: "InstrumentMissing.png")
        try snapshot(workspace, filename: "InstrumentMissingCompact.png", compact: true)
        workspace.soundEditor = nil
        workspace.configureInstruments(section: .plugins)
        try snapshot(workspace, filename: "InstrumentPlugins.png")
        workspace.soundEditor = nil
        let ensemble = store.library.palette(name: "Concert Draft", tracks: parts)
        _ = try store.update { try $0.savePalette(ensemble) }
        workspace.configureInstruments(section: .palettes)
        try snapshot(workspace, filename: "InstrumentPalettes.png")
        try snapshot(workspace, filename: "InstrumentPalettesCompact.png", compact: true)
        XCTAssertEqual(workspace.score.tracks, parts)
        XCTAssertNil(workspace.undoName)

        func snapshot(_ workspace: Workspace, filename: String, compact: Bool = false) throws {
            let editor = try XCTUnwrap(workspace.soundEditor)
            let size = compact ? CGSize(width: 900, height: 580) : nil
            let host = NSHostingView(rootView: SoundLibraryView(workspace: workspace, editor: editor, availableSize: size))
            if let size {
                XCTAssertLessThanOrEqual(host.fittingSize.width, size.width)
                XCTAssertLessThanOrEqual(host.fittingSize.height, size.height)
            }
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertGreaterThan(data.count, 8192)
            if let path = ProcessInfo.processInfo.environment["CANTOVELLUM_PREVIEW_DIR"] {
                let directory = URL(fileURLWithPath: path, isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try data.write(to: directory.appendingPathComponent(filename), options: .atomic)
            }
        }
    }
}
