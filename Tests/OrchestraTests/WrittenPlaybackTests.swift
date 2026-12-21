import Foundation
@testable import Orchestra
import ScoreCore
import XCTest

final class WrittenPlaybackTests: XCTestCase {
    private func strings(_ notes: [Note]) throws -> Track {
        try patch(["Long", "Short Spiccato", "Long CS", "Short Spiccato CS", "Trill (Minor 2nd)",
                   "Trill (Major 2nd)", "Tremolo Sul Pont", "Tremolo CS", "Short Pizzicato Bartok"],
                  program: 40, notes: notes)
    }

    private func patch(_ names: [String], program: Int, notes: [Note] = [],
                       ranges: [ClosedRange<Int>] = []) throws -> Track {
        var xml = "<SPITFIREAUDIO_AUNTIE><ARTICS>"
        for (index, name) in names.enumerated() {
            xml += """
            <ARTIC>
              <SETTING id="a_name" value="Patch - \(name)"/>
              <SETTING id="a_active" value="\(index == 0 ? 2 : 0)"/>
              <SETTING id="t_type" value="1"/>
              <SETTING id="t_keyswitch" value="\(index)"/>
              <SETTING id="t_enabled" value="1"/>
              <SETTING id="t_latch" value="0"/>
              <SETTING id="t_midiChannel" value="1"/>
              <SETTING id="t_velFrom" value="1"/>
              <SETTING id="t_velTo" value="127"/>
            """
            if ranges.indices.contains(index) {
                xml += #"<SETTING id="rr_neighbourMin" value="\#(ranges[index].lowerBound)"/>"#
                xml += #"<SETTING id="rr_neighbourMax" value="\#(ranges[index].upperBound)"/>"#
            }
            xml += "</ARTIC>"
        }
        xml += "</ARTICS>"
        if program == 117 {
            xml += #"<META family="Percussion" name="Core - Untuned Percussion"/>"#
        }
        xml += "</SPITFIREAUDIO_AUNTIE>"
        var blob = Data("VC2!".utf8)
        withUnsafeBytes(of: UInt32(xml.utf8.count).littleEndian) { blob.append(contentsOf: $0) }
        blob.append(contentsOf: xml.utf8)
        blob.append(0)
        let state = try PropertyListSerialization.data(fromPropertyList: ["jucePluginState": blob], format: .binary, options: 0)
        return Track(program: program, notes: notes, instrument: Plugin(subtype: "Sant", manufacturer: "SpFi", state: state))
    }

    func testNamedPercussionUsesHitsBankAndRetainsSimultaneousAttacksOnFallback() throws {
        var track = try patch(["Hits", "Anvil"], program: 117, ranges: [48...74, 48...53])
        var kit = track.currentSound
        kit.assignTechnique(kit.techniques[1], to: .normal)
        try track.applySound(kit)
        let catalog = kit.percussionHits
        XCTAssertEqual(catalog.count, 16)
        let phrase = [(48, 0), (55, 0), (52, 480), (48, 960), (52, 1440), (64, 1440)]
        track.percussion = catalog.filter { [48, 55, 52, 64].contains($0.pitch) }
        track.notes = phrase.map { Note(pitch: $0.0, start: $0.1, duration: 480) }
        track.notes[0].articulation = .accent
        let original = track.notes
        try Score(tracks: [track]).validate()
        XCTAssertEqual(track.playbackPlan.map(\.pitch).sorted(), [48, 48, 52, 52, 55, 64])
        XCTAssertTrue(track.playbackPlan.allSatisfy { $0.trigger?.kind == .keyswitch && $0.trigger?.number == 0 })
        XCTAssertEqual(track.playbackPlan(in: 1440..<1920).map(\.pitch).sorted(), [52, 64])
        XCTAssertTrue(track.playbackIssues.isEmpty)
        track.notes[1].setPlaybackTechnique(kit.techniques[1])
        XCTAssertThrowsError(try Score(tracks: [track]).validate())
        track.notes = original
        track.instrument?.bypass = true
        XCTAssertEqual(track.currentSound.percussionHits, catalog)
        XCTAssertTrue(track.playbackSound.isDrumKit)
        XCTAssertEqual(track.playbackPlan.map(\.pitch).sorted(), [35, 35, 38, 38, 49, 81])
        XCTAssertEqual(track.playbackPlan(in: 1440..<1920).map(\.pitch).sorted(), [38, 81])
        XCTAssertTrue(track.playbackPlan.allSatisfy { $0.trigger == nil })
        XCTAssertEqual(track.notes, original)
    }

