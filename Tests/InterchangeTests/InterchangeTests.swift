import Foundation
import Interchange
import ScoreCore
import XCTest

final class InterchangeTests: XCTestCase {
    func testMappedPercussionExportsWrittenPositionsAndBuiltInDrumsIndependently() throws {
        var source = SoundPreset(name: "Kit", instrument: Plugin(state: Data([1])))
        let snare = PercussionHit(id: "snare", name: "Snare", pitch: 52, fallback: 38, position: -2, head: .diamond)
        let crash = PercussionHit(id: "crash", name: "Crash", pitch: 55, fallback: 49, position: 5, head: .cross)
        source.percussionMap = [snare, crash]
        var shared = try source.makeTrack(name: "Percussion I")
        shared.percussion = [snare, crash]
        shared.notes = [Note(pitch: 52), Note(pitch: 55)]
        var single = try source.makeTrack(name: "Snare II")
        single.percussion = [snare]
        single.notes = [Note(pitch: 52)]
        let score = Score(key: 3, tracks: [shared, single])
        let file = temporary("musicxml")
        try InterchangeIO.write(score, to: file)
        let xml = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(xml.contains("<staff-lines>1</staff-lines>"))
        XCTAssertTrue(xml.contains("<staff-lines>5</staff-lines>"))
        XCTAssertTrue(xml.contains("<sign>percussion</sign>"))
        XCTAssertTrue(xml.contains("<instrument-name>Snare</instrument-name>"))
        XCTAssertTrue(xml.contains("<midi-unpitched>39</midi-unpitched>"))
        XCTAssertTrue(xml.contains("<display-step>E</display-step><display-octave>4</display-octave>"))
        XCTAssertTrue(xml.contains("<notehead>x</notehead>"))
        XCTAssertFalse(xml.contains("<pitch>"))
        XCTAssertFalse(xml.contains("<key>"))
        let decoded = try InterchangeIO.read(file)
        XCTAssertEqual(decoded.tracks[0].percussion?.map(\.position), [-2, 5])
        XCTAssertEqual(decoded.tracks[0].percussion?.map(\.head), [.diamond, .cross])
        XCTAssertEqual(decoded.tracks[0].notes.map(\.pitch).sorted(), [38, 49])
        XCTAssertEqual(decoded.tracks[1].percussionPosition(38), 0)
        let midi = temporary("mid")
        try InterchangeIO.write(score, to: midi)
        let imported = try InterchangeIO.read(midi)
        XCTAssertEqual(imported.tracks.flatMap(\.notes).map(\.pitch).sorted(), [38, 38, 49])
        XCTAssertTrue(imported.tracks.allSatisfy { $0.currentSound.isDrumKit })
    }

    func testInstrumentWithoutSuggestedNameExportsWrittenPartAndPrivateFallback() throws {
        let file = temporary("musicxml")
        var patch = SoundPreset(name: "Private patch", instrument: Plugin(name: "Serum"))
        patch.program = 73
        var part = try patch.makeTrack(name: "Glass & Wind")
        part.notes = [Note(pitch: 72)]
        try InterchangeIO.write(Score(tracks: [part]), to: file)
        let xml = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(xml.contains("<instrument-name>Glass &amp; Wind</instrument-name>"))
        XCTAssertTrue(xml.contains("<midi-program>74</midi-program>"))
        XCTAssertFalse(xml.contains("Private patch"))
        XCTAssertFalse(xml.contains("Serum"))
    }

    func testCustomInstrumentKeepsItsNameSeparateFromItsMIDIFallback() throws {
        let file = temporary("musicxml")
        let bass = SoundPreset(name: "Kontakt Bass Flute", family: "Woodwinds", partName: "Bass Flute")
        var part = try bass.makeTrack(name: "Wind II")
        part.notes = [Note(pitch: 48)]
        try InterchangeIO.write(Score(tracks: [part]), to: file)
        let xml = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(xml.contains("<part-name>Wind II</part-name>"))
        XCTAssertTrue(xml.contains("<instrument-name>Bass Flute</instrument-name>"))
        XCTAssertTrue(xml.contains("<midi-program>1</midi-program>"))
    }

