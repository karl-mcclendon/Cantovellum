import AppKit
import ScoreCore
import SwiftUI
import XCTest
@testable import Cantovellum

final class AuxMixerTests: XCTestCase {
    func testSendDialTracksRelativeMotionAndChangesPrecisionWithoutJumping() {
        var drag = DialDrag(value: 0.1, scale: .send)
        drag.update(translationY: 0, fine: false)
        XCTAssertEqual(drag.value, 0.1)
        drag.update(translationY: -30, fine: false)
        XCTAssertEqual(20 * log10(drag.value), -10, accuracy: 1e-9)
        drag.update(translationY: -30, fine: true)
        XCTAssertEqual(20 * log10(drag.value), -10, accuracy: 1e-9)
        drag.update(translationY: -27, fine: true)
        XCTAssertEqual(20 * log10(drag.value), -10.1, accuracy: 1e-9)
    }

    func testSendDialClampsAtSilenceAndUnityAndReversesImmediately() {
        var drag = DialDrag(value: 0.16, scale: .send)
        drag.update(translationY: 300, fine: false)
        XCTAssertEqual(drag.value, 0)
        drag.update(translationY: 297, fine: false)
        XCTAssertEqual(20 * log10(drag.value), -59, accuracy: 1e-9)
        drag.update(translationY: -300, fine: false)
        XCTAssertEqual(drag.value, 1)
        drag.update(translationY: -297, fine: false)
        XCTAssertEqual(20 * log10(drag.value), -1, accuracy: 1e-9)
    }

    func testPanDialCentersAndAccumulatesFineMotion() {
        let pan = DialScale.pan
        XCTAssertEqual(pan.position(for: -100), 0)
        XCTAssertEqual(pan.position(for: 0), 0.5)
        XCTAssertEqual(pan.position(for: 100), 1)
        var drag = DialDrag(value: -25, scale: pan)
        drag.update(translationY: -25, fine: false)
        XCTAssertEqual(drag.value, 0)
        for y in 26...35 { drag.update(translationY: -CGFloat(y), fine: true) }
        XCTAssertEqual(drag.value, 1)
        drag.update(translationY: -335, fine: false)
        XCTAssertEqual(drag.value, 100)
        drag.update(translationY: 20, fine: false)
        XCTAssertEqual(drag.value, -100)
    }

    func testRoomDialsUseLinearTimeAndLogarithmicCutoffs() {
        let scales: [DialScale] = [.linear(0...250), .linear(25...200), .logarithmic(20...2000),
                                   .logarithmic(2000...20000)]
        for scale in scales {
            XCTAssertEqual(scale.value(at: -1), scale.range.lowerBound)
            XCTAssertEqual(scale.value(at: 2), scale.range.upperBound)
            XCTAssertEqual(scale.stepped(scale.range.lowerBound, up: false), scale.range.lowerBound)
            XCTAssertEqual(scale.stepped(scale.range.upperBound, up: true), scale.range.upperBound)
        }
        XCTAssertEqual(scales.map { $0.value(at: 0.5) }, [125, 113, 200, 6325])
        for (scale, initial) in zip(scales, [25.0, 100, 100, 8000]) {
            XCTAssertEqual(scale.value(at: scale.position(for: initial)), initial)
        }
    }

