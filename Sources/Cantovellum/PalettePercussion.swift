import Combine
import Orchestra
import ScoreCore
import SwiftUI

extension PalettePart {
    func replacingInstrument(with preset: SoundPreset) throws -> PalettePart {
        var next = self
        if let percussion {
            next.percussion = try preset.remapPercussion(percussion)
        }
        next.instrumentID = preset.id
        next.snapshot = nil
        return next
    }
}

@MainActor
struct PalettePercussionDraft: Identifiable {
    private struct Move {
        let hit: PercussionHit
        let index: Int
        let destination: String
        let previous: PalettePart?
    }

    let id = UUID()
    let original: InstrumentPalette
    let sound: SoundPreset
    let catalog: [PercussionHit]
    let adding: Bool
    let forScore: Bool
    let source: PalettePart
    private(set) var parts: [PalettePart]
    private(set) var hits: [PercussionHit]
    private(set) var separate: Bool
    private(set) var name: String
    private var renamed = false
    private var moves: [Move] = []

    init(palette: InstrumentPalette, sound: SoundPreset, row: PalettePart? = nil, forScore: Bool = false) {
        self.original = palette
        self.sound = sound
        self.forScore = forScore
        catalog = sound.percussionHits
        adding = row == nil
        let name = row?.name ?? Workspace.availablePartName("Percussion", in: palette.parts.map(\.name))
        self.name = name
        source = row ?? PalettePart(name: name, instrumentID: sound.id, snapshot: forScore ? sound : nil)
        parts = palette.parts
        if adding { parts.append(source) }
        hits = row?.percussion ?? []
        separate = row == nil
    }

