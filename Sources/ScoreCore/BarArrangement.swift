package struct BarArrangement: Sendable {
    package struct Segment: Equatable, Sendable {
        package let source: Range<Int>
        package let destination: Range<Int>

        func map(_ tick: Int) -> Int {
            destination.lowerBound + (tick - source.lowerBound)
        }
    }

    package let score: Score
    package let segments: [Segment]

    package init(_ source: Score, bars: [ClosedRange<Int>]) throws {
        guard (1...128).contains(bars.count) else {
            throw ScoreError.invalid("Use between 1 and 128 source ranges for the arrangement.")
        }
        try source.validate()
        let width = source.ticksPerBar
        var requested: [Segment] = []
        var runs: [Segment] = []
        var count = 0
        for (index, range) in bars.enumerated() {
            guard range.lowerBound >= 1, range.upperBound <= source.bars else {
                throw ScoreError.invalid("Arrangement range \(index + 1) must use source bars 1 through \(source.bars).")
            }
            guard range.count <= 10_000 - count else {
                throw ScoreError.invalid("An arrangement may contain at most 10,000 bars.")
            }
            let input = (range.lowerBound - 1) * width ..< range.upperBound * width
            let output = count * width ..< (count + range.count) * width
            let segment = Segment(source: input, destination: output)
            requested.append(segment)
            if let prior = runs.last, prior.source.upperBound == input.lowerBound {
                runs[runs.count - 1] = Segment(source: prior.source.lowerBound..<input.upperBound,
                                               destination: prior.destination.lowerBound..<output.upperBound)
            } else {
                runs.append(segment)
            }
            count += range.count
        }
        segments = requested
        if runs.count == 1, runs[0].source == 0..<source.lengthTicks {
            score = source
            return
        }
        var builder = ArrangementBuilder(index: SourceIndex(source, runs: runs))
        score = try builder.arrange(source, bars: count)
    }
}

private struct SourceIndex {
    let runs: [BarArrangement.Segment]
    let byStart: [Int]
    private let width: Int
    private let byBar: [[Int]]
    private let after: [Int]

    init(_ source: Score, runs: [BarArrangement.Segment]) {
        self.runs = runs
        width = source.ticksPerBar
        byStart = runs.indices.sorted { runs[$0].source.lowerBound < runs[$1].source.lowerBound }
        var hosts = [[Int]](repeating: [], count: source.bars)
        for (index, run) in runs.enumerated() {
            for bar in (run.source.lowerBound / width)..<(run.source.upperBound / width) {
                hosts[bar].append(index)
            }
        }
        byBar = hosts
        var cursor = 0
        var offsets: [Int] = []
        for bar in hosts.indices {
            while cursor < byStart.count, runs[byStart[cursor]].source.lowerBound / width <= bar { cursor += 1 }
            offsets.append(cursor)
        }
        after = offsets
    }

    func occurrences(_ start: Int, until end: Int? = nil) -> [Int] {
        let first = min(byBar.count - 1, start / width)
        guard let end, end > start else { return byBar[first] }
        let last = (end - 1) / width
        guard after[first] < after[last] else { return byBar[first] }
        return (byBar[first] + byStart[after[first]..<after[last]]).sorted()
    }
}

private struct OccurrenceIDs {
    var reserved: Set<String>
    var used = Set<String>()

    mutating func assign(_ source: String, in run: Int) -> String {
        if used.insert(source).inserted { return source }
        let base = "\(source)~\(run + 1)"
        var id = base
        var suffix = 2
        while !reserved.insert(id).inserted {
            id = "\(base)-\(suffix)"
            suffix += 1
        }
        return id
    }
}

private struct ArrangementBuilder {
    typealias Copy = (run: Int, id: String)
    let index: SourceIndex
    var remaining = 1_000_000
    var noteIDs = OccurrenceIDs(reserved: [])
    var notes: [String: [Copy]] = [:]
    var spots: [String: [Copy]] = [:]

    mutating func charge(_ count: Int) throws {
        guard count <= remaining else {
            throw ScoreError.invalid("The arrangement exceeds one million events, passage references and sketch locations.")
        }
        remaining -= count
    }

    mutating func preflight(_ source: Score) throws {
        for passage in source.passages {
            for id in passage.noteIDs { notes[id] = [] }
        }
        var linkedCounts: [String: Int] = [:]
        for track in source.tracks {
            for note in track.notes {
                let count = index.occurrences(note.start, until: note.start + note.duration).count
                try charge(count)
                if notes[note.id] != nil { linkedCounts[note.id] = count }
                noteIDs.reserved.insert(note.id)
            }
            for control in track.controls { try charge(index.occurrences(control.tick).count) }
        }
        for marker in source.markers { try charge(index.occurrences(marker.tick).count) }
        var spotCounts: [String: Int] = [:]
        for spot in source.spots {
            let count = spot.seconds == nil ? index.occurrences(spot.tick, until: spot.endTick).count : 1
            try charge(count)
            spotCounts[spot.id] = count
        }
        for motif in source.motifs {
            for location in motif.intent?.locations ?? [] {
                if let id = location.spotID {
                    try charge(spotCounts[id] ?? 0)
                } else if let span = location.tickRange(in: source) {
                    try charge(index.occurrences(span.lowerBound, until: span.upperBound).count)
                }
            }
        }
        for passage in source.passages {
            for id in passage.noteIDs { try charge(linkedCounts[id] ?? 0) }
        }
    }

