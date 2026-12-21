import Foundation
import ScoreCore
import XCTest

final class PercussionTests: XCTestCase {
    private func libraryURL() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder.appendingPathComponent("Sounds.json")
    }

    private var kit: SoundPreset {
        var kit = SoundPreset(id: "recorded", name: "Recorded hits", instrument: Plugin(state: Data([1])))
        kit.percussionMap = [
            PercussionHit(id: "snare", name: "Snare", pitch: 52, fallback: 38, position: 1),
            PercussionHit(id: "triangle", name: "Triangle", pitch: 64, fallback: 81, position: 4, head: .triangle)
        ]
        return kit
    }

    func testSeparateAndSharedLayoutsPreservePinnedAssignmentAndAllKeys() throws {
        let original = PalettePart(name: "Battery", instrumentID: kit.id, snapshot: kit, percussion: kit.percussionHits)
        let separate = try original.splitPercussion()
        XCTAssertEqual(separate.map(\.name), ["Snare", "Triangle"])
        XCTAssertEqual(separate[0].id, original.id)
        XCTAssertNotEqual(separate[0].id, separate[1].id)
        XCTAssertEqual(separate.map(\.snapshot), [kit, kit])
        var joined = try separate[0].combiningPercussion(separate[1])
        joined.name = original.name
        XCTAssertEqual(joined, original)
        var live = separate[0]
        live.snapshot = nil
        XCTAssertThrowsError(try live.combiningPercussion(separate[1]))
        XCTAssertThrowsError(try original.combiningPercussion(separate[1]))
        var all = original
        all.percussion = SoundPreset.drumKit.percussionHits
        XCTAssertEqual(try all.splitPercussion().count, 47)
        XCTAssertThrowsError(try PercussionHit.placing(SoundPreset.drumKit.percussionHits))
        let suggested = Array(SoundPreset.drumKit.percussionHits.prefix(17))
        let placed = try PercussionHit.placing(suggested)
        XCTAssertEqual(placed.map(\.pitch), suggested.map(\.pitch))
        XCTAssertEqual(Set(placed.map(\.position)), Set(-8...8))
        XCTAssertThrowsError(try SoundPreset.drumKit.validatePercussion(suggested))
        try SoundPreset.drumKit.validatePercussion(placed)
    }

    func testPaletteCopiesIndependentLayoutsAndMigratesOnlyLiveRowsByIdentity() throws {
        let url = try libraryURL()
        var library = SoundLibrary(url: url)
        var sound = try library.save(kit)
        let row = PalettePart(name: "Percussion", instrumentID: sound.id, percussion: sound.percussionHits)
        var pinned = try row.splitPercussion()[1]
        pinned.snapshot = sound
        pinned.percussion?[0].position = -8
        let palette = try library.savePalette(InstrumentPalette(name: "Stage", parts: [row, pinned]))
        let tracks = try library.tracks(for: palette)
        XCTAssertEqual(tracks.map(\.percussion), [row.percussion, pinned.percussion])
        XCTAssertEqual(tracks[0].percussionPosition(64), 4)
        XCTAssertEqual(tracks[1].percussionPosition(64), 0)
        let project = url.appendingPathExtension("canto")
        let saved = try ScoreStore.save(Score(tracks: tracks), to: project, expectedRevision: nil)
        XCTAssertEqual(saved.schemaVersion, 5)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual(fields["schemaVersion"] as? Int, 3)
        sound.percussionMap?[1].pitch = 71
        sound = try library.save(sound)
        let reopened = try SoundLibrary.load(from: url)
        let updated = try XCTUnwrap(reopened.palettes.first)
        XCTAssertEqual(updated.revision, palette.revision + 1)
        XCTAssertEqual(updated.parts[0].percussion?.last?.pitch, 71)
        XCTAssertEqual(updated.parts[1], pinned)
        XCTAssertThrowsError(try library.savePalette(palette))
        let previous = try ScoreStore.load(project)
        XCTAssertEqual(previous.tracks, tracks)
        XCTAssertEqual(library.palette(name: "From score", tracks: tracks).parts.map(\.percussion), tracks.map(\.percussion))
        sound.percussionMap?.removeLast()
        let before = try Data(contentsOf: url)
        XCTAssertThrowsError(try library.save(sound))
        XCTAssertEqual(try Data(contentsOf: url), before)
    }

    func testReassignmentAvoidsKeyCollisionAndIsAtomic() throws {
        var part = try kit.makeTrack()
        part.percussion = kit.percussionHits
        part.percussion?[0].head = .diamond
        part.notes = [Note(id: "s", pitch: 52, start: 0, duration: 240, velocity: 87),
                      Note(id: "t", pitch: 64, start: 0, duration: 120, velocity: 59)]
        let before = part
        XCTAssertThrowsError(try part.assignInstrument(.builtIn(program: 0)))
        XCTAssertEqual(part, before)
        try part.assignInstrument(.drumKit)
        XCTAssertEqual(part.notes.map(\.pitch), [38, 81])
        XCTAssertEqual(part.notes.map(\.id), ["s", "t"])
        XCTAssertEqual(part.percussionHit(38)?.head, .diamond)
        XCTAssertNil(part.percussionPosition(52))
        try Score(tracks: [part]).validate()
        part.notes[0].pitch = 52
        XCTAssertThrowsError(try Score(tracks: [part]).validate())
        part.notes[0].pitch = 81
        XCTAssertThrowsError(try Score(tracks: [part]).validate())
    }

    func testRejectsInvalidMapsAndStaleAssignments() throws {
        XCTAssertTrue(SoundPreset.builtIn(program: 117).percussionHits.isEmpty)
        XCTAssertEqual(try PercussionHit.resolve("Acoustic Snare", in: SoundPreset.drumKit.percussionHits).id, "snare")
        XCTAssertEqual(try PercussionHit.resolve("SNARE", in: SoundPreset.drumKit.percussionHits).pitch, 38)
        XCTAssertThrowsError(try PercussionHit.resolve("Triangle", in: []))
        let mutations: [(inout PercussionHit) -> Void] = [
            { $0.id = "snare" }, { $0.name = "Snare" }, { $0.pitch = 52 }, { $0.position = 9 },
            { $0.fallback = 34 }, { $0.pitch = -1 }, { $0.name = "" }, { $0.id = "../id" }
        ]
        for mutate in mutations {
            var invalid = kit
            mutate(&invalid.percussionMap![1])
            XCTAssertThrowsError(try invalid.validate())
        }
        var draft = kit
        draft.percussionMap = []
        XCTAssertThrowsError(try draft.validate())
        draft = kit
        draft.instrument?.state = nil
        XCTAssertThrowsError(try draft.validate())
        var bad = kit.percussionHits
        bad[1].pitch = 63
        XCTAssertThrowsError(try kit.validatePercussion(bad))
        XCTAssertThrowsError(try kit.validatePercussion([]))
        bad = kit.percussionHits
        bad[1].position = 1
        XCTAssertThrowsError(try kit.validatePercussion(bad))
        try kit.validatePercussion(PercussionHit.placing(bad))
    }

    func testSearchMatchesSourcesAndRestrictsPalettesToSelectedHits() throws {
        var library = SoundLibrary(url: try libraryURL())
        let source = try library.save(kit)
        let filter = InstrumentSearch("recorded snare")
        XCTAssertTrue(filter.matches(source))
        XCTAssertEqual(filter.matchingHits(source).map(\.id), ["snare"])
        XCTAssertTrue(InstrumentSearch("recorded").matchingHits(source).isEmpty)
        XCTAssertTrue(InstrumentSearch("GM snare").matches(SoundPreset.drumKit))
        XCTAssertFalse(InstrumentSearch("GM snare").matches(source))
        XCTAssertTrue(InstrumentSearch("closed-hi-hat").matches(SoundPreset.drumKit))
        let split = try PalettePart(name: "Player", instrumentID: source.id, percussion: source.percussionHits).splitPercussion()
        var first = split[0]
        first.name = "Player I"
        first.snapshot = source
        var second = split[1]
        second.name = "Player II"
        let one = try library.savePalette(InstrumentPalette(name: "First", parts: [first]))
        let two = try library.savePalette(InstrumentPalette(name: "Second", parts: [second]))
        XCTAssertEqual(library.matchingPalettes("snare"), [one])
        XCTAssertEqual(library.matchingPalettes("recorded triangle"), [two])
    }

    func testFreeKeyswitchAndConflictSuggestionsAvoidPlayableHits() throws {
        var source = kit
        source.percussionMap?[0].pitch = 0
        try source.upsertTechnique(PatchTechnique(name: "Bank", trigger: .init(kind: .keyswitch, number: 12)))
        XCTAssertEqual(source.firstFreeKeyswitch, 1)
        let before = source
        XCTAssertThrowsError(try source.upsertTechnique(.init(name: "Mute", trigger: .init(kind: .keyswitch, number: 0)))) {
            XCTAssertTrue($0.localizedDescription.contains("Snare"))
        }
        XCTAssertThrowsError(try source.upsertTechnique(.init(name: "Mute", trigger: .init(kind: .keyswitch, number: 12)))) {
            XCTAssertTrue($0.localizedDescription.contains("free key 1 "))
        }
        XCTAssertEqual(source, before)
    }
}