    private func temporary(_ suffix: String) -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(suffix)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testDrumKitUsesChannelTenAndLeavesMelodicTomPitched() throws {
        var kit = Track(name: "Drums", program: 117, clef: .bass,
                        notes: [Note(pitch: 38), Note(pitch: 81, start: 480)])
        try kit.applySound(.drumKit)
        let tom = Track(name: "Tom", program: 117, notes: [Note(pitch: 38)])
        for suffix in ["mid", "musicxml"] {
            let file = temporary(suffix)
            try InterchangeIO.write(Score(tracks: [kit, tom]), to: file)
            if suffix == "mid" {
                let bytes = try Data(contentsOf: file)
                XCTAssertNotNil(bytes.range(of: Data([0x99, 38, UInt8(kit.notes[0].velocity)])))
                XCTAssertNotNil(bytes.range(of: Data([0xC9, 0])))
            }
            let restored = try InterchangeIO.read(file)
            XCTAssertEqual(restored.tracks.map { $0.currentSound.isDrumKit }, [true, false])
            XCTAssertEqual(restored.tracks[0].notes.map(\.pitch), [38, 81])
            XCTAssertEqual(restored.tracks[0].clef, .bass)
            XCTAssertEqual(restored.tracks[1].program, 117)
        }
    }

    func testMIDIMixesStandardKitAndIndependentBBCDrumsWithoutChangingNotation() throws {
        let xml = """
        <SPITFIREAUDIO_AUNTIE><META family="Percussion" name="Core - Untuned Percussion"/>
        <ARTICS><ARTIC>
        <SETTING id="a_name" value="Hits"/><SETTING id="a_active" value="2"/>
        <SETTING id="t_enabled" value="1"/><SETTING id="t_type" value="1"/>
        <SETTING id="t_keyswitch" value="0"/><SETTING id="t_midiChannel" value="1"/>
        <SETTING id="t_latch" value="0"/><SETTING id="t_velFrom" value="1"/><SETTING id="t_velTo" value="127"/>
        <SETTING id="rr_neighbourMin" value="48"/><SETTING id="rr_neighbourMax" value="74"/>
        </ARTIC></ARTICS></SPITFIREAUDIO_AUNTIE>
        """
        var blob = Data("VC2!".utf8)
        withUnsafeBytes(of: UInt32(xml.utf8.count).littleEndian) { blob.append(contentsOf: $0) }
        blob.append(contentsOf: xml.utf8)
        blob.append(0)
        let state = try PropertyListSerialization.data(fromPropertyList: ["jucePluginState": blob], format: .binary, options: 0)
        let plugin = Plugin(subtype: "Sant", manufacturer: "SpFi", state: state)
        let bass = Track(name: "Gate", program: 117, notes: [Note(pitch: 48)], instrument: plugin)
        var triangle = Track(name: "Iron", program: 117, notes: [Note(pitch: 64)], instrument: plugin)
        triangle.instrument?.bypass = true
        var kit = Track(name: "Kit", program: 117, notes: [Note(pitch: 38)])
        try kit.applySound(.drumKit)
        let score = Score(tracks: [bass, triangle, kit])
        let file = temporary("mid")
        try InterchangeIO.write(score, to: file)
        let data = try Data(contentsOf: file)
        for port: UInt8 in 0...2 {
            XCTAssertNotNil(data.range(of: Data([0xFF, 0x21, 1, port])))
        }
        let imported = try InterchangeIO.read(file)
        XCTAssertEqual(imported.tracks.map(\.name), ["Gate", "Iron", "Kit"])
        XCTAssertEqual(imported.tracks.map { $0.notes.first?.pitch }, [35, 81, 38])
        XCTAssertTrue(imported.tracks.allSatisfy { $0.currentSound.isDrumKit })
        let notation = temporary("musicxml")
        try InterchangeIO.write(score, to: notation)
        XCTAssertEqual(try InterchangeIO.read(notation).tracks.map { $0.notes.first?.pitch }, [48, 64, 38])
        XCTAssertEqual(score.tracks, [bass, triangle, kit])
    }

