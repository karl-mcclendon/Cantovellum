import ScoreCore

public struct InstrumentLoadingProgress: Sendable, Equatable {
    public let completed: Int
    public let total: Int
    public let name: String

    public init(completed: Int, total: Int, name: String) {
        self.completed = completed
        self.total = total
        self.name = name
    }
}

struct PartResources: Equatable, Sendable {
    enum Instrument: Equatable, Sendable {
        case builtIn(Int, drums: Bool, pluck: Bool)
        case live(Plugin)
        case frozen(StemKey)
    }

    let id: String
    let instrument: Instrument?
    let effects: [Int: Plugin]
    let complete: Bool

    init(track: Track, score: Score, freeze: Bool, deferLive: Bool, allowing: (Plugin) -> Bool) {
        id = track.id
        if track.builtIn {
            let pluck = [40, 41, 42, 43, 44, 48, 49, 50, 51].contains(track.program) &&
                track.notes.contains { $0.direction == .pizzicato || $0.marks.contains(where: \.isPizzicato) }
            instrument = .builtIn(track.program, drums: track.playbackSound.isDrumKit, pluck: pluck)
        } else if !deferLive, let plugin = track.instrument, allowing(plugin) {
            instrument = freeze ? .frozen(StemKey(track, score)) : .live(plugin)
        } else {
            instrument = nil
        }
        effects = Dictionary(uniqueKeysWithValues: track.effects.enumerated().compactMap { index, effect in
            !effect.bypass && allowing(effect) ? (index, effect) : nil
        })
        complete = instrument != nil && effects.count == track.effects.filter { !$0.bypass }.count
    }
}

struct InstrumentPlan: Equatable, Sendable {
    let parts: [PartResources]
    let complete: Bool
    let exceedsBackgroundLimit: Bool

    init(_ score: Score, foreground: Bool = false, allowing: (Plugin) -> Bool) {
        let cached = StemCache.candidates(score)
        var live = 0
        parts = score.tracks.map { track in
            let freeze = cached.contains(track.id)
            let liveBBC = !freeze && StemCache.canFreeze(track)
            if liveBBC { live += 1 }
            return PartResources(track: track, score: score, freeze: freeze,
                                 deferLive: !foreground && liveBBC && live > StemCache.liveLimit, allowing: allowing)
        }
        exceedsBackgroundLimit = foreground && live > StemCache.liveLimit
        complete = parts.allSatisfy(\.complete)
    }
}

extension UnitRack {
    func prepare(_ score: Score, plan: InstrumentPlan, stems: StemCache,
                 before: (@Sendable (Track) async throws -> Void)?,
                 progress: @MainActor @Sendable (InstrumentLoadingProgress, PartResources?) throws -> Void) async throws -> FrozenParts {
        try Task.checkCancellation()
        try score.validate()
        discardUnused(score)
        var cached = Set<String>()
        for (part, track) in zip(plan.parts, score.tracks) {
            if case .frozen = part.instrument { cached.insert(part.id) }
            if StemCache.canFreeze(track), cached.contains(part.id) || part.instrument == nil {
                releaseInactiveInstrument(trackID: part.id)
            }
            guard preparedParts[part.id] != part else { continue }
            preparedParts[part.id] = nil
        }
        await stems.discardUnused(score, candidates: cached)
        let missing = cached.subtracting(await stems.parts().keys)
        let pending = zip(score.tracks, plan.parts).filter { track, part in
            missing.contains(track.id) || (preparedParts[track.id] != part &&
                                           (part.instrument != nil || !part.effects.isEmpty))
        }
        let total = plan.parts.count
        var completed = plan.parts.filter {
            $0.complete && preparedParts[$0.id] == $0 && !missing.contains($0.id)
        }.count
        for (track, part) in pending {
            try Task.checkCancellation()
            try await progress(.init(completed: completed, total: total, name: track.name), part)
            try await before?(track)
            try Task.checkCancellation()
            switch part.instrument {
            case .builtIn(_, _, let pluck):
                _ = try sampler(track, preloading: true)
                if pluck { _ = try sampler(track, pluck: true, preloading: true) }
            case .live:
                let instrument = try await unit(track, renderRange: 0..<score.lengthTicks)
                try await AUHost.waitForPatch(in: instrument)
            case .frozen:
                try await stems.freeze(track, in: score)
            case nil: break
            }
            for index in part.effects.keys.sorted() {
                _ = try await unit(track, effect: index)
            }
            try Task.checkCancellation()
            preparedParts[track.id] = part
            if part.complete { completed += 1 }
        }
        try await progress(.init(completed: completed, total: total, name: ""), nil)
        return await stems.parts()
    }
}
