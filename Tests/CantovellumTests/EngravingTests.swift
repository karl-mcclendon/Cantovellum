import AppKit
import ScoreCore
import XCTest
@testable import Cantovellum

private final class ToolTipCanvas: StaffCanvas {
    let owners = NSHashTable<AnyObject>(options: [.weakMemory, .objectPointerPersonality])

    override func addToolTip(_ rect: NSRect, owner: Any, userData data: UnsafeMutableRawPointer?) -> NSView.ToolTipTag {
        owners.add(owner as AnyObject)
        return super.addToolTip(rect, owner: owner, userData: data)
    }
}

final class EngravingTests: XCTestCase {
    @MainActor
    func testStaffToolTipOwnersSurviveCursorResetAndAutorelease() async {
        _ = NSApplication.shared
        let note = Note(pitch: 60, start: 0, duration: 480)
        let workspace = Workspace(score: Score(bars: 2, tracks: [Track(notes: [note])]),
                                  sounds: SoundStore { SoundLibrary() })
        let canvas = ToolTipCanvas(workspace)
        canvas.frame = NSRect(x: 0, y: 0, width: 800, height: 320)
        let controls: Set<String> = ["Add part", "Remove selected part…", "Mute", "Solo", "Part actions", "Configure sound"]
        for selected in [false, true, false] {
            workspace.selectedNoteIDs = selected ? [note.id] : []
            canvas.owners.removeAllObjects()
            autoreleasepool {
                canvas.discardCursorRects()
                canvas.resetCursorRects()
            }
            let labels = Set(canvas.owners.allObjects.compactMap { $0 as? String })
            XCTAssertEqual(labels, selected ? controls.union(["Drag to change duration"]) : controls)
        }
    }