    private func roundTrip(_ score: Score, suffix: String) throws {
        let file = temporary(suffix)
        try InterchangeIO.write(score, to: file)
        let copy = try InterchangeIO.read(file)
        XCTAssertEqual(copy.title, score.title)
        XCTAssertEqual(copy.tempo, score.tempo, accuracy: 0.001)
        XCTAssertEqual(copy.numerator, score.numerator)
        XCTAssertEqual(copy.denominator, score.denominator)
        XCTAssertEqual(copy.key, score.key)
        XCTAssertEqual(copy.mode, score.mode)
        XCTAssertEqual(copy.bars, score.bars)
        XCTAssertEqual(copy.loopEnd, score.lengthTicks)
        XCTAssertEqual(copy.markers, score.markers)
        XCTAssertEqual(copy.tracks.count, score.tracks.count)
        for (before, after) in zip(score.tracks, copy.tracks) {
            XCTAssertEqual(after.name, before.name)
            XCTAssertEqual(after.program, before.program)
            XCTAssertEqual(after.clef, before.clef)
            XCTAssertEqual(after.volume, before.volume, accuracy: 1e-10)
            XCTAssertEqual(after.pan, before.pan, accuracy: 1e-10)
            XCTAssertEqual(after.reverb, before.reverb, accuracy: 1e-10)
            XCTAssertEqual(after.controls, before.controls)
            let fields = { (track: Track) in
                track.notes.map { note in
                    [note.start, note.pitch, note.duration, note.velocity] +
                        note.marks.map { Articulation.allCases.firstIndex(of: $0) ?? -1 }
                }.sorted { $0.lexicographicallyPrecedes($1) }
            }
            XCTAssertEqual(fields(before), fields(after))
        }
    }

    func testPolyphonyArticulationsAndTerminalMarkers() throws {
        var notes = [
            Note(pitch: 64, start: 50, duration: 2570, velocity: 1),
            Note(pitch: 67, start: 50, duration: 2570, velocity: 127),
            Note(pitch: 64, start: 61, duration: 480, velocity: 77),
            Note(pitch: 64, start: 541, duration: 400, velocity: 12)
        ]
        for (index, style) in Articulation.allCases.enumerated() {
            notes.append(Note(pitch: 68 + index, start: 2700 + index * 100, duration: 80, velocity: 56 + index, articulation: style))
        }
        let track = Track(name: "A & B <viola>", program: 41, clef: .alto, notes: notes,
                          controls: [Control(tick: 0, number: 7, value: 0), Control(tick: 3110, number: 1, value: 85),
                                     Control(tick: 3110, number: 64, value: 117), Control(tick: 3300, number: 64, value: 0)])
        var score = Score(title: "Étude <I> & 変", tempo: 94.5, numerator: 5, denominator: 8, key: -3, bars: 8,
                          tracks: [track, Track(name: "Cello", program: 42, clef: .tenor)])
        score.markers = [Marker(tick: 53, name: "A & B"), Marker(tick: score.lengthTicks, name: "Fine")]
        for suffix in ["mid", "musicxml"] { try roundTrip(score, suffix: suffix) }
        let file = temporary("xml")
        try InterchangeIO.write(score, to: file)
        let xml = try String(contentsOf: file, encoding: .utf8)
        for tag in ["<chord/>", "<tie type=\"start\"/>", "<tie type=\"stop\"/>", "<backup>", "<rest/>", "<dynamics>"] {
            XCTAssertTrue(xml.contains(tag), "Missing \(tag)")
        }
    }

