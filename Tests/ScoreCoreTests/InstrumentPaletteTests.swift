import Foundation
import ScoreCore
import XCTest

final class InstrumentPaletteTests: XCTestCase {
    private func libraryURL() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder.appendingPathComponent("Sounds.json")
    }

    private func schema(_ url: URL) throws -> Int {
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        return try XCTUnwrap(fields["schemaVersion"] as? Int)
    }

    private var flute: SoundPreset {
        SoundPreset(name: "BBC Core Flute", program: 73, instrument: Plugin(state: Data([1, 2])),
                    patch: "Solo Flute", family: "Woodwinds", collection: "BBCSO Core", partName: "Flute")
    }

    func testAuditionUsesConfiguredInstrumentRangeIndependentlyOfFallback() {
        let legacy = SoundPreset(name: "Solo", program: 73)
        XCTAssertEqual(legacy.suggestedRange, 60...96)
        var assigned = flute
        assigned.program = 0
        XCTAssertEqual(assigned.suggestedRange, legacy.suggestedRange)
        XCTAssertEqual(assigned.auditionRange().source, .suggested)
        XCTAssertFalse(assigned.auditionRange().playable.contains(48))
        let bass = SoundPreset(name: "Kontakt Bass Flute", program: 73, family: "Woodwinds", partName: "Bass Flute")
        XCTAssertNil(bass.suggestedRange)
        XCTAssertEqual(bass.auditionRange().source, .midi)
        XCTAssertTrue(bass.auditionRange().playable.contains(48))
    }

    func testPatchWithNoOptionalFieldsRetainsItsIdentityAcrossFallbackAndSchemaChanges() throws {
        let url = try libraryURL()
        var library = SoundLibrary(url: url)
        let legacy = try library.save(SoundPreset(name: "Legacy", program: 0))
        XCTAssertNil(legacy.usesProgramAsFallback)
        XCTAssertEqual(try schema(url), 1)
        let synth = try library.save(SoundPreset(name: "Glass Tide", instrument: Plugin(name: "Serum")))
        XCTAssertEqual(synth.usesProgramAsFallback, true)
        XCTAssertEqual(synth.program, 0)
        XCTAssertEqual(try schema(url), 2)
        var updated = try SoundLibrary.load(from: url)
        XCTAssertEqual(updated.sounds, [legacy, synth])
        var edit = synth
        edit.program = 73
        let saved = try updated.save(edit)
        let track = try saved.makeTrack()
        XCTAssertEqual(track.name, "Glass Tide")
        XCTAssertNil(track.currentSound.suggestedRange)
        XCTAssertEqual(track.currentSound.auditionRange().source, .midi)
        let score = url.appendingPathExtension("canto")
        try ScoreStore.save(Score(tracks: [track]), to: score, expectedRevision: nil)
        XCTAssertEqual(try ScoreStore.load(score).tracks.first?.currentSound, saved)
    }

    func testUncapturedPluginCanBeConfiguredButNotAssignedOrAddedToPalettes() throws {
        var library = SoundLibrary(url: try libraryURL())
        let pending = try library.save(SoundPreset(name: "Glass Tide", instrument: Plugin(name: "Serum")))
        XCTAssertTrue(pending.needsPatchCapture)
        let palette = InstrumentPalette(name: "Glass", parts: [PalettePart(name: "Pad", instrumentID: pending.id)])
        let revision = library.revision
        var track = Track()
        let original = track
        XCTAssertThrowsError(try track.assignInstrument(pending))
        XCTAssertEqual(track, original)
        XCTAssertThrowsError(try library.setDefault(pending))
        XCTAssertThrowsError(try library.savePalette(palette))
        XCTAssertThrowsError(try library.tracks(for: palette))
        XCTAssertEqual(library.revision, revision)
        var captured = pending
        captured.capturePatch(Data([1]))
        captured = try library.save(captured)
        XCTAssertFalse(captured.needsPatchCapture)
        let saved = try library.savePalette(palette)
        XCTAssertEqual(try library.tracks(for: saved).first?.currentSound, captured)
        var invalid = captured
        invalid.instrument?.state = nil
        XCTAssertThrowsError(try library.save(invalid))
        XCTAssertEqual(try library.tracks(for: saved).first?.currentSound, captured)
        let legacy = SoundPreset(name: "Legacy", program: 0, instrument: Plugin())
        XCTAssertFalse(legacy.needsPatchCapture)
    }

    func testAssignmentChangesOnlyPlaybackAndRoundTripsWithoutLibrary() throws {
        let pad = SoundPreset(name: "Glass Tide", instrument: Plugin(name: "Serum", state: Data([1])),
                              family: "Synth", preferredClef: .bass)
        XCTAssertEqual(pad.program, 0)
        XCTAssertEqual(try pad.makeTrack().name, "Glass Tide")
        XCTAssertEqual(try pad.makeTrack().clef, .bass)
        XCTAssertEqual(try flute.makeTrack().name, "Flute")
        XCTAssertEqual(try SoundPreset.builtIn(program: 42).makeTrack().name, "Cello")
        XCTAssertEqual(try SoundPreset.drumKit.makeTrack().name, "Drum Kit")
        var part = try flute.makeTrack(name: "Flute II", clef: .alto)
        part.pan = 0.3
        part.volume = 0.75
        part.notes = [Note(pitch: 74, articulation: .staccato)]
        part.controls = [Control(number: 11)]
        part.effects = [Plugin(type: "aufx")]
        let original = part
        XCTAssertThrowsError(try part.applySound(pad))
        var invalid = pad
        invalid.family = "\n"
        XCTAssertThrowsError(try part.assignInstrument(invalid))
        XCTAssertEqual(part, original)
        try part.assignInstrument(pad)
        XCTAssertEqual(part.currentSound, pad)
        XCTAssertEqual(part.program, 0)
        let file = try libraryURL().appendingPathExtension("canto")
        let saved = try ScoreStore.save(Score(tracks: [part]), to: file, expectedRevision: nil)
        XCTAssertEqual(saved.schemaVersion, 2)
        let reopened = try ScoreStore.load(file)
        XCTAssertEqual(reopened.tracks, [part])
        try part.assignInstrument(original.currentSound)
        XCTAssertEqual(part, original)
    }

    func testPaletteFollowsLibraryButInstantiatedPartsAreIndependent() throws {
        let url = try libraryURL()
        var library = SoundLibrary(url: url)
        let first = try library.save(flute, makeDefault: true)
        let violin = try library.save(SoundPreset(name: "SWAM Violin", program: 40), makeDefault: true)
        let entries = [
            PalettePart(name: "Flute I", instrumentID: first.id),
            PalettePart(name: "Flute II", instrumentID: first.id, clef: .tenor),
            PalettePart(name: "Solo", instrumentID: violin.id),
            PalettePart(name: "Kit", instrumentID: SoundPreset.drumKit.id),
            PalettePart(name: "Tom", instrumentID: SoundPreset.builtIn(program: 117).id)
        ]
        let palette = try library.savePalette(InstrumentPalette(name: "Chamber Glass", parts: entries))
        XCTAssertEqual(palette.revision, 1)
        for query in ["Chamber", "Solo", "SWAM", "BBCSO Core", "Woodwinds", "Drum Kit", first.id, palette.id] {
            XCTAssertEqual(library.matchingPalettes(query), [palette], query)
        }
        XCTAssertTrue(library.matchingPalettes("Serum").isEmpty)
        var initial = try library.tracks(for: palette)
        XCTAssertEqual(initial.map(\.name), entries.map(\.name))
        XCTAssertEqual(initial.map(\.currentSound), [first, first, violin, .drumKit, .builtIn(program: 117)])
        XCTAssertEqual(Set(initial.map(\.id)).count, entries.count)
        XCTAssertEqual(initial[1].clef, .tenor)
        var edit = first
        edit.program = 40
        edit.preferredClef = .bass
        let latest = try library.save(edit)
        XCTAssertEqual(latest.id, first.id)
        XCTAssertEqual(latest.revision, 2)
        XCTAssertEqual(library.defaultSound(for: 73), .builtIn(program: 73))
        XCTAssertEqual(library.defaultSound(for: 40), violin)
        let reopened = try SoundLibrary.load(from: url)
        XCTAssertEqual(reopened.palettes, [palette])
        let next = try reopened.tracks(for: reopened.palettes[0])
        XCTAssertTrue(Set(next.map(\.id)).isDisjoint(with: initial.map(\.id)))
        XCTAssertEqual(Array(next.prefix(2)).map(\.currentSound), [latest, latest])
        XCTAssertEqual(Array(next.prefix(2)).map(\.clef), [.bass, .tenor])
        XCTAssertThrowsError(try library.remove(latest)) { error in
            XCTAssertTrue(error.localizedDescription.contains(palette.name))
        }
        try library.removePalette(palette)
        try library.remove(latest)
        XCTAssertTrue(try SoundLibrary.load(from: url).palettes.isEmpty)
        initial[1].instrument?.bypass = true
        XCTAssertEqual(initial[0].currentSound, first)
        XCTAssertTrue(initial[1].instrument?.bypass == true)
        XCTAssertEqual(initial[1].name, "Flute II")
    }

    func testCapturingEnsembleKeepsOlderAndLocalPatchesWithoutCopyingMusic() throws {
        let url = try libraryURL()
        var library = SoundLibrary(url: url)
        let first = try library.save(flute)
        var changed = first
        changed.patch = "Legato"
        let latest = try library.save(changed)
        var edited = latest
        edited.setMapping(.init(written: .staccato, technique: "Short", gate: 0.3))
        var local = Track(name: "Drone", clef: .bass, instrument: Plugin(name: "Opus", state: Data([6])))
        local.notes = [Note()]
        local.solo = true
        let source = try [first.makeTrack(name: "First"), edited.makeTrack(name: "Second"), local, latest.makeTrack()]
        let captured = library.palette(name: "Concert Draft", tracks: source)
        XCTAssertEqual(captured.parts.map(\.snapshot), [first, edited, local.currentSound, nil])
        var draft = captured
        draft.parts.removeLast()
        let palette = try library.savePalette(draft)
        try library.remove(latest)
        let new = try SoundLibrary.load(from: url).tracks(for: palette)
        XCTAssertEqual(new.map(\.currentSound), [first, edited, local.currentSound])
        XCTAssertEqual(new.map(\.name), ["First", "Second", "Drone"])
        XCTAssertEqual(new[2].clef, .bass)
        XCTAssertTrue(new.allSatisfy { $0.notes.isEmpty && !$0.solo })
    }

    func testRejectsInvalidPalettesAndStaleWritesWithoutChangingCatalog() throws {
        let url = try libraryURL()
        var library = SoundLibrary(url: url)
        let sound = try library.save(flute)
        let part = PalettePart(id: "one", name: "Principal", instrumentID: sound.id)
        let preset = InstrumentPalette(id: "ensemble", name: "Chamber", parts: [part])
        var stale = library
        let first = try library.savePalette(preset)
        XCTAssertThrowsError(try stale.savePalette(preset))
        XCTAssertTrue(stale.palettes.isEmpty)
        var reordered = first
        reordered.parts.insert(.init(name: "Second", instrumentID: sound.id), at: 0)
        let updated = try library.savePalette(reordered)
        XCTAssertEqual(updated.revision, 2)
        let bytes = try Data(contentsOf: url)
        XCTAssertThrowsError(try library.savePalette(first))
        XCTAssertThrowsError(try library.removePalette(first))
        let edits: [(inout InstrumentPalette) -> Void] = [
            { $0.id = " " }, { $0.id = "ENSEMBLE" }, { $0.name = " " }, { $0.name = " chamber " },
            { $0.parts = [] }, { $0.parts.append(part) }, { $0.parts[0].id = "" }, { $0.parts[0].name = "\n" },
            { $0.parts[0].instrumentID = "missing" }, { $0.parts[0].snapshot = .drumKit },
            { $0.parts[0].snapshot = sound; $0.parts[0].snapshot?.partName = " " }
        ]
        for mutate in edits {
            var invalid = InstrumentPalette(name: "Another", parts: [part])
            mutate(&invalid)
            XCTAssertThrowsError(try library.savePalette(invalid))
        }
        XCTAssertEqual(library.palettes, [updated])
        XCTAssertEqual(try Data(contentsOf: url), bytes)
        try library.removePalette(updated)
        XCTAssertThrowsError(try library.savePalette(updated))
    }

    func testLegacyDuplicatesLoadByIDAndNewDataUpgradesTheCatalog() throws {
        let url = try libraryURL()
        let legacy = """
        {"schemaVersion":1,"revision":4,"defaults":{"73":"fl"},"sounds":[
        {"id":"fl","name":"Solo","program":73,"revision":1,"patch":"","mappings":[]},
        {"id":"vn","name":"Solo","program":40,"revision":1,"patch":"","mappings":[]}]}
        """
        try Data(legacy.utf8).write(to: url)
        var library = try SoundLibrary.load(from: url)
        XCTAssertTrue(library.palettes.isEmpty)
        XCTAssertEqual(library.defaultSound(for: 73).id, "fl")
        let row = PalettePart(name: "Strings", instrumentID: "vn")
        XCTAssertEqual(try library.resolve(row).program, 40)
        XCTAssertThrowsError(try library.save(SoundPreset(name: " solo ", program: 42)))
        let revised = try library.save(library.sounds[0])
        XCTAssertEqual(try schema(url), 1)
        try library.savePalette(.init(name: "Strings", parts: [row]))
        XCTAssertEqual(try schema(url), 2)
        XCTAssertEqual(try SoundLibrary.load(from: url).defaultSound(for: 73), revised)
        let other = try libraryURL()
        var custom = SoundLibrary(url: other)
        let configured = try custom.save(flute)
        XCTAssertEqual(try schema(other), 2)
        XCTAssertEqual(try SoundLibrary.load(from: other).sounds, [configured])
    }
}