    @MainActor
    func testMixerKeepsPanAndSendsAfterEditingRoomInCompactWindows() async throws {
        _ = NSApplication.shared
        let w = Workspace(score: Score(tracks: [Track(), Track(name: "Flute", program: 73)]))
        w.panel = .mixer
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 619, height: 580),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let mixer = NSHostingView(rootView: MixerView().environmentObject(w))
        window.contentView = mixer
        mixer.layoutSubtreeIfNeeded()
        func enter(_ text: String, in field: NSTextField) {
            field.stringValue = text
            field.delegate?.controlTextDidEndEditing?(Notification(name: NSControl.textDidEndEditingNotification, object: field))
        }
        XCTAssertNil(field("Send Piano to Stage", in: mixer))
        let volume = try XCTUnwrap(field("Volume of Piano in decibels", in: mixer))
        enter("84%", in: volume)
        XCTAssertEqual(w.score.tracks[0].volume, 0.84)
        let level = try XCTUnwrap(field("Send Piano to Symphonic Hall", in: mixer))
        let firstWidth = (mixer.bounds.width - MixerLayout.returnWidth) / 4
        XCTAssertLessThanOrEqual(level.convert(level.bounds, to: mixer).maxX, firstWidth)
        enter("-20 dB", in: level)
        XCTAssertEqual(w.score.tracks[0].send(to: "hall"), 0.1, accuracy: 0.00001)
        let stripPan = try XCTUnwrap(field("Pan of Piano", in: mixer))
        enter("R 40", in: stripPan)
        XCTAssertEqual(w.score.tracks[0].pan, 0.4)
        enter("−35", in: stripPan)
        XCTAssertEqual(w.score.tracks[0].pan, -0.35)
        XCTAssertNil(field("Aux name", in: mixer))
        let room = NSHostingView(rootView: RoomEditor(id: "hall").environmentObject(w))
        window.contentView = room
        room.layoutSubtreeIfNeeded()
        let name = try XCTUnwrap(field("Aux name", in: room))
        let delay = try XCTUnwrap(field("Symphonic Hall Pre-delay", in: room))
        enter("21 ms", in: delay)
        XCTAssertEqual(w.score.auxes[0].preDelay, 21)
        enter("125%", in: try XCTUnwrap(field("Symphonic Hall Decay", in: room)))
        enter("180 Hz", in: try XCTUnwrap(field("Symphonic Hall Low cut", in: room)))
        enter("12500 Hz", in: try XCTUnwrap(field("Symphonic Hall High cut", in: room)))
        XCTAssertEqual(w.score.auxes[0].decay, 1.25)
        XCTAssertEqual(w.score.auxes[0].lowCut, 180)
        XCTAssertEqual(w.score.auxes[0].highCut, 12500)
        enter("Room", in: name)
        XCTAssertEqual(w.score.auxes[0].name, "Room")
        window.contentView = mixer
        mixer.layoutSubtreeIfNeeded()
        let pan = try XCTUnwrap(field("Pan of Piano", in: mixer))
        XCTAssertEqual(pan.stringValue, "L 35")
        enter("40", in: pan)
        XCTAssertEqual(w.score.tracks[0].pan, 0.4)
        w.undo()
        XCTAssertEqual(w.score.tracks[0].pan, -0.35)
        let sends = NSHostingView(rootView: ChannelSends(track: w.score.tracks[0]).environmentObject(w))
        window.contentView = sends
        sends.layoutSubtreeIfNeeded()
        let send = try XCTUnwrap(field("Send Piano to Room", in: sends))
        XCTAssertEqual(send.stringValue, "-20.0 dB")
        enter("-inf", in: send)
        XCTAssertEqual(w.score.tracks[0].send(to: "hall"), 0)
        XCTAssertEqual(w.score.tracks[1].send(to: "hall"), 0.2)
    }

    @MainActor
    private func field(_ label: String, in parent: NSView) -> NSTextField? {
        if let field = parent as? NSTextField, field.accessibilityLabel() == label { return field }
        for child in parent.subviews {
            if let match = field(label, in: child) { return match }
        }
        return nil
    }

    @MainActor
    func testPinnedReturnSurvivesModeChangesAndTracksScoreEditsByIdentity() throws {
        let w = Workspace(score: Score(tracks: [Track()], auxes: [.hall, .stage]))
        w.panel = .mixer
        XCTAssertEqual(w.mixerAuxIndex, 0)
        w.mixerAuxID = "stage"
        w.panel = .score
        w.panel = .mixer
        XCTAssertEqual(w.mixerAuxIndex, 1)
        XCTAssertNil(w.undoName)
        w.moveAux("stage", by: -1)
        XCTAssertEqual(w.mixerAuxIndex, 0)
        w.undo()
        XCTAssertEqual(w.mixerAuxIndex, 1)
        w.removeAux("stage")
        XCTAssertEqual(w.mixerAuxIndex, 0)
        w.removeAux("hall")
        XCTAssertNil(w.mixerAuxIndex)
        w.addAux()
        XCTAssertEqual(w.mixerAuxIndex, 0)
        w.addAux()
        XCTAssertEqual(w.mixerAuxIndex, 1)
    }

    func testFindPartByNameInstrumentOrOriginalNumber() {
        let part = MixerPart(index: 2, track: Track(name: "Soloist", program: 73))
        XCTAssertEqual(part.family, .winds)
        for query in ["Solo", "  soloist ", "flute", "3", "03"] { XCTAssertTrue(part.matches(query)) }
        for query in ["viola", "2", "13"] { XCTAssertFalse(part.matches(query)) }
    }

    @MainActor
    func testSendPreviewDoesNotCreateUndoHistoryAndAdjustmentsFollowReturnIdentity() async throws {
        let original = Score(tracks: [Track(id: "hall"), Track()], auxes: [.stage, .hall])
        let w = Workspace(score: original)
        let send = MixLevel.send("hall", "stage")
        for value in [0.3, 0.4, 0.5] { w.adjust(send, to: value, preview: true) }
        XCTAssertNil(w.undoName)
        XCTAssertEqual(w.score, original)
        w.adjust(send, to: 0.5)
        XCTAssertEqual(w.score.tracks[0].send(to: "stage"), 0.5)
        XCTAssertEqual(w.score.tracks[1], original.tracks[1])
        w.undo()
        XCTAssertEqual(w.score, original)
        XCTAssertNil(w.undoName)
        w.redo()
        w.adjust(.volume("hall"), to: 0.3)
        w.adjust(.gain("hall"), to: 1.5)
        w.editAux("hall", "Rename Aux") { $0.name = "Main Hall" }
        w.moveAux("hall", by: -1)
        XCTAssertEqual(w.score.auxes[0].name, "Main Hall")
        XCTAssertEqual(w.score.auxes[0].volume, 1.5)
        XCTAssertEqual(w.score.tracks[0].volume, 0.3)
        XCTAssertEqual(w.score.tracks[0].send(to: "stage"), 0.5)
        let beforeRemoval = w.score
        w.removeAux("stage")
        XCTAssertTrue(w.score.tracks.allSatisfy { $0.send(to: "stage") == 0 })
        XCTAssertEqual(w.score.auxes.map(\.id), ["hall"])
        w.undo()
        XCTAssertEqual(w.score, beforeRemoval)
    }

    @MainActor
    func testEffectOnlyReturnStartsSilentAndHasIndependentInserts() async throws {
        let w = Workspace(score: Score(tracks: [Track(id: "hall")]))
        let effect = Plugin(type: "aufx", subtype: "Test", manufacturer: "Fake", name: "Echo", bypass: true)
        w.editPluginTrack(AuxChannel.hall.effectTrackID, "Add Effect") { $0.effects.append(effect) }
        XCTAssertEqual(w.score.auxes[0].effects, [effect])
        XCTAssertTrue(w.score.tracks[0].effects.isEmpty)
        w.addAux()
        let aux = try XCTUnwrap(w.score.auxes.last)
        XCTAssertNil(aux.space)
        XCTAssertEqual(w.score.tracks[0].send(to: aux.id), 0)
        w.editPluginTrack(aux.effectTrackID, "Add Effect") { $0.effects.append(effect) }
        w.changePlugins(on: aux.effectTrackID, "Remove Effect") { $0.effects.removeAll() }
        XCTAssertEqual(w.score.auxes.last?.effects, [])
        XCTAssertEqual(w.score.auxes[0].effects, [effect])
        w.undo()
        XCTAssertEqual(w.score.auxes.last?.effects, [effect])
        for _ in 0...AuxChannel.limit { w.addAux() }
        XCTAssertEqual(w.score.auxes.count, AuxChannel.limit)
        XCTAssertEqual(Set(w.score.auxes.map(\.name)).count, AuxChannel.limit)
    }

    func testPluginReviewDistinguishesReturnsFromPartsAndIgnoresReordering() throws {
        let effect = Plugin(type: "aufx", subtype: "Test", manufacturer: "Fake", name: "Filter")
        let original = Score(tracks: [Track(id: "stage", effects: [effect])], auxes: [.stage, .hall])
        var changed = original
        changed.auxes[0].effects = [effect]
        let review = try XCTUnwrap(PluginReview(changed, comparingTo: original, url: nil))
        XCTAssertEqual(review.assignments.count, 1)
        XCTAssertTrue(review.assignments[0].description(installed: [effect]).contains("Aux 1"))
        var reordered = changed
        reordered.auxes.reverse()
        XCTAssertNil(PluginReview(reordered, comparingTo: changed, url: nil))
        reordered.auxes[1].effects[0].state = Data([1])
        let updated = try XCTUnwrap(PluginReview(reordered, comparingTo: changed, url: nil))
        XCTAssertEqual(updated.assignments.first?.previous, effect)
        XCTAssertEqual(updated.assignments.first?.track, 2)
    }

    @MainActor
    func testDecibelInputsRespectSendAndReturnLimits() async throws {
        XCTAssertEqual(DecibelField.parse("0%", limit: 1), 0)
        XCTAssertEqual(DecibelField.parse("100 %", limit: 1), 1)
        XCTAssertEqual(DecibelField.parse("125%", limit: 2), 1.25)
        XCTAssertNil(DecibelField.parse("101%", limit: 1))
        XCTAssertNil(DecibelField.parse("-1%", limit: 1))
        XCTAssertNil(DecibelField.parse("NaN%", limit: 1))
        XCTAssertEqual(DecibelField.parse("−∞ dB", limit: 1), 0)
        XCTAssertEqual(DecibelField.parse("-inf", limit: 1), 0)
        XCTAssertEqual(try XCTUnwrap(DecibelField.parse("-20 dB", limit: 1)), 0.1, accuracy: 0.00001)
        XCTAssertEqual(DecibelField.display(0.1), "-20.0 dB")
        XCTAssertNil(DecibelField.parse("6", limit: 1))
        XCTAssertGreaterThan(try XCTUnwrap(DecibelField.parse("6 dB", limit: 2)), 1.99)
        XCTAssertNil(DecibelField.parse("6.1", limit: 2))
        XCTAssertNil(DecibelField.parse("nan", limit: 2))
    }
}