    func testCompoundMarksKeepTheirIdentityOnChordsAndTies() throws {
        var notes = [
            Note(pitch: 60, start: 1440, tieToNext: true),
            Note(pitch: 64, start: 1440, duration: 960),
            Note(pitch: 67, start: 1440, duration: 960),
            Note(pitch: 60, start: 1920),
            Note(pitch: 62, start: 2400),
            Note(pitch: 63, start: 2880)
        ]
        notes[0].marks = [.accent, .mutedMarcato]
        notes[1].marks = [.conSordino, .marcato]
        notes[2].marks = [.sulPonticelloTremolo, .sforzando]
        notes[3].marks = [.tenuto, .shortHarmonic]
        notes[4].marks = [.legatoText, .trillMinorSecond]
        notes[5].marks = [.bartokPizzicato, .accent]
        let score = Score(bars: 2, tracks: [Track(notes: notes)])
        for suffix in ["mid", "musicxml"] { try roundTrip(score, suffix: suffix) }

        let file = temporary("musicxml")
        try InterchangeIO.write(score, to: file)
        let xml = try String(contentsOf: file, encoding: .utf8)
        for tag in ["<strong-accent/>", "<play><mute>on</mute></play>", "<sfz/>", "<harmonic/>",
                    "<snap-pizzicato/>", "<other-technical>legato</other-technical>", "<staccato/>"] {
            XCTAssertTrue(xml.contains(tag), "Missing \(tag)")
        }
        let edited = xml.replacingOccurrences(of: "<strong-accent/>", with: "<spiccato/>")
        try Data(edited.utf8).write(to: file)
        let restored = try XCTUnwrap(InterchangeIO.read(file).tracks.first)
        XCTAssertEqual(restored.notes.first?.marks, [.accent, .conSordino, .spiccato])
    }

    func testTrillAccidentalsFollowTheWrittenPitch() throws {
        let notes = [
            Note(pitch: 61, articulation: .trillMinorSecond, spelling: "C#4"),
            Note(pitch: 61, start: 480, articulation: .trillMinorSecond, spelling: "Db4"),
            Note(pitch: 64, start: 960, articulation: .trillMajorSecond),
            Note(pitch: 67, start: 1440, articulation: .trill)
        ]
        let file = temporary("musicxml")
        try InterchangeIO.write(Score(bars: 1, tracks: [Track(notes: notes)]), to: file)
        let xml = try String(contentsOf: file, encoding: .utf8)
        for (interval, symbol) in [("half", "natural"), ("half", "flat-flat"), ("whole", "sharp")] {
            XCTAssertTrue(xml.contains("<trill-mark trill-step=\"\(interval)\"/><accidental-mark placement=\"above\">\(symbol)</accidental-mark>"))
        }
        let printed = xml.replacingOccurrences(of: " trill-step=\"half\"", with: "")
            .replacingOccurrences(of: " trill-step=\"whole\"", with: "")
        try Data(printed.utf8).write(to: file)
        let restored = try XCTUnwrap(InterchangeIO.read(file).tracks.first)
        XCTAssertEqual(restored.notes.map(\.marks), notes.map(\.marks))
    }

    func testExternalNoteMarkingsStayOnTheirOwnNote() throws {
        let source = """
        <score-partwise><part id="P"><measure number="1">
        <direction><direction-type><dynamics><sfz/></dynamics></direction-type><offset>1</offset></direction>
        <note><pitch><step>G</step><octave>4</octave></pitch><duration>1</duration>
        <notations><articulations><staccatissimo/><scoop/></articulations>
        <technical><other-technical>con sord.</other-technical><double-tongue/></technical></notations>
        <notations><ornaments><trill-mark trill-step="half"/></ornaments></notations></note>
        <note><pitch><step>A</step><octave>4</octave></pitch><duration>1</duration>
        <notations><articulations><other-articulation>legato</other-articulation></articulations></notations></note>
        <note><pitch><step>B</step><octave>4</octave></pitch><duration>1</duration></note>
        </measure></part></score-partwise>
        """
        let file = temporary("xml")
        try Data(source.utf8).write(to: file)
        let track = try XCTUnwrap(InterchangeIO.read(file).tracks.first)
        XCTAssertEqual(track.notes.map(\.marks), [
            [.staccatissimo, .rip, .conSordino, .multipleTonguing, .trillMinorSecond], [.legato, .sforzando], []
        ])
    }

