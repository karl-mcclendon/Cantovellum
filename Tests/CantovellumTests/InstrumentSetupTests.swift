import AppKit
import ScoreCore
import XCTest
@testable import Cantovellum

final class InstrumentSetupTests: XCTestCase {
    @MainActor
    private func makeStore() -> SoundStore {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return SoundStore { try SoundLibrary.load(from: url) }
    }

    @MainActor
    func testEmptyProjectStartsWithoutPartsAndAcceptsConfiguredInstruments() throws {
        let workspace = Workspace(score: Score.empty(), sounds: makeStore())
        workspace.newEmptyProject()
        XCTAssertTrue(workspace.score.tracks.isEmpty)
        workspace.addTrack()
        XCTAssertEqual(workspace.soundEditor?.section, .instruments)
        workspace.soundEditor = nil
        let instrument = SoundPreset(name: "Glass Tide")
        XCTAssertTrue(try workspace.addInstrument(instrument))
        let part = try XCTUnwrap(workspace.selectedTrack)
        XCTAssertEqual(workspace.score.tracks, [part])
        XCTAssertEqual(part.currentSound, instrument)
        XCTAssertEqual(MixerFamily(part), .other)
        try workspace.score.validate()
    }

    @MainActor
    func testPaletteCreatesIndependentPartsAndDoesNotFollowSubsequentLibraryChanges() throws {
        let store = makeStore()
        let core = try store.update { try $0.save(SoundPreset(name: "Core Flute", program: 73, partName: "Flute")) }
        let glass = try store.update { try $0.save(SoundPreset(name: "Glass Tide", family: "Synths", preferredClef: .alto)) }
        let rows = [PalettePart(name: "Flute I", instrumentID: core.id),
                    PalettePart(name: "Flute II", instrumentID: core.id),
                    PalettePart(name: "Glass Atmosphere · Upper Harmonics", instrumentID: glass.id)]
        let palette = try store.update { try $0.savePalette(InstrumentPalette(name: "Chamber Glass", parts: rows)) }
        let workspace = Workspace(score: Score(), sounds: store)
        workspace.configureInstruments(section: .palettes)
        XCTAssertEqual(workspace.soundEditor?.section, .palettes)
        XCTAssertTrue(try workspace.newFromPalette(palette))
        XCTAssertNil(workspace.soundEditor)
        let parts = workspace.score.tracks
        XCTAssertEqual(parts.map(\.name), rows.map(\.name))
        XCTAssertEqual(Set(parts.map(\.id)).count, 3)
        XCTAssertEqual(parts[2].clef, .alto)
        XCTAssertEqual(MixerFamily(parts[2]), .other)
        let bass = SoundPreset(name: "Kontakt Bass Flute", family: "Woodwinds", collection: "Winds", preferredClef: .bass)
        XCTAssertTrue(try workspace.applySound(bass, on: parts[1]))
        XCTAssertEqual(workspace.score.tracks[0], parts[0])
        XCTAssertEqual(workspace.score.tracks[1].name, "Flute II")
        XCTAssertEqual(workspace.score.tracks[1].clef, .treble)
        XCTAssertEqual(workspace.score.tracks[1].currentSound, bass)
        XCTAssertEqual(MixerFamily(workspace.score.tracks[1]), .winds)
        XCTAssertTrue(MixerPart(index: 1, track: workspace.score.tracks[1]).matches("Kontakt"))
        let current = workspace.score
        var changed = palette
        changed.parts.removeLast()
        _ = try store.update { try $0.savePalette(changed) }
        XCTAssertThrowsError(try workspace.newFromPalette(palette))
        XCTAssertEqual(workspace.score, current)
        workspace.undo()
        XCTAssertEqual(workspace.score.tracks, parts)
        XCTAssertTrue(try workspace.addInstrument(glass))
        XCTAssertEqual(workspace.score.tracks.count, 4)
        XCTAssertEqual(workspace.selectedTrack?.name, "Glass Tide")
        XCTAssertEqual(workspace.selectedTrack?.clef, .alto)
    }

    @MainActor
    func testMissingSourceFallsBackForPlaybackAndPreservesIntentAcrossSaveAndReopen() throws {
        let store = makeStore()
        let plugin = Plugin(subtype: "Gone", manufacturer: "Fake", name: "Missing Opus", state: Data([1, 2, 3]))
        let pipes = SoundPreset(name: "Highland Pipes", instrument: plugin, family: "Pipes")
        var part = try pipes.makeTrack()
        part.notes = [Note(pitch: 68, articulation: .staccato)]
        let workspace = Workspace(score: Score(tracks: [part]), sounds: store)
        XCTAssertTrue(workspace.playbackScore.tracks[0].instrument?.bypass == true)
        XCTAssertEqual(workspace.playbackScore.tracks[0].playbackSound, .builtIn(program: 0))
        XCTAssertEqual(workspace.score.tracks[0], part)
        XCTAssertFalse(workspace.isDirty)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".canto")
        defer { try? FileManager.default.removeItem(at: file) }
        _ = try ScoreStore.save(workspace.score, to: file, expectedRevision: nil)
        let reopened = Workspace(score: try ScoreStore.load(file), sounds: store)
        reopened.editSound(trackID: part.id)
        XCTAssertEqual(reopened.soundEditor?.track.currentSound, pipes)
        reopened.soundEditor = nil
        XCTAssertTrue(try reopened.applySound(.builtIn(program: 109), on: part))
        XCTAssertEqual(reopened.score.tracks[0].notes, part.notes)
        reopened.undo()
        XCTAssertEqual(reopened.score.tracks[0].instrument, plugin)
        XCTAssertEqual(reopened.playbackScore.tracks[0].playbackSound, .builtIn(program: 0))
    }

    @MainActor
    func testLibraryFallbackChangeOffersReviewAndPreservesThePinnedRole() throws {
        let store = makeStore()
        let original = try store.update { try $0.save(SoundPreset(name: "Glass", family: "Synths")) }
        var part = try original.makeTrack(name: "Wind texture", clef: .bass)
        part.controls = [Control(number: 11)]
        var revised = original
        revised.program = 90
        let newer = try store.update { try $0.save(revised) }
        let workspace = Workspace(score: Score(tracks: [part]), sounds: store)
        workspace.editSound(trackID: part.id)
        XCTAssertEqual(workspace.soundEditor?.track.currentSound, original)
        workspace.soundEditor = nil
        workspace.configureInstruments()
        XCTAssertEqual(workspace.soundEditor?.track.currentSound, newer)
        workspace.soundEditor = nil
        XCTAssertTrue(newer.replacesVersion(on: part))
        XCTAssertTrue(try workspace.updateSoundVersion(newer, parts: [part]))
        XCTAssertEqual(workspace.selectedTrack?.currentSound, newer)
        XCTAssertEqual(workspace.selectedTrack?.name, part.name)
        XCTAssertEqual(workspace.selectedTrack?.clef, part.clef)
        XCTAssertEqual(workspace.selectedTrack?.controls, part.controls)
        XCTAssertThrowsError(try workspace.applySound(original, on: part))
    }
}
