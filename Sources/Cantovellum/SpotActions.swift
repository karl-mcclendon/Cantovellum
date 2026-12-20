import AppKit
import ScoreCore

extension Spot {
    func elapsed(in score: Score) -> Double {
        seconds ?? score.seconds(at: tick)
    }

    func exceedsScore(_ score: Score) -> Bool {
        guard let last = endSeconds ?? seconds else { return false }
        return last > score.seconds(at: score.lengthTicks)
    }

    func moved(to target: Int, in score: Score) -> Spot {
        var moved = self
        let tick = min(score.lengthTicks, max(0, target))
        if let seconds {
            let start = score.seconds(at: tick)
            moved.seconds = start
            moved.endSeconds = endSeconds.map { start + ($0 - seconds) }
            moved.tick = tick
            moved.endTick = moved.end(in: score)
        } else {
            let duration = endTick.map { $0 - self.tick }
            moved.tick = min(tick, score.lengthTicks - (duration ?? 0))
            moved.endTick = duration.map { moved.tick + $0 }
        }
        return moved
    }
}

extension Score {
    var spotsByTime: [Spot] {
        spots.sorted { $0.elapsed(in: self) < $1.elapsed(in: self) }
    }
}

extension Workspace {
    var selectedSpot: Spot? {
        if let spotID, let spot = score.spots.first(where: { $0.id == spotID }) { return spot }
        return orderedSpots.first
    }

    func selectSpot(_ id: String) {
        guard spotID != id, score.spots.contains(where: { $0.id == id }) else { return }
        if isPreviewing && !comparingRevision { stopPreview() }
        endTextEdit()
        pendingSpotFocus = nil
        spotID = id
    }

    func finishSpotEditing() {
        if let window = NSApp?.keyWindow as? EditorWindow, window.workspace === self, window.isEditingText {
            _ = window.makeFirstResponder(nil)
        }
        endTextEdit()
    }

    func openSpot(_ id: String) {
        guard let spot = score.spots.first(where: { $0.id == id }) else { return }
        finishSpotEditing()
        stopPreview()
        pendingSpotFocus = nil
        panel = .spotting
        spotID = id
        spotRevealID = UUID()
        guard spot.elapsed(in: score) <= score.seconds(at: score.lengthTicks) else { return }
        let tick = spot.start(in: score)
        entryTick = tick
        seek(to: tick)
    }

    func navigateSpot(by direction: Int) {
        let spots = orderedSpots
        guard spots.count > 1 else { return }
        let index = spots.firstIndex { $0.id == spotID } ?? 0
        let next = index + direction
        guard spots.indices.contains(next) else { return }
        finishSpotEditing()
        selectSpot(spots[next].id)
        spotRevealID = UUID()
    }

    func focusSpotDirection() {
        guard let spot = selectedSpot else { return }
        pendingSpotFocus = spot.id
        spotRevealID = UUID()
    }

    var spotPosition: (tick: Int, seconds: Double?) {
        let source = transportScore
        guard source.id == score.id else { return (returnPosition, nil) }
        guard source.tempo != score.tempo || playhead > score.lengthTicks else { return (playhead, nil) }
        let elapsed = source.seconds(at: playhead)
        return (score.tick(at: elapsed), elapsed)
    }

    func addSpotAtPlayhead() {
        let position = spotPosition
        let spot = Spot(name: "", tick: position.tick, seconds: position.seconds)
        edit("Add Spot") { $0.spots.append(spot) }
        guard score.spots.last?.id == spot.id else { return }
        panel = .spotting
        pendingSpotFocus = spot.id
        spotID = spot.id
        spotRevealID = UUID()
    }

    func editSpotText(_ id: String, field: WritableKeyPath<Spot, String>, text: String) {
        guard let index = score.spots.firstIndex(where: { $0.id == id }) else { return }
        let title = field == \.name ? "Rename Spot" : "Edit Spot Text"
        editText(title, key: "\(title)-\(id)") { $0.spots[index][keyPath: field] = text }
    }

    func editSpot(_ id: String, _ label: String, change: (inout Spot) -> Void) {
        guard let index = score.spots.firstIndex(where: { $0.id == id }) else { return }
        edit(label) { change(&$0.spots[index]) }
    }

    func moveSpot(_ id: String, to tick: Int) {
        guard let current = score.spots.first(where: { $0.id == id }) else { return }
        let moved = current.moved(to: tick, in: score)
        guard moved.tick == tick else {
            showNotice("Move the playhead earlier or shorten the spot to fit this range.")
            return
        }
        editSpot(id, "Move Spot") { $0 = moved }
        spotID = id
        if panel == .spotting { spotRevealID = UUID() }
    }

    func setSpotTiming(_ updated: Spot) {
        guard let index = score.spots.firstIndex(where: { $0.id == updated.id }) else { return }
        let reveal = !isPlaying && !isLoading && !isPreviewing
        edit("Change Spot Timing", recordPosition: reveal) { score in
            score.spots[index].tick = updated.tick
            score.spots[index].endTick = updated.endTick
            score.spots[index].seconds = updated.seconds
            score.spots[index].endSeconds = updated.endSeconds
        }
        spotID = updated.id
        if reveal { openSpot(updated.id) }
        else { spotRevealID = UUID() }
    }

    func requestSpotDeletion(_ id: String) {
        guard let spot = score.spots.first(where: { $0.id == id }) else { return }
        let count = score.motifs.filter { sketch in
            sketch.intent?.locations.contains { $0.spotID == id } == true
        }.count
        if count > 0 {
            let before = score
            guard confirmSpotDirectionsRemoval(spot, count) else { return }
            guard score == before else {
                showNotice("The score changed. Review the spot before deleting.")
                return
            }
        }
        removeSpot(id)
    }

    func removeSpot(_ id: String) {
        let spots = orderedSpots
        guard let index = spots.firstIndex(where: { $0.id == id }) else { return }
        let selected = selectedSpot?.id == id
        edit("Delete Spot") { $0.removeSpot(id) }
        if selected {
            spotID = spots.dropFirst(index + 1).first?.id ?? spots.prefix(index).last?.id
            spotRevealID = UUID()
        }
    }
}