    func testDMinorSignatureAndLeadingTone() throws {
        let notes = [Note(pitch: 61), Note(pitch: 62, start: 480)]
        let score = Score(key: -1, mode: .minor, bars: 8, tracks: [Track(notes: notes)])
        let midi = temporary("mid")
        try InterchangeIO.write(score, to: midi)
        let data = try Data(contentsOf: midi)
        XCTAssertNotNil(data.range(of: Data([0xFF, 0x59, 2, 0xFF, 1])))
        XCTAssertEqual(try InterchangeIO.read(midi).keySignature, score.keySignature)
        let xml = temporary("musicxml")
        try InterchangeIO.write(score, to: xml)
        let text = try String(contentsOf: xml, encoding: .utf8)
        XCTAssertTrue(text.contains("<fifths>-1</fifths><mode>minor</mode>"))
        XCTAssertTrue(text.contains("<step>C</step><alter>1</alter><octave>4</octave>"))
        let copy = try InterchangeIO.read(xml)
        XCTAssertEqual(copy.keySignature, score.keySignature)
        XCTAssertEqual(copy.tracks.first?.notes.map(\.pitch), [61, 62])
    }

    func testOrchestralDemo() throws {
        for suffix in ["MIDI", "XML"] { try roundTrip(.demo(), suffix: suffix) }
    }

    func testWrittenTechniquesAndExplicitTiesTravelWithoutSwitches() throws {
        var first = Note(pitch: 61, start: 960, spelling: "Db4", slurStart: true)
        first.marks = [.accent, .staccato]
        let chain = [first, Note(pitch: 65, start: 1440, slurEnd: true, tieToNext: true),
                     Note(pitch: 65, start: 1920, duration: 240, velocity: 53, tieToNext: true),
                     Note(pitch: 65, start: 2160, duration: 240),
                     Note(pitch: 68, start: 2400, direction: .pizzicato),
                     Note(pitch: 69, start: 2880, direction: .arco)]
        var part = Track(name: "Bob", program: 73, notes: chain)
        let normal = ArticulationMapping(written: .normal, technique: "Long", trigger: .init(kind: .keyswitch, number: 1))
        let short = ArticulationMapping(written: .staccato, technique: "Short", trigger: .init(kind: .keyswitch, number: 2))
        try part.applySound(SoundPreset(name: "Private patch", program: 73, instrument: Plugin(), mappings: [normal, short]))
        let score = Score(bars: 2, tracks: [part])
        for format in ["musicxml", "mid"] {
            let file = temporary(format)
            try InterchangeIO.write(score, to: file)
            let bytes = try Data(contentsOf: file)
            XCTAssertNil(bytes.range(of: Data("Private patch".utf8)))
            let restored = try XCTUnwrap(InterchangeIO.read(file).tracks.first)
            XCTAssertEqual(restored.name, "Bob")
            XCTAssertEqual(restored.program, 73)
            XCTAssertNil(restored.instrument)
            XCTAssertTrue(restored.controls.isEmpty)
            XCTAssertEqual(restored.notes.map(\.pitch), chain.map(\.pitch))
            XCTAssertEqual(restored.notes.map(\.marks), chain.map(\.marks))
            XCTAssertEqual(restored.notes.map(\.direction), chain.map(\.direction))
            XCTAssertEqual(restored.notes.map(\.slurStart), chain.map(\.slurStart))
            XCTAssertEqual(restored.notes.map(\.slurEnd), chain.map(\.slurEnd))
            XCTAssertEqual(restored.notes.map(\.tieToNext), chain.map(\.tieToNext))
            XCTAssertEqual(restored.notes.map(\.velocity), chain.map(\.velocity))
            XCTAssertEqual(restored.notes.first?.spelling, "Db4")
            XCTAssertEqual(restored.performanceNotes.map(\.duration), [480, 960, 480, 480])
            if format == "mid" {
                XCTAssertEqual(bytes.filter { $0 == 0x90 }.count, 4)
            } else {
                let xml = String(decoding: bytes, as: UTF8.self)
                XCTAssertTrue(xml.contains("<slur type=\"start\""))
                XCTAssertTrue(xml.contains("<slur type=\"stop\""))
                XCTAssertTrue(xml.contains("<instrument-name>Flute</instrument-name>"))
                XCTAssertTrue(xml.contains("<words>pizz.</words>"))
            }
        }
    }

