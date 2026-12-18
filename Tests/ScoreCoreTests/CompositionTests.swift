import Foundation
import ScoreCore
import XCTest

final class CompositionTests: XCTestCase {
    private func file() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".canto")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testOldProjectsOpenWithoutInventingContentOrUpgrading() throws {
        for version in [1, 2] {
            let motif = Motif(id: "line", notes: [Note(start: 240)])
            let original = Score(schemaVersion: version, tracks: [Track(id: "p")], motifs: [motif])
            let encoded = try JSONEncoder().encode(original)
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
            for key in ["brief", "spots", "passages"] { json[key] = nil }
            var sketches = try XCTUnwrap(json["motifs"] as? [[String: Any]])
            for key in ["text", "length", "bassNoteIDs"] { sketches[0][key] = nil }
            json["motifs"] = sketches
            let url = file()
            try JSONSerialization.data(withJSONObject: json).write(to: url)
            let read = try ScoreStore.load(url)
            XCTAssertEqual(read, original)
            XCTAssertEqual(read.motifs[0].durationTicks, 720)
            var edited = try ScoreStore.save(read, to: url, expectedRevision: 0)
            XCTAssertEqual(edited.schemaVersion, version)
            let notes = try edited.placeMotif("line", on: "p", at: 480)
            XCTAssertEqual(notes.map(\.start), [720])
            let saved = try ScoreStore.save(edited, to: url, expectedRevision: edited.revision)
            XCTAssertEqual(saved.schemaVersion, 3)
            let restored = try ScoreStore.load(url)
            XCTAssertEqual(restored, saved)
            XCTAssertEqual(restored.passages.first?.noteIDs, notes.map(\.id))
            XCTAssertEqual(restored.passages.first?.motifID, "line")
            XCTAssertNil(restored.passages.first?.spotID)
        }
    }

    func testNewFieldsIndividuallyProtectProjectsFromOlderEditors() throws {
        let note = Note(id: "n")
        let base = Score(tracks: [Track(id: "t", notes: [note])], motifs: [Motif(id: "m", notes: [note])])
        let edits: [(inout Score) -> Void] = [
            { $0.brief = "Wait for the door." },
            { $0.spots = [Spot(name: "Door", tick: 480)] },
            { $0.motifs[0].text = "Keep the fifth open." },
            { $0.motifs[0].notes = [] },
            { $0.motifs[0].length = 960 },
            { $0.motifs[0].bassNoteIDs = ["n"] },
            { $0.passages = [Passage(motifID: "m", trackID: "t", noteIDs: ["n"])] }
        ]
        for edit in edits {
            var score = base
            edit(&score)
            let url = file()
            let saved = try ScoreStore.save(score, to: url, expectedRevision: nil)
            XCTAssertEqual(saved.schemaVersion, 3)
            XCTAssertEqual(try ScoreStore.load(url), saved)
        }
        var cleared = base
        cleared.schemaVersion = 3
        cleared.tracks[0].notes[0].spelling = "C4"
        XCTAssertEqual(try ScoreStore.save(cleared, to: file(), expectedRevision: nil).schemaVersion, 3)
    }

    func testTextOnlySketchAndPrivateDirectionsRoundTrip() throws {
        var score = Score(brief: "A quiet return.\n\nLeave room for dialogue.")
        try score.defineMotif(Motif(id: "idea", name: "Home", text: "End on B♭."))
        score.spots = [Spot(name: "Entrance", text: "Start the swell here.", tick: 120, motifID: "idea")]
        let url = file()
        let saved = try ScoreStore.save(score, to: url, expectedRevision: nil)
        let restored = try ScoreStore.load(url)
        XCTAssertEqual(restored, saved)
        XCTAssertTrue(restored.markers.isEmpty)
        XCTAssertTrue(restored.tracks.isEmpty)
        XCTAssertEqual(restored.motifs[0].durationTicks, 0)
        XCTAssertThrowsError(try MotifTransform().transformed(restored.motifs[0]))
    }

    func testTempoChangesMoveOnlyFixedSpotsAndRetainTheirOriginalTimes() throws {
        var score = Score(tempo: 100, bars: 6, spots: [
            Spot(name: "In music", tick: 9600, endTick: 10080),
            Spot(name: "In picture", tick: 0, seconds: 12, endSeconds: 12.6001)
        ])
        score.reconcileComposition()
        XCTAssertEqual(score.spots.map(\.tick), [9600, 9600])
        XCTAssertEqual(score.spots.map(\.endTick), [10080, 10080])
        score.tempo = 120
        XCTAssertEqual(score.spots[0].start(in: score), 9600)
        XCTAssertEqual(score.spots[0].end(in: score), 10080)
        XCTAssertEqual(score.spots[1].start(in: score), score.lengthTicks)
        XCTAssertEqual(score.spots[1].end(in: score), 12096)
        XCTAssertEqual(score.seconds(at: score.spots[0].tick), 10)
        let url = file()
        let saved = try ScoreStore.save(score, to: url, expectedRevision: nil)
        XCTAssertEqual(saved.spots[1].tick, 11520)
        XCTAssertEqual(saved.spots[1].endTick, 12096)
        XCTAssertEqual(saved.spots[1].endSeconds, 12.6001)
        XCTAssertEqual(try ScoreStore.load(url), saved)
    }

    func testPianoPlacementPreservesRestsAndLinksEachIndependentRepeat() throws {
        let motif = Motif(id: "m", notes: [Note(id: "n", pitch: 48, start: 120, duration: 240)],
                          length: 960, bassNoteIDs: ["n"])
        var score = Score(tracks: [Track(id: "cello")], motifs: [motif], spots: [Spot(id: "s", name: "Door", tick: 0)])
        let before = score
        XCTAssertThrowsError(try score.placeMotif("m", on: "cello", at: 0, spotID: "gone"))
        XCTAssertThrowsError(try score.placeMotif("m", on: "cello", at: score.lengthTicks - 960, count: 2))
        XCTAssertEqual(score, before)
        let notes = try score.placeMotif("m", on: "cello", at: 0, transform: .init(retrograde: true),
                                         count: 2, spotID: "s")
        XCTAssertEqual(notes.map(\.start), [600, 1560])
        XCTAssertEqual(score.passages.map(\.noteIDs), notes.map { [$0.id] })
        XCTAssertTrue(score.passages.allSatisfy { $0.motifID == "m" && $0.spotID == "s" })
        XCTAssertNil(score.spots[0].motifID)
        score.motifs[0].notes[0].pitch = 52
        XCTAssertEqual(score.tracks[0].notes, notes)
        try score.validate()
    }

    func testReconciliationPreservesIndependentReferencesAndMusic() throws {
        var score = Score.demo()
        let linked = try XCTUnwrap(score.passages.first)
        let removed = score.tracks[0].notes.removeFirst()
        score.tracks[0].notes[0].pitch += 1
        let tracks = score.tracks
        score.reconcileComposition()
        XCTAssertEqual(score.passages.first?.id, linked.id)
        XCTAssertEqual(score.passages.first?.noteIDs, linked.noteIDs.filter { $0 != removed.id })
        try score.removeMotif("flight")
        XCTAssertEqual(score.tracks, tracks)
        XCTAssertNil(score.spots[0].motifID)
        XCTAssertFalse(score.spots[0].text.isEmpty)
        XCTAssertNil(score.passages[0].motifID)
        XCTAssertEqual(score.passages[0].spotID, linked.spotID)
        score.spots.removeAll()
        score.reconcileComposition()
        XCTAssertEqual(score.passages.compactMap(\.motifID), ["turn", "turn", "crest", "crest"])
        XCTAssertTrue(score.passages.allSatisfy { $0.spotID == nil })
        score.tracks.removeAll { $0.id == "flute" }
        score.reconcileComposition()
        XCTAssertEqual(score.passages.map(\.trackID), ["oboe", "cello"])
        try score.validate()
    }

    func testPassagesOnlyFollowNotesOnTheReferencedTrack() throws {
        let note = Note(id: "held")
        var score = Score(tracks: [Track(id: "p", notes: [note]), Track(id: "q")],
                          spots: [Spot(id: "s", name: "Door", tick: 120)],
                          passages: [Passage(spotID: "s", trackID: "p", noteIDs: ["held"])])
        try score.validate()
        score.tracks[0].notes = []
        score.tracks[1].notes = [note]
        XCTAssertThrowsError(try score.validate())
        score.reconcileComposition()
        XCTAssertTrue(score.passages.isEmpty)
        XCTAssertEqual(score.tracks[1].notes, [note])
        XCTAssertEqual(score.spots.map(\.id), ["s"])
        try score.validate()
    }

    func testRevisionListeningIncludesBothEntrancesAndReleases() {
        let track = Track(name: "Cello", notes: [
            Note(id: "a", start: 0), Note(id: "b", start: 960), Note(id: "c", start: 9_600)
        ])
        let original = Score(tempo: 120, tracks: [track])
        var changed = original
        changed.tracks[0].notes[1].start = 2_880
        let shifted = RevisionReview(previous: original, current: changed)
        XCTAssertEqual(shifted.changedTicks, 960..<3_360)
        XCTAssertEqual(shifted.changedRanges, [960..<3_360])
        XCTAssertFalse(shifted.performanceChanged)
        XCTAssertEqual(shifted.summary, "Cello moved from 00:01 to 00:03")
        changed.tracks[0].notes.removeLast()
        changed.tracks[0].notes.append(Note(start: 480))
        let review = RevisionReview(previous: original, current: changed)
        XCTAssertEqual(review.changedTicks, 480..<10_080)
        XCTAssertEqual(review.changedRanges, [480..<3_360, 9_600..<10_080])
        XCTAssertEqual(review.previous, original)
        XCTAssertEqual(review.current, changed)
    }

    func testRevisionDistinguishesWrittenChangesFromTempoConversion() {
        var score = Score(motifs: [Motif(id: "m")], spots: [
            Spot(id: "a", name: "Cue", tick: 960), Spot(id: "b", name: "Cut", tick: 0, seconds: 3)
        ])
        score.reconcileComposition()
        var revision = score
        revision.tempo = 96
        revision.brief = "Keep the pulse."
        revision.motifs[0].text = "Sparse."
        revision.spots.removeFirst()
        revision.reconcileComposition()
        let review = RevisionReview(previous: score, current: revision)
        XCTAssertNil(review.changedTicks)
        XCTAssertTrue(review.changedRanges.isEmpty)
        XCTAssertTrue(review.performanceChanged)
        XCTAssertTrue(review.briefChanged)
        XCTAssertEqual(review.changedSketchIDs, ["m"])
        XCTAssertEqual(review.changedSpotIDs, ["a"])
    }

    func testRevisionIncludesAControllerSwellWithoutNewNotes() {
        let track = Track(controls: [Control(tick: 0, value: 80), Control(tick: 4_800, value: 60)])
        let original = Score(tracks: [track])
        var changed = original
        changed.tracks[0].controls += [Control(tick: 960, value: 80), Control(tick: 1_920, value: 110)]
        let review = RevisionReview(previous: original, current: changed)
        XCTAssertEqual(review.changedTicks, 960..<1_921)
        XCTAssertEqual(review.changedRanges, [960..<1_921])
        XCTAssertFalse(review.performanceChanged)
    }

    func testRevisionGroupsOverlappingAndNearbyChangesAcrossPartsInCurrentMeter() {
        let score = Score(tracks: [Track(), Track()])
        var revision = score
        revision.numerator = 6
        revision.denominator = 8
        revision.loopEnd = revision.lengthTicks
        XCTAssertEqual(revision.ticksPerBar, 1_440)
        revision.tracks[0].notes = [
            Note(start: 11_520, duration: 720), Note(start: 120, duration: 1_080)
        ]
        revision.tracks[1].notes = [Note(start: 480, duration: 240)]
        revision.tracks[1].controls = [Control(tick: 4_079), Control(tick: 6_959)]
        let review = RevisionReview(previous: score, current: revision)
        XCTAssertEqual(review.changedRanges, [120..<4_080, 6_959..<6_960, 11_520..<12_240])
        XCTAssertEqual(review.changedTicks, 120..<12_240)
    }

    func testRevisionPerformanceComparisonIncludesMixAndSoundWithoutChangingNotes() {
        let score = Score(tracks: [Track(notes: [Note()])])
        let edits: [(inout Score) -> Void] = [
            { $0.tempo = 120 },
            { $0.tracks[0].program = 41 },
            { $0.tracks[0].instrument = Plugin() },
            { $0.tracks[0].effects = [Plugin(type: "aufx", subtype: "dly ")] },
            { $0.tracks[0].volume = 0.1 },
            { $0.tracks[0].mute = true },
            { $0.tracks[0].pan = -0.25 },
            { $0.tracks[0].reverb = 0.55 },
            { $0.auxes[0].decay = 0.75 }
        ]
        for (index, edit) in edits.enumerated() {
            var revision = score
            edit(&revision)
            let review = RevisionReview(previous: score, current: revision)
            XCTAssertTrue(review.performanceChanged, "Edit \(index)")
            XCTAssertTrue(review.changedRanges.isEmpty)
            XCTAssertNil(review.changedTicks)
        }
        var metadata = score
        metadata.brief = "Enter quietly."
        metadata.tracks[0].name = "Keys"
        metadata.tracks[0].clef = .bass
        metadata.auxes[0].name = "Long tail"
        let review = RevisionReview(previous: score, current: metadata)
        XCTAssertFalse(review.performanceChanged)
        XCTAssertTrue(review.changedRanges.isEmpty)
    }

    func testInvalidTimingAndReferencesAreRejected() throws {
        let notes = [Note(id: "a", tieToNext: true), Note(id: "b", start: 480)]
        let base = Score(tracks: [Track(id: "t", notes: notes)], motifs: [Motif(id: "m", notes: notes)],
                         spots: [Spot(id: "s", name: "Cue", tick: 10)],
                         passages: [Passage(motifID: "m", trackID: "t", noteIDs: ["a"])])
        try base.validate()
        let edits: [(inout Score) -> Void] = [
            { $0.motifs[0].length = 959 },
            { $0.motifs[0].bassNoteIDs = ["a"] },
            { $0.motifs[0].bassNoteIDs = ["missing"] },
            { $0.spots[0].tick = -1 },
            { $0.spots[0].tick = .max },
            { $0.spots[0].endTick = 10 },
            { $0.spots[0].endSeconds = 1 },
            { $0.spots[0].seconds = .nan },
            { $0.spots[0].seconds = .greatestFiniteMagnitude },
            { $0.spots[0].motifID = "gone" },
            { $0.spots.append($0.spots[0]) },
            { $0.passages[0].motifID = nil },
            { $0.passages[0].trackID = "missing" },
            { $0.passages[0].spotID = "missing" },
            { $0.passages[0].noteIDs = [] },
            { $0.passages[0].noteIDs = ["missing"] },
            { $0.passages[0].noteIDs = ["a", "a"] },
            { $0.passages.append($0.passages[0]) }
        ]
        for (index, edit) in edits.enumerated() {
            var candidate = base
            edit(&candidate)
            XCTAssertThrowsError(try candidate.validate(), "Invalid edit \(index)")
        }
    }
}
