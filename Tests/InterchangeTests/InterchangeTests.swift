import Foundation
import Interchange
import ScoreCore
import XCTest

final class InterchangeTests: XCTestCase {
    private func temporary(_ suffix: String) -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(suffix)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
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
                track.notes.map { [$0.start, $0.pitch, $0.duration, $0.velocity, Articulation.allCases.firstIndex(of: $0.articulation) ?? -1] }
                    .sorted { $0.lexicographicallyPrecedes($1) }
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
        var score = Score(title: "Étude <I> & 変", tempo: 94.5, numerator: 5, denominator: 8, key: -3, bars: 4,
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