    func testFormatZeroRunningStatusAndChannelSeparation() throws {
        let body: [UInt8] = [
            0, 0xFF, 0x51, 3, 0x07, 0xA1, 0x20,
            0, 0xFF, 0x58, 4, 3, 2, 24, 8,
            0, 0xFF, 0x59, 2, 0xFD, 1,
            0, 0xFF, 6, 1, 65,
            0, 0xC0, 40,
            0, 0xC1, 42,
            0, 0xB1, 11, 96,
            0, 0x90, 60, 100,
            0, 64, 80,
            0, 0x91, 48, 40,
            48, 48, 0,
            48, 0x80, 60, 0,
            0, 64, 0,
            0, 0xFF, 0x2F, 0
        ]
        let header: [UInt8] = [77, 84, 104, 100, 0, 0, 0, 6, 0, 0, 0, 1, 0, 96, 77, 84, 114, 107, 0, 0, 0, UInt8(body.count)]
        let file = temporary("mid")
        try Data(header + body).write(to: file)
        let score = try InterchangeIO.read(file)
        XCTAssertEqual(score.tempo, 120)
        XCTAssertEqual(score.numerator, 3)
        XCTAssertEqual(score.denominator, 4)
        XCTAssertEqual(score.key, -3)
        XCTAssertEqual(score.mode, .minor)
        XCTAssertEqual(score.markers, [Marker(tick: 0, name: "A")])
        XCTAssertEqual(score.tracks.map(\.program), [40, 42])
        XCTAssertEqual(score.tracks.first?.notes.map(\.pitch), [60, 64])
        XCTAssertEqual(score.tracks.first?.notes.map(\.duration), [480, 480])
        XCTAssertEqual(score.tracks.last?.notes.first?.duration, 240)
        XCTAssertEqual(score.tracks.last?.controls, [Control(tick: 0, number: 11, value: 96)])
        try Data((header + body).dropLast()).write(to: file)
        XCTAssertThrowsError(try InterchangeIO.read(file))
    }