    @MainActor private func draw(_ canvas: StaffCanvas) throws {
        canvas.frame = NSRect(x: 0, y: 0, width: 800, height: 320)
        let context = try XCTUnwrap(CGContext(data: nil, width: 800, height: 320, bitsPerComponent: 8,
                                              bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        canvas.draw(canvas.bounds)
    }

    @MainActor
    func testMarkTargetsOpenWrittenRowsOnlyInSelect() async throws {
        _ = NSApplication.shared
        var note = Note(pitch: 74, start: 240, duration: 240)
        note.marks = [.accent, .staccato]
        let part = Track(name: "Bob", program: 73, notes: [note])
        let workspace = Workspace(score: Score(bars: 2, tracks: [part]))
        let canvas = StaffCanvas(workspace)
        try draw(canvas)
        let marks = try XCTUnwrap(canvas.markTargets[0])
        XCTAssertEqual(marks.map(\.mark), [.staccato, .accent])
        let head = try XCTUnwrap(canvas.targets[0]?.first)
        XCTAssertFalse(canvas.openArticulation(at: head.anchor, row: 0))
        for mark in marks {
            let point = CGPoint(x: mark.rect.midX, y: mark.rect.midY)
            workspace.tool = .pencil
            XCTAssertFalse(canvas.openArticulation(at: point, row: 0))
            XCTAssertNil(workspace.soundEditor)
            workspace.tool = .pointer
            XCTAssertTrue(canvas.openArticulation(at: point, row: 0))
            XCTAssertEqual(workspace.soundEditor?.track.id, part.id)
            XCTAssertEqual(workspace.soundEditor?.mark, mark.mark)
            XCTAssertEqual(workspace.selectedNoteIDs, [note.id])
            workspace.soundEditor = nil
        }
        XCTAssertFalse(workspace.isDirty)
    }

    @MainActor
    func testAccessibleHeadsSelectWithoutEditing() async throws {
        _ = NSApplication.shared
        let dFlat = Note(pitch: 61, start: 240, duration: 720, articulation: .accent, spelling: "Db4")
        let g = Note(pitch: 67, start: 240, duration: 720)
        let e = Note(pitch: 64, start: 1680, duration: 240)
        let part = Track(name: "Bob", program: 73, notes: [e, g, dFlat])
        let score = Score(numerator: 6, denominator: 8, bars: 2, tracks: [part])
        let workspace = Workspace(score: score)
        let canvas = StaffCanvas(workspace)
        try draw(canvas)
        let children = try XCTUnwrap(canvas.accessibilityChildren() as? [NSAccessibilityElement])
        XCTAssertEqual(children.count, 3)
        let first = try XCTUnwrap(children.first)
        XCTAssertTrue(first.accessibilityPerformPress())
        XCTAssertEqual(workspace.selectedNoteIDs, [dFlat.id])
        let label = try XCTUnwrap(canvas.accessibilityValue() as? String)
        for expected in ["Selected", "Bob", "Bar 1", "beat 2", "D flat 4", "Dotted quarter", "accent"] {
            XCTAssertTrue(label.contains(expected), label)
        }
        canvas.navigateNote(forward: true)
        XCTAssertEqual(workspace.selectedNoteIDs, [g.id])
        canvas.navigateNote(forward: true)
        XCTAssertEqual(workspace.selectedNoteIDs, [e.id])
        XCTAssertTrue((canvas.accessibilityValue() as? String)?.contains("Bar 2, beat 2") == true)
        canvas.navigateNote(forward: false)
        XCTAssertEqual(workspace.selectedNoteIDs, [g.id])
        XCTAssertEqual(workspace.score, score)
        XCTAssertNil(workspace.undoName)
    }

    func testWrittenPitchAndLengthOnAnOffbeat() throws {
        var note = Note(pitch: 65, start: 1680, duration: 720, spelling: "F4")
        note.marks = [.accent, .staccato]
        let sustain = Note(pitch: 66, start: 2640, duration: 480)
        let score = Score(numerator: 6, denominator: 8, key: 2, bars: 4, tracks: [Track(notes: [note, sustain])])
        let layout = EngravingLayout(score: score, zoom: 1)
        let row = try XCTUnwrap(layout.rows.first)
        let columns = try XCTUnwrap(row.measures[1]?.columns)
        XCTAssertEqual(columns.map(\.tick), [1680, 2640])
        XCTAssertEqual(columns.first?.marks, [.accent, .staccato])
        let first = try XCTUnwrap(columns.first?.heads.first)
        XCTAssertEqual(first.accidental, 0)
        XCTAssertEqual(first.value.power, 2)
        XCTAssertEqual(first.value.dots, 1)
        XCTAssertFalse(first.tied)
        XCTAssertEqual(columns.last?.heads.first?.accidental, 1)
        XCTAssertEqual(columns.last?.heads.first?.tied, true)
        let continuation = try XCTUnwrap(row.measures[2]?.columns.first?.heads.first)
        XCTAssertEqual(continuation.note.id, sustain.id)
        XCTAssertFalse(continuation.first)
        XCTAssertFalse(continuation.tied)
    }

    func testExplicitSlurAndTieRemainDistinctAcrossBars() throws {
        let notes = [
            Note(pitch: 61, start: 960, duration: 240, spelling: "Db4", slurStart: true, direction: .pizzicato),
            Note(pitch: 64, start: 1200, duration: 240, tieToNext: true),
            Note(pitch: 64, start: 1440, duration: 240),
            Note(pitch: 66, start: 1680, duration: 240, slurEnd: true, direction: .arco)
        ]
        let score = Score(numerator: 6, denominator: 8, bars: 2, tracks: [Track(notes: notes)])
        let row = try XCTUnwrap(EngravingLayout(score: score, zoom: 1).rows.first)
        let opening = try XCTUnwrap(row.measures[0]?.columns.first)
        XCTAssertEqual(opening.low, 29)
        XCTAssertEqual(opening.heads.first?.accidental, -1)
        XCTAssertEqual(opening.direction, .pizzicato)
        XCTAssertEqual(row.measures[1]?.columns.last?.direction, .arco)
        XCTAssertEqual(row.slurs.count, 1)
        XCTAssertEqual(row.slurs.first?.first, 960)
        XCTAssertEqual(row.slurs.first?.last, 1680)
        XCTAssertEqual(row.measures[0]?.columns.last?.heads.first?.tied, true)
        XCTAssertEqual(row.measures[1]?.columns.first?.heads.first?.tied, false)
    }

    @MainActor
    func testControlsRestOnsetsAndDisplacedHeadsAtCompactZoom() async throws {
        _ = NSApplication.shared
        let notes = [Note(pitch: 60, start: 720, duration: 240), Note(pitch: 62, start: 720, duration: 240)]
        let score = Score(numerator: 6, denominator: 8, bars: 3, tracks: [Track(notes: notes)])
        let workspace = Workspace(score: score)
        workspace.zoom = 0.5
        let canvas = StaffCanvas(workspace)
        try draw(canvas)
        let row = try XCTUnwrap(canvas.staff.rows.first)
        let controls = [canvas.moreButton(row: row), canvas.soundButton(row: row),
                        canvas.button(row: row, slot: 0), canvas.button(row: row, slot: 1)]
        for (index, rect) in controls.enumerated() {
            XCTAssertGreaterThanOrEqual(rect.minY, row.top)
            XCTAssertLessThanOrEqual(rect.maxY, row.bottom)
            XCTAssertLessThan(rect.maxX, canvas.grid.labelWidth)
            for other in controls.dropFirst(index + 1) { XCTAssertFalse(rect.intersects(other)) }
        }
        XCTAssertFalse(canvas.minusButton.intersects(canvas.plusButton))
        let targets = try XCTUnwrap(canvas.targets[0])
        XCTAssertEqual(targets.count, 2)
        XCTAssertEqual(Set(targets.map(\.anchor.x)).count, 2)
        XCTAssertEqual(Set(targets.map(\.tick)), [720])
        let rests = try XCTUnwrap(canvas.restTargets[0])
        let center = canvas.grid.barX(1) + canvas.grid.width(1) / 2
        let y = row.center - canvas.grid.space * 0.75
        XCTAssertEqual(rests.first { $0.rect.contains(.init(x: center, y: y)) }?.tick, 1440)
        XCTAssertTrue(rests.contains { $0.tick == 0 })
        XCTAssertTrue(rests.contains { $0.tick == 960 })
    }
}