    mutating func arrange(_ source: Score, bars: Int) throws -> Score {
        try preflight(source)
        var result = source
        result.bars = bars
        if let run = index.runs.first(where: {
            $0.source.lowerBound <= source.loopStart && $0.source.upperBound >= source.loopEnd
        }), source.loopEnabled || source.loopStart != 0 || source.loopEnd != source.lengthTicks {
            result.loopStart = run.map(source.loopStart)
            result.loopEnd = run.map(source.loopEnd)
        } else {
            result.loopStart = 0
            result.loopEnd = result.lengthTicks
            result.loopEnabled = false
            result.loopIntro = false
        }
        for i in source.tracks.indices {
            result.tracks[i].notes = projectNotes(source.tracks[i])
            result.tracks[i].controls = try projectControls(source.tracks[i])
        }
        result.markers = source.markers.flatMap { marker in
            index.occurrences(marker.tick).map { run in
                Marker(tick: index.runs[run].map(marker.tick), name: marker.name)
            }
        }.sorted { $0.tick < $1.tick }
        result.spots = projectSpots(source)
        for i in source.motifs.indices {
            guard let locations = source.motifs[i].intent?.locations, !locations.isEmpty else { continue }
            result.motifs[i].intent?.locations = projectLocations(locations, in: source)
        }
        result.passages = projectPassages(source)
        result.synchronizeSpotTimes()
        try result.validate()
        return result
    }

    mutating func projectNotes(_ track: Track) -> [Note] {
        guard !track.notes.isEmpty else { return [] }
        let written = track.notes.sorted { $0.start < $1.start }
        let owners = track.articulationControllerIDs
        let contextual = !owners.isEmpty || written.contains { $0.slurStart || $0.direction != nil }
        let attacks = contextual ? Dictionary(uniqueKeysWithValues: track.performanceNotes.map { ($0.id, $0) }) : [:]
        var selected = [[Int]](repeating: [], count: index.runs.count)
        var next = [Int](repeating: Int.max, count: 128)
        for i in written.indices.reversed() {
            let note = written[i]
            for position in index.occurrences(note.start, until: note.start + note.duration) {
                let lower = index.runs[position].source.lowerBound
                if note.start >= lower || next[note.pitch] > lower { selected[position].append(i) }
            }
            next[note.pitch] = note.start
        }

        var direction = PlayingDirection.arco
        var entry = [PlayingDirection](repeating: .arco, count: index.runs.count)
        var cursor = 0
        for position in index.byStart {
            while cursor < written.count, written[cursor].start < index.runs[position].source.lowerBound {
                if let change = written[cursor].direction { direction = change }
                cursor += 1
            }
            entry[position] = direction
        }

        var output: [Note] = []
        direction = .arco
        for (position, run) in index.runs.enumerated() {
            let indices = selected[position].reversed()
            guard let first = indices.first else { continue }
            let lower = run.source.lowerBound
            let upper = run.source.upperBound
            let onset = max(lower, written[first].start)
            let explicit = indices.prefix { written[$0].start <= onset }.contains {
                written[$0].start >= lower && written[$0].direction != nil
            }
            let opens = indices.first { written[$0].start >= lower && written[$0].slurStart }
            let closes = indices.last { written[$0].start >= lower && written[$0].slurEnd }
            let firstSlur = opens.map { written[$0].start } ?? Int.max
            let lastSlur = closes.map { written[$0].start } ?? -1
            for i in indices {
                let source = written[i]
                let end = source.start + source.duration
                let owner = owners[source.id]
                let attack = attacks[owner ?? source.id]
                let resume = source.start < lower || (source.start == lower && owner != nil)
                var copy = resume ? attack ?? source : source
                copy.id = noteIDs.assign(source.id, in: position)
                copy.spelling = source.spelling
                copy.start = run.map(max(source.start, lower))
                copy.duration = min(end, upper) - max(source.start, lower)
                copy.tieToNext = source.tieToNext && end < upper
                copy.slurStart = source.slurStart && source.start >= lower && source.start < lastSlur
                copy.slurEnd = source.slurEnd && source.start > firstSlur
                if (source.start < firstSlur || source.start > lastSlur),
                   attack?.marks.contains(.legato) == true, !copy.marks.contains(.legato) {
                    copy.marks.append(.legato)
                }
                copy.direction = source.start < lower ? nil : source.direction
                if i == first && !explicit && direction != entry[position] { copy.direction = entry[position] }
                if let change = copy.direction { direction = change }
                notes[source.id]?.append((position, copy.id))
                output.append(copy)
            }
        }
        return output
    }