    func testCustomKitHasPerHitFallbackAndNamedAudition() throws {
        var kit = SoundPreset(name: "Custom", instrument: Plugin(state: Data([1])))
        let bell = PercussionHit(id: "bell", name: "Bell", pitch: 72, fallback: 81)
        kit.percussionMap = [bell]
        var part = try kit.makeTrack()
        part.notes = [Note(pitch: 72)]
        part.percussion = [bell]
        XCTAssertEqual(part.playbackPlan.map(\.pitch), [72])
        part.instrument?.bypass = true
        XCTAssertEqual(part.playbackPlan.map(\.pitch), [81])
        let preview = Audition.passage(part, articulation: .accent, pitch: 60, in: Score(), at: 0)
        XCTAssertEqual(preview.tracks.first?.playbackPlan.map(\.pitch), [81, 81, 81])
        XCTAssertTrue(part.playbackSound.isDrumKit)
        XCTAssertEqual(part.notes.first?.pitch, 72)
    }

    private func perform(_ track: Track, from tick: Int = 0) throws -> Performance {
        try Performance([track], range: tick..<3840, time: MusicalTime(Score(tempo: 120), cycling: false))
    }

    func testDrumPreviewMapsSparseBBCKeysAndTiesWithoutChangingTheOriginal() throws {
        var part = try patch(["Hits", "Anvil", "Bass Drum 1"], program: 117, ranges: [48...74, 48...53, 48...58])
        let kit = part.currentSound
        let hits = kit.auditionRange(for: kit.techniques[0])
        XCTAssertEqual(hits.hitNames[48], "Bass Drum")
        XCTAssertEqual(hits.hitNames[64], "Triangle")
        XCTAssertNil(hits.hitNames[49])
        let anvil = kit.techniques[1]
        XCTAssertEqual(kit.percussionPitches(for: anvil.trigger), [48, 50, 52, 53])
        part.notes = [Note(pitch: 64),
                      Note(pitch: 48, start: 480, tieToNext: true, playbackTechnique: anvil.id,
                           playbackTechniqueName: anvil.name),
                      Note(pitch: 48, start: 960),
                      Note(pitch: 48, start: 1440, playbackTechnique: kit.techniques[2].id,
                           playbackTechniqueName: kit.techniques[2].name)]
        let original = part
        let converted = try XCTUnwrap(part.drumKitPreview)
        XCTAssertEqual(converted.notes.map(\.pitch), [81, 56, 56, 35])
        XCTAssertNil(converted.instrument)
        XCTAssertTrue(converted.currentSound.isDrumKit)
        XCTAssertEqual(part, original)
        XCTAssertEqual(part.playbackPlan.map(\.pitch), [64, 48, 48])
        part.instrument?.bypass = true
        XCTAssertEqual(part.playbackPlan.map(\.pitch), [81, 56, 35])
        XCTAssertFalse(try perform(part).events.contains(where: \.generated))
        XCTAssertEqual(part.notes, original.notes)
        XCTAssertNil(Track(program: 117).drumKitPreview)
    }

