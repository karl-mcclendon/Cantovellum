public struct SketchIntent: Codable, Equatable, Sendable {
    public enum Scope: String, CaseIterable, Codable, Sendable {
        case global, local
    }

    public enum Prominence: String, CaseIterable, Codable, Sendable {
        case subtle, supporting, featured, dominant
    }

    public enum Fidelity: String, CaseIterable, Codable, Sendable {
        case inspiration, recognizable, faithful
    }

    public enum Recurrence: String, CaseIterable, Codable, Sendable {
        case once, occasional, recurring, continuous
    }

    public struct Values: Codable, Equatable, Sendable {
        public var prominence: Prominence?
        public var fidelity: Fidelity?
        public var recurrence: Recurrence?

        public init(prominence: Prominence? = nil, fidelity: Fidelity? = nil, recurrence: Recurrence? = nil) {
            self.prominence = prominence
            self.fidelity = fidelity
            self.recurrence = recurrence
        }
    }

    public struct Location: Codable, Equatable, Sendable {
        public var spotID: String?
        public var startBar: Int?
        public var endBar: Int?
        public var withhold: Bool
        public var values: Values

        public init(spotID: String? = nil, startBar: Int? = nil, endBar: Int? = nil,
                    withhold: Bool = false, values: Values = .init()) {
            self.spotID = spotID
            self.startBar = startBar
            self.endBar = endBar
            self.withhold = withhold
            self.values = values
        }

        public init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            spotID = try fields.decodeIfPresent(String.self, forKey: .spotID)
            startBar = try fields.decodeIfPresent(Int.self, forKey: .startBar)
            endBar = try fields.decodeIfPresent(Int.self, forKey: .endBar)
            withhold = try fields.decodeIfPresent(Bool.self, forKey: .withhold) ?? false
            values = try fields.decodeIfPresent(Values.self, forKey: .values) ?? .init()
        }
    }

    public var scope: Scope
    public var defaults: Values
    public var locations: [Location]

    public init(scope: Scope, defaults: Values = .init(), locations: [Location] = []) {
        self.scope = scope
        self.defaults = defaults
        self.locations = locations
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        scope = try fields.decode(Scope.self, forKey: .scope)
        defaults = try fields.decodeIfPresent(Values.self, forKey: .defaults) ?? .init()
        locations = try fields.decodeIfPresent([Location].self, forKey: .locations) ?? []
    }

    public func validate(in score: Score) throws {
        try validate(bars: score.bars, spotSpans: score.sketchSpotSpans)
    }

    func validate(bars: Int, spotSpans: [String: Bool]) throws {
        var targeted = Set<String>()
        var ranges: [ClosedRange<Int>] = []
        for location in locations {
            guard !location.withhold || location.values == Values() else {
                throw ScoreError.invalid("A withheld sketch location cannot also specify how to use the sketch.")
            }
            switch (location.spotID, location.startBar, location.endBar) {
            case let (id?, nil, nil):
                guard let isSpan = spotSpans[id] else {
                    throw ScoreError.invalid("Sketch intent refers to unknown spot \(id).")
                }
                guard targeted.insert(id).inserted else {
                    throw ScoreError.invalid("Sketch intent can target spot \(id) only once.")
                }
                guard isSpan || location.values.recurrence != .continuous else {
                    throw ScoreError.invalid("Continuous use needs a range of bars or a spot with an end time.")
                }
            case let (nil, start?, end?):
                guard start >= 1, start <= end, end <= bars else {
                    throw ScoreError.invalid("Sketch intent needs a range within bars 1 through \(bars).")
                }
                ranges.append(start...end)
            default:
                throw ScoreError.invalid("Each sketch location needs either a spot ID or a start and end bar.")
            }
        }
        ranges.sort { $0.lowerBound < $1.lowerBound }
        for (left, right) in zip(ranges, ranges.dropFirst()) where left.overlaps(right) {
            throw ScoreError.invalid("Sketch intent bar ranges cannot overlap.")
        }
    }
}

extension Score {
    var sketchSpotSpans: [String: Bool] {
        var spans: [String: Bool] = [:]
        for spot in spots { spans[spot.id] = spot.end(in: self) != nil }
        return spans
    }
}
