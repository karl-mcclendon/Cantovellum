import Foundation
import ScoreCore

extension MusicXML {
    static let pedalNames = [64: "damper-pedal", 66: "sostenuto-pedal", 67: "soft-pedal"]

    static func write(_ score: Score) throws -> Data {
        guard !score.tracks.isEmpty else {
            throw ScoreError.invalid("MusicXML needs at least one part.")
        }
        var xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE score-partwise PUBLIC "-//Recordare//DTD MusicXML 4.0 Partwise//EN" "http://www.musicxml.org/dtds/partwise.dtd">
        <score-partwise version="4.0">
        <work><work-title>\(escape(score.title))</work-title></work>
        <part-list>

        """
        for (index, track) in score.tracks.enumerated() {
            let id = "P\(index + 1)"
            if let hits = track.percussion {
                xml += "<score-part id=\"\(id)\"><part-name>\(escape(track.name))</part-name>\n"
                for hit in hits {
                    xml += "<score-instrument id=\"\(id)-I\(hit.pitch)\"><instrument-name>\(escape(hit.name))</instrument-name></score-instrument>\n"
                }
                for hit in hits {
                    xml += """
                    <midi-instrument id="\(id)-I\(hit.pitch)"><midi-channel>10</midi-channel><midi-unpitched>\(hit.fallback + 1)</midi-unpitched><volume>\(track.volume * 100)</volume><pan>\(track.pan * 90)</pan></midi-instrument>

                    """
                }
                xml += "</score-part>\n"
                continue
            }
            let assigned = track.currentSound
            let drums = assigned.isDrumKit
            let name = assigned.hasInstrumentMetadata ? (assigned.partName ?? track.name) : assigned.writtenInstrument.name
            xml += """
            <score-part id="\(id)">
            <part-name>\(escape(track.name))</part-name>
            <score-instrument id="\(id)-I"><instrument-name>\(escape(name))</instrument-name></score-instrument>
            <midi-instrument id="\(id)-I"><midi-channel>\(drums ? 10 : MIDI.channel(index) + 1)</midi-channel><midi-program>\(drums ? 1 : track.program + 1)</midi-program><volume>\(track.volume * 100)</volume><pan>\(track.pan * 90)</pan></midi-instrument>
            </score-part>

            """
        }
        xml += "</part-list>\n"
        for (index, track) in score.tracks.enumerated() {
            xml += "<part id=\"P\(index + 1)\">\n"
            var writer = PartWriter(score: score, track: track, partID: "P\(index + 1)", first: index == 0)
            writer.appendMeasures(to: &xml)
            xml += "</part>\n"
        }
        xml += "</score-partwise>\n"
        return Data(xml.utf8)
    }

    static func escape(_ text: String) -> String {
        String(text.unicodeScalars.filter { $0.value >= 32 || [9, 10, 13].contains($0.value) })
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\r", with: "&#13;")
    }

    private struct Chord {
        let start: Int
        let end: Int
        var notes: [Note]
    }

    private struct PartWriter {
        let score: Score
        let track: Track
        let partID: String
        let first: Bool
        var dynamic = ""
        var pendingTies = [Int: Set<Int>]()

        mutating func appendMeasures(to xml: inout String) {
            var lanes: [[Chord]] = []
            for note in track.notes.sorted(by: { $0.start < $1.start }) {
                let end = note.start + note.duration
                if let i = lanes.firstIndex(where: { lane in
                    guard let last = lane.last, last.start == note.start, last.end == end else { return false }
                    return !last.notes.contains(where: { $0.pitch == note.pitch })
                }) {
                    lanes[i][lanes[i].count - 1].notes.append(note)
                } else {
                    let chord = Chord(start: note.start, end: end, notes: [note])
                    if let i = lanes.firstIndex(where: { ($0.last?.end ?? 0) <= note.start }) {
                        lanes[i].append(chord)
                    } else {
                        lanes.append([chord])
                    }
                }
            }
            let bar = score.ticksPerBar
            let controls = Dictionary(grouping: track.controls) { $0.tick / bar }
            let directions = Dictionary(grouping: track.notes.filter { $0.direction != nil }) { $0.start / bar }
            for note in track.notes where note.tieToNext {
                pendingTies[note.start + note.duration, default: []].insert(note.pitch)
            }
            let markers = Dictionary(grouping: first ? score.markers : []) { min($0.tick / bar, score.bars - 1) }
            var cursors = [Int](repeating: 0, count: lanes.count)
            for number in 0..<score.bars {
                let start = number * bar
                let end = start + bar
                xml += "<measure number=\"\(number + 1)\">\n"
                if number == 0 { xml += header() }
                for note in directions[number] ?? [] {
                    let pizzicato = note.direction == .pizzicato
                    xml += "<direction><direction-type><words>\(pizzicato ? "pizz." : "arco")</words></direction-type><offset>\(note.start - start)</offset><sound pizzicato=\"\(pizzicato ? "yes" : "no")\"/></direction>\n"
                }
                for marker in markers[number] ?? [] {
                    xml += "<direction><direction-type><rehearsal>\(escape(marker.name))</rehearsal></direction-type><offset>\(marker.tick - start)</offset></direction>\n"
                }
                for control in controls[number] ?? [] {
                    let label = "Cantovellum CC \(control.number) \(control.value)"
                    let sound = pedalNames[control.number].map {
                        "<sound \($0)=\"\(Double(control.value) * 100 / 127)\"/>"
                    } ?? ""
                    xml += "<direction><direction-type><other-direction print-object=\"no\">\(label)</other-direction></direction-type><offset>\(control.tick - start)</offset>\(sound)</direction>\n"
                }
                var wroteVoice = false
                for i in lanes.indices {
                    var cursor = start
                    while cursors[i] < lanes[i].count {
                        let chord = lanes[i][cursors[i]]
                        guard chord.start < end else { break }
                        if cursor == start && wroteVoice { xml += "<backup><duration>\(bar)</duration></backup>\n" }
                        wroteVoice = true
                        xml += rest(chord.start - cursor, voice: i + 1)
                        let duration = min(end, chord.end) - max(start, chord.start)
                        for (n, note) in chord.notes.enumerated() {
                            xml += noteXML(note, duration: duration, chord: n > 0, voice: i + 1,
                                           stop: chord.start < start, start: chord.end > end)
                        }
                        cursor = min(end, chord.end)
                        if chord.end > end { break }
                        cursors[i] += 1
                    }
                    if cursor > start { xml += rest(end - cursor, voice: i + 1) }
                }
                if !wroteVoice { xml += "<note><rest measure=\"yes\"/><duration>\(bar)</duration></note>\n" }
                xml += "</measure>\n"
            }
        }

        func header() -> String {
            let clef: (String, Int)
            switch track.clef {
            case .treble: clef = ("G", 2)
            case .bass: clef = ("F", 4)
            case .alto: clef = ("C", 3)
            case .tenor: clef = ("C", 4)
            }
            let key = track.percussion == nil ? "<key><fifths>\(score.key)</fifths><mode>\(score.mode.rawValue)</mode></key>" : ""
            let staff = track.percussion.map { hits in
                "<clef><sign>percussion</sign></clef><staff-details><staff-lines>\(hits.count == 1 ? 1 : 5)</staff-lines></staff-details>"
            } ?? "<clef><sign>\(clef.0)</sign><line>\(clef.1)</line></clef>"
            var result = """
            <attributes>
            <divisions>\(Score.ppq)</divisions>
            \(key)
            <time><beats>\(score.numerator)</beats><beat-type>\(score.denominator)</beat-type></time>
            \(staff)
            </attributes>

            """
            result += "<direction><direction-type><other-direction print-object=\"no\">Cantovellum reverb \(track.reverb)</other-direction></direction-type></direction>\n"
            if first {
                result += "<direction><direction-type><metronome><beat-unit>quarter</beat-unit><per-minute>\(score.tempo)</per-minute></metronome></direction-type><sound tempo=\"\(score.tempo)\"/></direction>\n"
            }
            return result
        }

        func durationType(_ ticks: Int) -> String {
            let names = ["maxima", "long", "breve", "whole", "half", "quarter", "eighth", "16th", "32nd", "64th", "128th"]
            for (i, name) in names.enumerated() {
                let length = Score.ppq * 32 >> i
                if length == ticks { return "<type>\(name)</type>" }
                if length * 3 == ticks * 2 { return "<type>\(name)</type><dot/>" }
                if length * 7 == ticks * 4 { return "<type>\(name)</type><dot/><dot/>" }
            }
            return ""
        }

        func rest(_ ticks: Int, voice: Int) -> String {
            guard ticks > 0 else { return "" }
            return "<note><rest/><duration>\(ticks)</duration><voice>\(voice)</voice>\(durationType(ticks))</note>\n"
        }

        mutating func noteXML(_ note: Note, duration: Int, chord: Bool, voice: Int, stop: Bool, start: Bool) -> String {
            let spelling = score.keySignature.spelling(note)
            let alteration = spelling.alteration == 0 ? "" : "<alter>\(spelling.alteration)</alter>"
            let marks = note.marks
            let symbols = MusicXML.printedMarks(marks)
            let pizzicato = marks.contains(where: \.isPizzicato) ? " pizzicato=\"yes\"" : ""
            var xml = "<note dynamics=\"\(Double(note.velocity) * 100 / 90)\"\(pizzicato)>"
            if chord { xml += "<chord/>" }
            let hit = track.percussionHit(note.pitch)
            if let hit {
                let step = track.percussion?.count == 1 ? 30 : 34 + hit.position
                let letter = ["C", "D", "E", "F", "G", "A", "B"][step % 7]
                xml += "<unpitched><display-step>\(letter)</display-step><display-octave>\(step / 7)</display-octave></unpitched>"
            } else {
                xml += "<pitch><step>\(spelling.letter)</step>\(alteration)<octave>\(spelling.octave)</octave></pitch>"
            }
            xml += "<duration>\(duration)</duration>"
            var notations = ""
            let linked = !stop && pendingTies[note.start]?.remove(note.pitch) != nil
            for type in [(stop || linked) ? "stop" : "", (start || note.tieToNext) ? "start" : ""] where !type.isEmpty {
                xml += "<tie type=\"\(type)\"/>"
                notations += "<tied type=\"\(type)\"/>"
            }
            if let hit { xml += "<instrument id=\"\(partID)-I\(hit.pitch)\"/>" }
            xml += "<voice>\(voice)</voice>\(durationType(duration))"
            if let hit, hit.head != .normal {
                xml += "<notehead>\(hit.head == .cross ? "x" : hit.head.rawValue)</notehead>"
            }
            if !stop {
                if linked {
                    notations += "<other-notation type=\"single\" print-object=\"no\">Cantovellum tie</other-notation>"
                }
                if note.slurEnd { notations += "<slur type=\"stop\" number=\"1\"/>" }
                if note.slurStart { notations += "<slur type=\"start\" number=\"1\"/>" }
                notations += MusicXML.notationXML(symbols, for: note, in: score.keySignature)
                if voice == 1 && !chord && !marks.contains(.sforzando) {
                    let symbol = MusicXML.dynamics.min { abs($0.value - note.velocity) < abs($1.value - note.velocity) }?.name ?? "mf"
                    if symbol != dynamic {
                        notations += "<dynamics><\(symbol)/></dynamics>"
                        dynamic = symbol
                    }
                }
            }
            if !notations.isEmpty { xml += "<notations>\(notations)</notations>" }
            if symbols.contains(.conSordino) {
                xml += "<play><mute>on</mute></play>"
            }
            return xml + "</note>\n"
        }
    }

    static let dynamics: [(name: String, value: Int)] = [
        (name: "pppp", value: 8), ("ppp", 16), ("pp", 32), ("p", 48), ("mp", 64), ("mf", 80),
        ("f", 96), ("ff", 112), ("fff", 120), ("ffff", 127)
    ]
}