    func testAuditionUsesEachPercussionRangeForDirectAndWrittenArticulations() throws {
        var kit = try patch(["Hits", "Anvil"], program: 117, ranges: [48...74, 48...53])
        var sound = kit.currentSound
        let anvil = sound.techniques[1]
        let direct = Audition.passage(kit, articulation: .normal, pitch: 60, in: Score(), at: 0, playbackTechnique: anvil.id)
        sound.assignTechnique(anvil, to: .accent)
        try kit.applySound(sound)
        let written = Audition.passage(kit, articulation: .accent, pitch: 60, in: Score(), at: 0)
        for passage in [direct, written] {
            let track = try XCTUnwrap(passage.tracks.first)
            let attacks = try perform(track).events.filter { $0.status == 0x90 }
            XCTAssertEqual(attacks.filter(\.generated).map(\.key), [0, 1, 0])
            XCTAssertEqual(attacks.filter { !$0.generated }.map(\.key), [60, 53, 60])
        }
        for pitch in 0...127 {
            let passage = Audition.passage(kit, articulation: .accent, pitch: pitch, in: Score(), at: 0)
            let notes = try XCTUnwrap(passage.tracks.first).notes
            XCTAssertTrue(sound.auditionRange().canPlay(notes[0].pitch))
            XCTAssertTrue([48, 50, 52, 53].contains(notes[1].pitch))
            XCTAssertEqual(notes[0].pitch, notes[2].pitch)
        }
    }

    func testAuditionHandlesDisjointRangesReservedSwitchesAndMIDILimits() throws {
        func pitches(_ track: Track, _ pitch: Int) -> [Int] {
            Audition.passage(track, articulation: .spiccato, pitch: pitch, in: Score(), at: 0)
                .tracks.flatMap(\.notes).map(\.pitch)
        }
        let names = ["Long", "Short Spiccato"]
        XCTAssertEqual(pitches(try patch(names, program: 40, ranges: [127...127, 0...2]), 60), [127, 2, 127])
        XCTAssertTrue(pitches(try patch(names, program: 40, ranges: [60...80, 0...1]), 60).isEmpty)
        XCTAssertTrue(pitches(try patch(names, program: 40, ranges: [0...1, 60...80]), 60).isEmpty)
        XCTAssertEqual(pitches(Track(), 127), [127, 125, 127])
        XCTAssertEqual(pitches(Track(), 0), [0, 2, 0])
    }

    func testAutomaticSwitchesUsePatchKeysAndResetAtTheNextOrdinaryAttack() throws {
        let track = try strings([
            Note(), Note(start: 480, articulation: .trillMinorSecond),
            Note(start: 960, articulation: .trillMajorSecond),
            Note(start: 1440, articulation: .sulPonticelloTremolo),
            Note(start: 1920, articulation: .mutedTremolo),
            Note(start: 2400, articulation: .bartokPizzicato), Note(start: 2880)
        ])
        XCTAssertTrue(track.currentSound.mappings.isEmpty)
        let attacks = try perform(track).events.filter { $0.status == 0x90 }
        XCTAssertEqual(attacks.filter(\.generated).map(\.key), [0, 4, 5, 6, 7, 8, 0])
        XCTAssertEqual(attacks.filter { !$0.generated }.count, track.notes.count)
        XCTAssertEqual(AUHost.preparationNotes(for: track).compactMap { $0.trigger?.number }, [0, 4, 5, 6, 7, 8])
        XCTAssertEqual(try perform(track, from: 540).events.first?.key, 4)
        XCTAssertTrue(track.playbackPlan[1...5].allSatisfy { !$0.repeatTremolo && $0.duration == 480 })
        let ordinary = try strings([Note(), Note(start: 480, articulation: .staccato)])
        XCTAssertFalse(try perform(ordinary).events.contains(where: \.generated))
    }

    func testPairedMarksSelectOneSwitchAndPreserveWrittenMarksAndAccent() throws {
        var note = Note(velocity: 90)
        note.marks = [.conSordino, .accent, .spiccato]
        for marks in [note.marks, Array(note.marks.reversed())] {
            note.marks = marks
            let track = try strings([note])
            let plan = try XCTUnwrap(track.playbackPlan.first)
            XCTAssertEqual(plan.marks, marks)
            XCTAssertEqual(plan.mappings.filter { $0.trigger.sendsMIDI }.map(\.written), [.mutedSpiccato])
            XCTAssertEqual(plan.velocity, 108)
            XCTAssertEqual(plan.duration, 480)
            XCTAssertEqual(try perform(track).events.first?.key, 3)
            let audition = Audition.note(note, on: track, in: Score(tracks: [track]))
            XCTAssertEqual(audition.tracks[0].playbackPlan, [plan])
        }
    }