    mutating func projectControls(_ track: Track) throws -> [Control] {
        guard !track.controls.isEmpty else { return [] }
        let points = track.controls.sorted { $0.tick < $1.tick }
        var offsets = [Int](repeating: 0, count: index.runs.count)
        var entry = [[Int: Int]](repeating: [:], count: index.runs.count)
        var state: [Int: Int] = [:]
        func remember(_ point: Control) {
            if point.number < 120 { state[point.number] = point.value }
            if point.number == 121 { state.removeAll() }
        }
        var cursor = 0
        for position in index.byStart {
            while cursor < points.count, points[cursor].tick < index.runs[position].source.lowerBound {
                remember(points[cursor])
                cursor += 1
            }
            entry[position] = state
            offsets[position] = cursor
        }

        let defaults = [7: 100, 10: 64, 11: 127]
        var output: [Control] = []
        state.removeAll()
        for (position, run) in index.runs.enumerated() {
            let inherited = entry[position]
            let events = points[offsets[position]...].prefix { $0.tick < run.source.upperBound }
            let atStart = events.prefix { $0.tick == run.source.lowerBound }
            let exact = Set(atStart.map(\.number))
            let pedal = atStart.first { $0.number == 64 }?.value ?? inherited[64] ?? 0
            if (state[64] ?? 0) >= 64, pedal >= 64 {
                try charge(1)
                output.append(Control(tick: run.destination.lowerBound, number: 64, value: 0))
                state[64] = 0
            }
            for number in Set(state.keys).union(inherited.keys).subtracting(exact).sorted() {
                let value = inherited[number] ?? defaults[number] ?? 0
                guard state[number] != value else { continue }
                try charge(1)
                output.append(Control(tick: run.destination.lowerBound, number: number, value: value))
                state[number] = value
            }
            for var point in events {
                point.tick = run.map(point.tick)
                output.append(point)
                remember(point)
            }
        }
        return output
    }

    mutating func projectSpots(_ source: Score) -> [Spot] {
        var identifiers = OccurrenceIDs(reserved: Set(source.spots.map(\.id)))
        var output: [Spot] = []
        for spot in source.spots {
            if spot.seconds != nil {
                output.append(spot)
                spots[spot.id] = [(0, spot.id)]
                continue
            }
            for position in index.occurrences(spot.tick, until: spot.endTick) {
                let run = index.runs[position]
                var copy = spot
                copy.id = identifiers.assign(spot.id, in: position)
                copy.tick = run.map(max(spot.tick, run.source.lowerBound))
                copy.endTick = spot.endTick.map { run.map(min($0, run.source.upperBound)) }
                spots[spot.id, default: []].append((position, copy.id))
                output.append(copy)
            }
        }
        return output
    }

    func projectLocations(_ locations: [SketchIntent.Location], in source: Score) -> [SketchIntent.Location] {
        var output: [SketchIntent.Location] = []
        let width = source.ticksPerBar
        for var location in locations {
            if let id = location.spotID {
                for copy in spots[id] ?? [] {
                    location.spotID = copy.id
                    output.append(location)
                }
            } else if let span = location.tickRange(in: source) {
                for position in index.occurrences(span.lowerBound, until: span.upperBound) {
                    let run = index.runs[position]
                    let retained = span.clamped(to: run.source)
                    location.startBar = run.map(retained.lowerBound) / width + 1
                    location.endBar = run.map(retained.upperBound) / width
                    output.append(location)
                }
            }
        }
        return output
    }

    func projectPassages(_ source: Score) -> [Passage] {
        var identifiers = OccurrenceIDs(reserved: Set(source.passages.map(\.id)))
        var output: [Passage] = []
        for passage in source.passages {
            var grouped: [Int: [String]] = [:]
            for id in passage.noteIDs {
                for note in notes[id] ?? [] { grouped[note.run, default: []].append(note.id) }
            }
            let linked = passage.spotID.flatMap { spots[$0] } ?? []
            for position in grouped.keys.sorted() {
                let spotID = nearestSpot(linked, to: position)
                guard passage.motifID != nil || spotID != nil else { continue }
                let id = identifiers.assign(passage.id, in: position)
                output.append(Passage(id: id, motifID: passage.motifID, spotID: spotID,
                                      trackID: passage.trackID, noteIDs: grouped[position] ?? []))
            }
        }
        return output
    }

    private func nearestSpot(_ copies: [Copy], to run: Int) -> String? {
        var low = 0
        var high = copies.count
        while low < high {
            let middle = (low + high) / 2
            if copies[middle].run < run { low = middle + 1 }
            else { high = middle }
        }
        guard low > 0 else { return copies.first?.id }
        guard low < copies.count else { return copies.last?.id }
        let earlier = copies[low - 1]
        let later = copies[low]
        return run - earlier.run <= later.run - run ? earlier.id : later.id
    }
}
