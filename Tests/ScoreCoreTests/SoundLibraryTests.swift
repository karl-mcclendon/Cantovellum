import Foundation
import ScoreCore
import XCTest

final class SoundLibraryTests: XCTestCase {
    private func directory() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder
    }

    private var flute: SoundPreset {
        var sound = SoundPreset(name: "BBCSO Flute", program: 73, instrument: Plugin(state: Data([8, 7, 6])),
                                patch: "Core · Solo Flute")
        sound.applyTemplate(.bbcsoCoreFlute)
        return sound
    }

    func testDrumKitIsIndependentOfMelodicTomAndSurvivesSaving() throws {
        let folder = try directory()
        let url = folder.appendingPathComponent("library.json")
        let kit = SoundPreset.drumKit
        let tom = SoundPreset.builtIn(program: 117)
        var library = try SoundLibrary.load(from: url)
        XCTAssertEqual(library.defaultSound(for: 117), tom)
        XCTAssertEqual(SoundPreset.builtIns(for: 117), [tom, kit])
        XCTAssertFalse(tom.isDrumKit)
        let keys = kit.auditionRange()
        XCTAssertEqual(keys.playable, Set(35...81))
        XCTAssertEqual(Set(keys.hitNames.keys), keys.playable)
        XCTAssertEqual(keys.hitNames[38], "Acoustic Snare")
        XCTAssertEqual(keys.hitNames[49], "Crash Cymbal 1")
        XCTAssertEqual(keys.hitNames[81], "Open Triangle")
        XCTAssertFalse(keys.canPlay(34))
        XCTAssertFalse(keys.canPlay(82))
        try library.setDefault(kit)
        XCTAssertEqual(try SoundLibrary.load(from: url).defaultSound(for: 117), kit)
        var variant = kit
        variant.name = "Festival kit"
        let saved = try library.save(variant)
        var part = Track(program: 117)
        try part.applySound(saved)
        let file = folder.appendingPathComponent("Kit.canto")
        _ = try ScoreStore.save(Score(tracks: [part]), to: file, expectedRevision: nil)
        XCTAssertTrue(try ScoreStore.load(file).tracks[0].currentSound.isDrumKit)
        try library.setDefault(tom)
        XCTAssertEqual(try SoundLibrary.load(from: url).defaultSound(for: 117), tom)
    }

    func testPinnedPlaybackAndIndependentDefault() throws {
        let folder = try directory()
        let file = folder.appendingPathComponent("catalog.json")
        var library = try SoundLibrary.load(from: file)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        let saved = try library.save(flute, makeDefault: true)
        XCTAssertEqual(saved.revision, 1)
        XCTAssertEqual(try SoundLibrary.load(from: file).defaultSound(for: 73), saved)
        XCTAssertEqual(library.defaultSound(for: 40), .builtIn(program: 40))

        var bob = Track(name: "Bob", program: 73, clef: .alto, volume: 0.7, pan: -0.4, reverb: 0.8,
                        notes: [Note(articulation: .staccato)], controls: [Control(number: 1)],
                        effects: [Plugin(type: "aufx", name: "Reverb")])
        let original = bob
        try bob.applySound(saved)
        let applied = bob
        XCTAssertEqual(bob.sound, saved)
        XCTAssertEqual(bob.instrument?.state, saved.instrument?.state)
        XCTAssertThrowsError(try bob.applySound(.builtIn(program: 40)))
        XCTAssertEqual(bob, applied)
        try bob.applySound(.builtIn(program: 73))
        XCTAssertEqual(bob, original)
        try bob.applySound(saved)
        let scoreURL = folder.appendingPathComponent("pin.canto")
        let pinned = try ScoreStore.save(Score(tracks: [bob]), to: scoreURL, expectedRevision: nil)
        XCTAssertEqual(pinned.schemaVersion, 2)
        XCTAssertEqual(pinned.newFromEnsemble().tracks[0].sound, saved)
        let json = try String(contentsOf: scoreURL, encoding: .utf8)
        XCTAssertEqual(json.components(separatedBy: "CAcG").count, 2)

        var draft = saved
        draft.name = "My second version"
        draft.setMapping(.init(written: .staccato, technique: "Shorten Long", match: .fallback, gate: 0.5))
        let next = try library.save(draft)
        XCTAssertEqual(next.revision, 2)
        XCTAssertThrowsError(try library.save(draft))
        XCTAssertEqual(library.defaultSound(for: 73), next)
        let other = try library.save(SoundPreset(name: "Alternate Flute", program: 73))
        try library.setDefault(other)
        XCTAssertEqual(try SoundLibrary.load(from: file).defaultSound(for: 73), other)
        try library.remove(next)
        try library.remove(other)
        XCTAssertEqual(library.defaultSound(for: 73), .builtIn(program: 73))
        XCTAssertEqual(try ScoreStore.load(scoreURL), pinned)
        XCTAssertEqual(pinned.tracks[0].sound?.mapping(for: .staccato).match, .near)
    }

    func testFailuresLeaveOriginalLibraryAndScoreAlone() throws {
        let folder = try directory()
        let file = folder.appendingPathComponent("catalog.json")
        var first = try SoundLibrary.load(from: file)
        var second = try SoundLibrary.load(from: file)
        let saved = try first.save(flute)
        XCTAssertThrowsError(try second.save(flute))
        XCTAssertTrue(second.sounds.isEmpty)
        var duplicate = flute
        duplicate.name = "  bbcso flute "
        XCTAssertThrowsError(try first.save(duplicate))
        for key in [" builtin ", "Default", "BUILTIN-73", "Built-in Flute", saved.id.lowercased()] {
            duplicate.name = key
            XCTAssertThrowsError(try first.save(duplicate))
            var revision = saved
            revision.name = key
            XCTAssertThrowsError(try first.save(revision))
        }
        let shadow = SoundPreset(id: saved.name.lowercased(), name: "Test", program: 73)
        XCTAssertThrowsError(try first.save(shadow))
        XCTAssertEqual(first.sounds, [saved])
        let alias = folder.appendingPathComponent("alias.json")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: file)
        XCTAssertThrowsError(try SoundLibrary.load(from: alias))
        var linked = SoundLibrary(url: alias)
        XCTAssertThrowsError(try linked.save(flute))
        XCTAssertEqual(try SoundLibrary.load(from: file).sounds, [saved])
        let invalid = Data("{".utf8)
        try invalid.write(to: file)
        XCTAssertThrowsError(try SoundLibrary.load(from: file))
        XCTAssertThrowsError(try first.remove(saved))
        XCTAssertEqual(first.sounds, [saved])
        XCTAssertEqual(try Data(contentsOf: file), invalid)
    }

    func testSwitchesRequireInstrumentAndCompatibleNormal() throws {
        var sound = flute
        var short = sound.mapping(for: .staccato)
        XCTAssertEqual(short.trigger.kind, .unverified)
        XCTAssertEqual(short.gate, 1)
        short.trigger = .init(kind: .keyswitch, number: 4)
        sound.setMapping(short)
        XCTAssertThrowsError(try sound.validate())
        var normal = sound.mapping(for: .normal)
        normal.trigger = .init(kind: .controller, number: 12, value: 10)
        sound.setMapping(normal)
        XCTAssertThrowsError(try sound.validate())
        normal.trigger = .init(kind: .keyswitch, number: 3)
        sound.setMapping(normal)
        var part = Track(program: 73)
        try part.applySound(sound)
        part.instrument?.bypass = true
        XCTAssertEqual(part.sound?.instrument?.bypass, true)
        XCTAssertEqual(part.currentSound.mapping(for: .normal).trigger.kind, .keyswitch)
        part.instrument?.state = Data([1, 2, 3])
        XCTAssertEqual(part.currentSound.mapping(for: .staccato).trigger.kind, .unverified)
        part.instrument = nil
        XCTAssertNil(part.sound)

        var builtIn = SoundPreset.builtIn(program: 73)
        builtIn.setMapping(normal)
        XCTAssertThrowsError(try builtIn.validate())
        let invalid: [(inout SoundPreset) -> Void] = [
            { $0.name = "\n" }, { $0.id = "" }, { $0.program = -1 }, { $0.revision = .max },
            { $0.mappings.append(normal) }, { $0.mappings[0].trigger.number = 128 },
            { $0.mappings[0].gate = .nan }, { $0.mappings[0].velocity = .max },
            { $0.mappings[0].trigger.value = 0 }, { $0.mappings[0].trigger.leadTicks = -1 }
        ]
        for mutate in invalid {
            var edit = sound
            mutate(&edit)
            XCTAssertThrowsError(try edit.validate())
        }
    }

    func testConcurrentLibraryEditsHaveOneWinner() async throws {
        let url = try directory().appendingPathComponent("catalog.json")
        let base = try SoundLibrary.load(from: url)
        let winners = await withTaskGroup(of: Bool.self) { group in
            for i in 0..<8 {
                group.addTask {
                    var copy = base
                    return (try? copy.save(SoundPreset(name: "Sound \(i)", program: 73))) != nil
                }
            }
            var count = 0
            for await success in group where success { count += 1 }
            return count
        }
        XCTAssertEqual(winners, 1)
        XCTAssertEqual(try SoundLibrary.load(from: url).sounds.count, 1)
    }

    func testLegacyUpgradeAndPerformanceResolution() throws {
        let file = try directory().appendingPathComponent("legacy.canto")
        let source = Score(key: 2, tracks: [Track(notes: [Note()])], motifs: [Motif(notes: [Note()])])
        let legacy = try ScoreStore.save(source, to: file, expectedRevision: nil)
        XCTAssertEqual(legacy.schemaVersion, 1)
        XCTAssertEqual(try ScoreStore.load(file), legacy)
        var score = legacy
        var first = Note(pitch: 61, spelling: "Db4", slurStart: true)
        first.marks = [.staccato, .accent, .accent]
        XCTAssertEqual(first.marks, [.staccato, .accent])
        let notes = [first, Note(pitch: 65, start: 480, slurEnd: true, tieToNext: true),
                     Note(pitch: 65, start: 960), Note(pitch: 70, start: 1440, direction: .pizzicato),
                     Note(pitch: 65, start: 1920), Note(pitch: 64, start: 2400, direction: .arco)]
        score.tracks[0].notes = notes.reversed()
        let saved = try ScoreStore.save(score, to: file, expectedRevision: 1)
        XCTAssertEqual(saved.schemaVersion, 2)
        XCTAssertEqual(saved, try ScoreStore.load(file))
        let performed = saved.tracks[0].performanceNotes
        XCTAssertEqual(performed.map(\.start), [0, 480, 1440, 1920, 2400])
        XCTAssertEqual(performed.map(\.duration), [480, 960, 480, 480, 480])
        XCTAssertEqual(performed.map(\.marks), [[.staccato, .accent, .legato], [.legato], [.pizzicato], [.pizzicato], []])
        XCTAssertEqual(saved.keySignature.name(first, unicode: false), "Db4")
        XCTAssertEqual(saved.keySignature.step(first), 29)
        first.pitch = 63
        XCTAssertNil(first.spelling)
        first.spelling = "G3"
        XCTAssertThrowsError(try Score(tracks: [Track(notes: [first])]).validate())
        score.tracks[0].notes.removeAll { $0.start == 960 }
        XCTAssertThrowsError(try score.validate())
        score.tracks[0].clearBrokenTies()
        try score.validate()
    }
}