    func testAutomaticallySelectedKeysAndResetAreReservedOnlyWhenUsed() throws {
        for pitch in [0, 1] {
            let track = try strings([Note(pitch: pitch), Note(start: 480, articulation: .spiccato)])
            XCTAssertEqual(track.playbackIssues.map(\.pitch), [pitch])
            XCTAssertThrowsError(try perform(track))
        }
        var chord = try strings([Note(articulation: .spiccato), Note(pitch: 64, articulation: .conSordino)])
        XCTAssertEqual(chord.playbackIssues.map(\.kind), ["incompatible_techniques"])
        let item = try XCTUnwrap(chord.currentSound.technique(for: .spiccato))
        chord.notes[1].setPlaybackTechnique(item)
        XCTAssertEqual(try perform(chord).events.filter { $0.generated && $0.status == 0x90 }.map(\.key), [1])
        XCTAssertTrue(chord.playbackPlan[1].mappings.isEmpty)
        chord.instrument?.bypass = true
        XCTAssertFalse(try perform(chord).events.contains(where: \.generated))
    }

    func testGenericFallbackAccountsForEveryMarkWithoutSynthesizingTrillPitches() throws {
        for mark in Articulation.allCases where !mark.isLegacy {
            let note = Note(pitch: 127, articulation: mark)
            let track = Track(program: 40, notes: [note])
            let plan = try XCTUnwrap(track.playbackPlan.first)
            XCTAssertEqual(plan.mappings.first?.match, .fallback, mark.rawValue)
            let events = try perform(track).events
            let attacks = events.filter { $0.status == 0x90 }
            XCTAssertTrue(events.allSatisfy { !$0.generated && $0.key == 127 }, mark.rawValue)
            XCTAssertEqual(attacks.count, mark.usesRepeatedAttacks ? 8 : 1, mark.rawValue)
            XCTAssertEqual(events.count, attacks.count * 2, mark.rawValue)
            XCTAssertEqual(attacks.first?.pizzicato, mark == .bartokPizzicato, mark.rawValue)
        }
    }

    func testKeyboardResetsAutomaticSwitchAndUsesWrittenFallbackTiming() throws {
        let key = KeyboardInput.Key(pitch: 64, velocity: 90)
        func voices(_ part: Track, mark: Articulation) throws -> KeyboardVoices {
            let setup = KeyboardSetup(sound: part.currentSound, part: part, articulation: mark,
                                      playbackTechnique: nil, tempo: 120, tick: 0)
            let (score, _) = try setup.prepare(key)
            return KeyboardVoices(setup, time: MusicalTime(score, cycling: false), first: try perform(score.tracks[0]))
        }
        var selected = try voices(strings([]), mark: .mutedTremolo)
        XCTAssertEqual(selected.next(key)?.map(\.key), [64, 7])
        XCTAssertEqual(selected.finish().map(\.key), [64, 0, 0])
        var plucked = try voices(Track(program: 40), mark: .bartokPizzicato)
        var rolls = try voices(Track(), mark: .roll)
        var plucks: [Performance.Event] = []
        var strikes: [Performance.Event] = []
        for _ in 0..<40 {
            plucks += try XCTUnwrap(plucked.next(key))
            strikes += try XCTUnwrap(rolls.next(key))
        }
        XCTAssertEqual(plucks.map(\.frame), [0, 7_700])
        XCTAssertTrue(plucks.allSatisfy(\.pizzicato))
        XCTAssertEqual(strikes.filter { $0.status == 0x90 }.map(\.frame), [0, 3000, 6000, 9000])
    }
}
