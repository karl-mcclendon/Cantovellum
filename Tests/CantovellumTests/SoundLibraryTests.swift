import AppKit
import Orchestra
import ScoreCore
import SwiftUI
import XCTest
@testable import Cantovellum

final class SoundLibraryTests: XCTestCase {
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
            let workspace = Workspace(score: Score(tracks: [track]))
            let editor = SoundEditor(track: track, mark: .staccato)
            let host = NSHostingView(rootView: SoundLibraryView(workspace: workspace, editor: editor))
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
                let filename = advanced ? "SoundTriggers.png" : "SoundLibrary.png"
                try data.write(to: directory.appendingPathComponent(filename), options: .atomic)
            }
        }
    }
}