    var splitting: Bool { separate && hits.count > 1 }
    var canShare: Bool { hits.count <= PercussionHit.positionRange.count }
    var hasMoves: Bool { !moves.isEmpty }
    var movingLast: Bool { hasMoves && hits.isEmpty }
    var canUseWholeKit: Bool { source.percussion != nil && !hasMoves }
    var canRemove: Bool { hits.count > 1 || (source.percussion == nil && !hasMoves) }
    var canApply: Bool {
        movingLast || splitting || (!hits.isEmpty && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var action: String {
        if splitting { return "\(adding ? "Add" : "Split into") \(hits.count) Staves" }
        return adding ? "Add Staff" : "Apply Changes"
    }

    var moveMessage: String? {
        guard let move = moves.last, let i = parts.firstIndex(where: { $0.id == move.destination }) else { return nil }
        let destination = parts[i].name
        let message = move.previous == nil ? "\(move.hit.name) → new staff, Part \(i + 1)" :
            "\(move.hit.name) → Part \(i + 1) · \(destination)"
        return movingLast ? "\(message). Applying removes the empty staff “\(name)”." : message
    }

    var previewHits: [PercussionHit] {
        guard movingLast, let id = moves.last?.destination else { return hits }
        return parts.first { $0.id == id }?.percussion ?? []
    }

    mutating func rename(_ text: String) {
        name = text
        renamed = true
    }

    mutating func setSeparate(_ enabled: Bool) throws {
        if !enabled { hits = try PercussionHit.placing(hits) }
        separate = enabled
    }

    func moved(_ id: String) -> Bool { moves.contains { $0.hit.id == id } }

    mutating func toggle(_ hit: PercussionHit) throws {
        if let index = hits.firstIndex(where: { $0.id == hit.id }) {
            guard canRemove else { throw ScoreError.invalid("Keep one hit or remove the staff from the palette.") }
            hits.remove(at: index)
        } else {
            guard !moved(hit.id), !movingLast, catalog.contains(hit) else {
                throw ScoreError.invalid("Undo the move before adding this hit again.")
            }
            let next = hits + [hit]
            if !separate && next.count > PercussionHit.positionRange.count {
                throw ScoreError.invalid("This staff is full. Choose Separate Staves to add more hits.")
            }
            hits = separate ? next : try PercussionHit.placing(next)
        }
        updateSuggestedName()
    }

    private mutating func updateSuggestedName() {
        guard adding, !renamed, !movingLast else { return }
        let label = hits.count == 1 ? hits[0].name : "Percussion"
        name = Workspace.availablePartName(label, in: parts.filter { $0.id != source.id }.map(\.name))
    }

    mutating func setHead(_ head: PercussionHead, for id: String) {
        guard let i = hits.firstIndex(where: { $0.id == id }) else { return }
        hits[i].head = head
    }

    mutating func setPosition(_ position: Int, for id: String, swapping other: String? = nil) throws {
        guard let i = hits.firstIndex(where: { $0.id == id }), PercussionHit.positionRange.contains(position) else {
            throw ScoreError.invalid("Choose a valid staff position.")
        }
        if let j = hits.firstIndex(where: { $0.position == position && $0.id != id }) {
            guard hits[j].id == other else { throw ScoreError.invalid("\(hits[j].name) occupies this position.") }
            hits[j].position = hits[i].position
        }
        hits[i].position = position
    }

    mutating func move(_ id: String, to destination: String?) throws {
        guard let i = parts.firstIndex(where: { $0.id == source.id }),
              let j = hits.firstIndex(where: { $0.id == id }) else { throw ScoreError.invalid("Reopen the staff.") }
        let hit = hits[j]
        if let destination {
            guard let target = parts.firstIndex(where: { $0.id == destination }), target != i,
                  parts[target].percussion != nil else { throw ScoreError.invalid("Choose another percussion staff.") }
            let previous = parts[target]
            var single = source
            single.percussion = [hit]
            parts[target] = try previous.combiningPercussion(single)
            moves.append(Move(hit: hit, index: j, destination: destination, previous: previous))
        } else {
            guard hits.count > 1 else { throw ScoreError.invalid("\(hit.name) already has its own staff.") }
            var row = source
            row.id = UUID().uuidString
            row.name = Workspace.availablePartName(hit.name, in: parts.map { $0.id == source.id ? name : $0.name })
            row.percussion = [hit]
            parts.insert(row, at: i + 1)
            moves.append(Move(hit: hit, index: j, destination: row.id, previous: nil))
        }
        hits.remove(at: j)
        updateSuggestedName()
    }

    mutating func undoMove() throws {
        guard let move = moves.last, let i = parts.firstIndex(where: { $0.id == move.destination }) else { return }
        var next = hits
        next.insert(move.hit, at: min(move.index, hits.count))
        hits = separate ? next : try PercussionHit.placing(next)
        if let previous = move.previous { parts[i] = previous }
        else { parts.remove(at: i) }
        moves.removeLast()
        updateSuggestedName()
    }

    func result(for current: InstrumentPalette, library: SoundLibrary, wholeKit: Bool = false) throws
        -> (palette: InstrumentPalette, focus: String) {
        guard current == original, let index = parts.firstIndex(where: { $0.id == source.id }),
              try library.resolve(source) == sound else {
            throw ScoreError.invalid("The palette or instrument changed. Reopen the staff to review its hits.")
        }
        var next = current
        var row = source
        row.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        row.percussion = hits
        var result = parts
        var focus = moves.last?.destination ?? row.id
        if wholeKit {
            guard canUseWholeKit else { throw ScoreError.invalid("Undo staged moves before using the whole kit.") }
            if row.name.isEmpty { row.name = source.name }
            row.percussion = nil
            result[index] = row
        } else if movingLast {
            result.remove(at: index)
        } else if splitting {
            focus = row.id
            var rows = try row.splitPercussion()
            var names = parts.filter { $0.id != row.id }.map(\.name)
            for i in rows.indices {
                rows[i].name = Workspace.availablePartName(rows[i].name, in: names)
                names.append(rows[i].name)
            }
            result.replaceSubrange(index...index, with: rows)
        } else {
            guard canApply else { throw ScoreError.invalid("Choose at least one hit and name this staff.") }
            result[index] = row
        }
        for part in result where part.instrumentID == source.instrumentID && part.snapshot == source.snapshot {
            if let hits = part.percussion { try sound.validatePercussion(hits) }
        }
        next.parts = result
        return (next, focus)
    }
}

@MainActor
final class PercussionAudition: ObservableObject {
    private let keyboard = KeyboardPreview()
    private let previewID = UUID().uuidString
    @Published private(set) var problem = ""
    @Published private(set) var isLoading = false

    init() {
        keyboard.$isLoading.assign(to: &$isLoading)
        keyboard.$errorMessage.compactMap { $0 }.assign(to: &$problem)
    }

    func play(_ hit: PercussionHit, on sound: SoundPreset, in workspace: Workspace) {
        guard !workspace.isLoading, !workspace.isPlaying else { return }
        problem = ""
        do {
            let fallback = sound.unavailable || sound.instrument?.bypass == true
            let source = fallback ? SoundPreset.drumKit : sound
            let pitch = fallback ? hit.fallback : hit.pitch
            var track = Track(id: previewID, name: source.name, program: source.program)
            if !fallback { try source.validatePercussion([hit]) }
            guard workspace.sounds.approve(source, for: track, review: workspace.reviewPlugins) else { return }
            try track.applySound(source)
            if !fallback { track.percussion = [hit] }
            let playback = track.percussionPlaybackSound
            track.percussion = nil
            keyboard.press(pitch, sound: playback, on: track, articulation: .normal)
            keyboard.release(pitch)
        } catch { problem = error.localizedDescription }
    }

    func stop() {
        keyboard.stop()
        problem = ""
    }
}