    func testExternalXMLWithTranspositionTiesAndPlaybackDirections() throws {
        let source = """
        <score-partwise version="4.0">
        <part-list><score-part id="P"><part-name>Clarinet</part-name></score-part></part-list>
        <part id="P">
        <measure number="1">
        <attributes><divisions>2</divisions><time><beats>2</beats><beat-type>4</beat-type></time>
        <transpose><chromatic>-2</chromatic></transpose></attributes>
        <direction><direction-type><metronome><beat-unit>eighth</beat-unit><per-minute>180</per-minute></metronome></direction-type></direction>
        <direction><direction-type><dynamics><pp/></dynamics></direction-type><sound damper-pedal="yes"/></direction>
        <note><rest/><duration>2</duration></note>
        <note><pitch><step>D</step><octave>4</octave></pitch><duration>2</duration><tie type="start"/></note>
        </measure>
        <measure number="2">
        <note><pitch><step>D</step><octave>4</octave></pitch><duration>2</duration><tie type="stop"/></note>
        <sound dynamics="100"/>
        <note><pitch><step>F</step><alter>1</alter><octave>4</octave></pitch><duration>2</duration>
        <notations><articulations><strong-accent/></articulations></notations></note>
        </measure></part></score-partwise>
        """
        let file = temporary("xml")
        try Data(source.utf8).write(to: file)
        let score = try InterchangeIO.read(file)
        let track = try XCTUnwrap(score.tracks.first)
        XCTAssertEqual(score.tempo, 90)
        XCTAssertEqual(track.notes.map(\.pitch), [60, 64])
        XCTAssertEqual(track.notes.map(\.start), [480, 1440])
        XCTAssertEqual(track.notes.map(\.duration), [960, 480])
        XCTAssertEqual(track.notes.map(\.velocity), [32, 90])
        XCTAssertEqual(track.notes.map(\.articulation), [.normal, .marcato])
        XCTAssertEqual(track.controls, [Control(tick: 0, number: 64, value: 127)])
    }

    func testTupletsAndDeferredVelocityRoundAbsolutePositions() throws {
        let note = "<note><pitch><step>F</step><octave>3</octave></pitch><duration>1</duration></note>"
        let source = """
        <score-partwise><part id="P"><measure number="1">
        <attributes><divisions>7</divisions><time><beats>1</beats><beat-type>4</beat-type></time></attributes>
        <direction><direction-type><dynamics><f/></dynamics></direction-type><offset>3</offset></direction>
        \(String(repeating: note, count: 7))
        </measure></part></score-partwise>
        """
        let file = temporary("xml")
        try Data(source.utf8).write(to: file)
        let score = try InterchangeIO.read(file)
        let track = try XCTUnwrap(score.tracks.first)
        XCTAssertEqual(score.bars, 1)
        XCTAssertEqual(track.notes.map(\.duration).reduce(0, +), Score.ppq)
        XCTAssertEqual(track.notes.map(\.velocity), [88, 88, 88, 96, 96, 96, 96])
    }

    func testTimewisePickupAndPedal() throws {
        let source = """
        <score-timewise version="4.0"><part-list>
        <score-part id="V"><part-name>Violin</part-name></score-part>
        <score-part id="C"><part-name>Cello</part-name></score-part>
        </part-list>
        <measure number="0" implicit="yes">
        <part id="V"><note><pitch><step>G</step><octave>4</octave></pitch><duration>1</duration></note></part>
        <part id="C"><note><rest/><duration>1</duration></note></part></measure>
        <measure number="1">
        <part id="V"><note><rest/><duration>4</duration></note></part>
        <part id="C"><sound soft-pedal="50"/><note><pitch><step>C</step><octave>3</octave></pitch><duration>4</duration></note></part>
        </measure></score-timewise>
        """
        let file = temporary("musicxml")
        try Data(source.utf8).write(to: file)
        let score = try InterchangeIO.read(file)
        XCTAssertEqual(score.tracks.map(\.name), ["Violin", "Cello"])
        XCTAssertEqual(score.tracks.last?.notes.first?.start, 480)
        XCTAssertEqual(score.tracks.last?.controls, [Control(tick: 480, number: 67, value: 64)])
    }

    func testRejectUnknownAndMalformedFiles() throws {
        let file = temporary("pdf")
        XCTAssertThrowsError(try InterchangeIO.write(.demo(), to: file))
        XCTAssertThrowsError(try InterchangeIO.read(file))
        for (suffix, contents) in [("mid", "MThd"), ("xml", "<svg/>"), ("musicxml", "<score-partwise/>")] {
            let url = temporary(suffix)
            try Data(contents.utf8).write(to: url)
            XCTAssertThrowsError(try InterchangeIO.read(url))
        }
    }
}
