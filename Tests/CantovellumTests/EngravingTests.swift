import AppKit
import ScoreCore
import XCTest
@testable import Cantovellum
@testable import Orchestra

private final class ToolTipCanvas: StaffCanvas {
    let owners = NSHashTable<AnyObject>(options: [.weakMemory, .objectPointerPersonality])
    var partLabels: [NSView.ToolTipTag: NSRect] = [:]

    override func addToolTip(_ rect: NSRect, owner: Any, userData data: UnsafeMutableRawPointer?) -> NSView.ToolTipTag {
        owners.add(owner as AnyObject)
        let tag = super.addToolTip(rect, owner: owner, userData: data)
        if owner as AnyObject === self { partLabels[tag] = rect }
        return tag
    }
}

final class EngravingTests: XCTestCase {
    @MainActor
    func testStaffToolTipOwnersSurviveCursorResetAndAutorelease() async throws {
        _ = NSApplication.shared
        let note = Note(pitch: 60, start: 0, duration: 480)
        var part = Track(name: "Violin I · Principal", program: 40, notes: [note])
        try part.applySound(SoundPreset(name: "Orchestral Strings · Legato", program: part.program))
        let workspace = Workspace(score: Score(bars: 2, tracks: [part]),
                                  sounds: SoundStore { SoundLibrary() })
        let canvas = ToolTipCanvas(workspace)
        canvas.frame = NSRect(x: 0, y: 0, width: 800, height: 320)
        let controls: Set<String> = ["Add part", "Remove selected part…", "Mute", "Solo", "Part actions"]
        let row = try XCTUnwrap(canvas.staff.rows.first)
        for selected in [false, true, false] {
            workspace.selectedNoteIDs = selected ? [note.id] : []
            canvas.owners.removeAllObjects()
            canvas.partLabels.removeAll()
            autoreleasepool {
                canvas.discardCursorRects()
                canvas.resetCursorRects()
            }
            let labels = Set(canvas.owners.allObjects.compactMap { $0 as? String })
            XCTAssertEqual(labels, selected ? controls.union(["Drag to change duration"]) : controls)
            XCTAssertTrue(canvas.owners.contains(canvas))
            for (rect, title) in [(canvas.nameButton(row: row), "\(part.name) · Double-click to rename"),
                                  (canvas.soundButton(row: row), "Instrument Setup · \(part.currentSound.name)")] {
                let tag = try XCTUnwrap(canvas.partLabels.first { $0.value == rect }?.key)
                let point = NSPoint(x: rect.midX, y: rect.midY)
                XCTAssertEqual(canvas.view(canvas, stringForToolTip: tag, point: point, userData: nil), title)
            }
        }
    }

    @MainActor private func draw(_ canvas: StaffCanvas, width: Int = 800) throws {
        canvas.frame = NSRect(x: 0, y: 0, width: width, height: 320)
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: 320, bitsPerComponent: 8,
                                              bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        canvas.draw(canvas.bounds)
    }

    @MainActor
    func testEveryPrintedMarkHasItsOwnMappingTargetAtCompactZoom() async throws {
        _ = NSApplication.shared
        let marks = Articulation.allCases.flatMap { $0 == .legato ? [$0, $0] : [$0] }
        let notes = marks.enumerated().map { index, mark in
            Note(pitch: 72, start: index * 120, duration: 120, articulation: mark,
                 direction: mark == .normal ? .arco : nil)
        }
        let score = Score(bars: 4, tracks: [Track(notes: notes)])
        let workspace = Workspace(score: score, sounds: SoundStore { SoundLibrary() })
        workspace.zoom = 0.5
        let canvas = StaffCanvas(workspace)
        try draw(canvas, width: Int(canvas.grid.end.rounded(.up)) + 10)
        let row = try XCTUnwrap(canvas.staff.rows.first)
        let hits = try XCTUnwrap(canvas.markTargets[0])
        XCTAssertEqual(Set(hits.map(\.mark)), Set(Articulation.allCases))
        for (index, hit) in hits.enumerated() {
            XCTAssertGreaterThanOrEqual(hit.rect.minY, row.top, hit.mark.title)
            XCTAssertLessThanOrEqual(hit.rect.maxY, row.bottom, hit.mark.title)
            XCTAssertGreaterThanOrEqual(hit.rect.minX, canvas.grid.origin, hit.mark.title)
            XCTAssertLessThanOrEqual(hit.rect.maxX, canvas.grid.end, hit.mark.title)
            for next in hits.dropFirst(index + 1) where hit.rect.intersects(next.rect) {
                XCTFail("\(hit.mark.title) overlaps \(next.mark.title)")
            }
            let point = CGPoint(x: hit.rect.midX, y: hit.rect.midY)
            XCTAssertTrue(canvas.openArticulation(at: point, row: 0))
            XCTAssertEqual(workspace.soundEditor?.mark, hit.mark)
            XCTAssertEqual(workspace.selectedNoteIDs, [hit.note.id])
            workspace.soundEditor = nil
        }
        XCTAssertEqual(workspace.score, score)
    }

    @MainActor
    func testSpiccatoReusesTextUntilRestButKeepsEachNoteClickable() async throws {
        _ = NSApplication.shared
        var notes = [0, 240, 480, 960, 1200].map { Note(pitch: 67, start: $0, duration: 240, articulation: .spiccato) }
        notes[4].marks = [.staccato, .spiccato]
        let score = Score(bars: 1, tracks: [Track(notes: notes)])
        let canvas = StaffCanvas(Workspace(score: score, sounds: SoundStore { SoundLibrary() }))
        try draw(canvas)
        let columns = try XCTUnwrap(canvas.staff.rows.first?.measures[0]?.columns)
        XCTAssertEqual(columns.map { $0.markings.directions.count }, [1, 0, 0, 1, 1])
        XCTAssertTrue(columns.allSatisfy { $0.markings.symbols.count == 1 })
        let hits = try XCTUnwrap(canvas.markTargets[0])
        XCTAssertEqual(Set(hits.filter { $0.mark == .spiccato }.map(\.note.id)), Set(notes.map(\.id)))
        XCTAssertEqual(hits.filter { $0.mark == .staccato }.map(\.note.id), [notes[4].id])
    }

    @MainActor
    func testCombinedMarkingsPreserveOwnersAndLeaveRoomForSlur() async throws {
        _ = NSApplication.shared
        var low = Note(pitch: 72, duration: 240, slurStart: true, direction: .arco)
        low.marks = [.sulPonticelloTremolo, .accent]
        var high = Note(pitch: 76, duration: 240)
        high.marks = [.shortHarmonic, .sforzando]
        let last = Note(pitch: 77, start: 240, duration: 240, articulation: .legatoText, slurEnd: true)
        let score = Score(bars: 1, tracks: [Track(notes: [low, high, last])])
        let workspace = Workspace(score: score, sounds: SoundStore { SoundLibrary() })
        let canvas = StaffCanvas(workspace)
        try draw(canvas)
        let hits = try XCTUnwrap(canvas.markTargets[0])
        XCTAssertEqual(Set(hits.filter { $0.note.id == low.id }.map(\.mark)), [.normal, .sulPonticelloTremolo, .accent, .legato])
        XCTAssertEqual(Set(hits.filter { $0.note.id == high.id }.map(\.mark)), [.shortHarmonic, .sforzando])
        XCTAssertEqual(hits.filter { $0.note.id == last.id }.map(\.mark), [.legatoText])
        XCTAssertNotNil(canvas.staff.rows.first?.measures[0]?.columns.first?.dynamic)
        for (index, hit) in hits.enumerated() {
            for next in hits.dropFirst(index + 1) where hit.rect.intersects(next.rect) {
                XCTFail("\(hit.mark.title) overlaps \(next.mark.title)")
            }
        }
    }

    @MainActor
    func testMarkTargetsOpenWrittenRowsOnlyInSelect() async throws {
        _ = NSApplication.shared
        var note = Note(pitch: 74, start: 240, duration: 240)
        note.marks = [.accent, .staccato]
        var sound = SoundPreset(name: "Flute", program: 73, instrument: Plugin())
        let override = PatchTechnique(name: "Long Flutter", trigger: .init())
        try sound.upsertTechnique(override)
        note.setPlaybackTechnique(override)
        var part = Track(name: "Bob", program: 73, notes: [note])
        try part.applySound(sound)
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
            XCTAssertEqual(workspace.soundEditor?.focusMapping, true)
            let selected = try XCTUnwrap(workspace.soundEditor?.note)
            XCTAssertEqual(selected.id, note.id)
            let summary = part.playbackSummary(for: selected, using: sound)
            XCTAssertTrue(summary.contains("Long Flutter"))
            XCTAssertTrue(summary.contains("override"))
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

    private func stemGroupSizes(_ lengths: [Int], from start: Int = 0,
                                numerator: Int = 4, denominator: Int = 4) throws -> [Int] {
        var tick = start
        let notes = lengths.map { length in
            defer { tick += length }
            return Note(start: tick, duration: length)
        }
        let score = Score(numerator: numerator, denominator: denominator, bars: 1, tracks: [Track(notes: notes)])
        let layout = EngravingLayout(score: score, zoom: 1)
        let row = try XCTUnwrap(layout.rows.first)
        let measure = try XCTUnwrap(row.measures[0])
        var sizes = [Int]()
        measure.forEachGroup(middle: row.middle, groupTicks: layout.geometry.groupTicks) {
            sizes.append($0.columns.count)
        }
        return sizes
    }

    func testTripletsSeparateFromStraightNotesAndAdjacentTriplets() throws {
        XCTAssertEqual(try stemGroupSizes([240, 80, 80, 80, 80, 80, 80, 240]), [1, 3, 3, 1])
        XCTAssertEqual(try stemGroupSizes(Array(repeating: 80, count: 6)), [3, 3])
        XCTAssertEqual(try stemGroupSizes(Array(repeating: 80, count: 5), from: 80), [2, 3])
    }

    func testTripletsPreserveLongGroupsAndCompoundMeterBeaming() throws {
        XCTAssertEqual(try stemGroupSizes([320, 320, 320, 320, 320, 320]), [3, 3])
        XCTAssertEqual(try stemGroupSizes([240, 160, 160, 160, 240, 240, 240], numerator: 6, denominator: 8),
                       [1, 3, 3])
    }

    func testDottedSixteenthAtTripletOnsetKeepsItsDot() throws {
        let note = Note(start: 160, duration: 180)
        let score = Score(bars: 1, tracks: [Track(notes: [note])])
        let row = try XCTUnwrap(EngravingLayout(score: score, zoom: 1).rows.first)
        let columns = try XCTUnwrap(row.measures[0]?.columns)
        XCTAssertEqual(columns.map(\.tick), [160])
        XCTAssertEqual(columns.first?.value.ticks, 180)
        XCTAssertEqual(columns.first?.value.dots, 1)
        XCTAssertEqual(columns.first?.heads.first?.tied, false)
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

    func testSixPartScoreFitsWithoutCompressingTheStaves() {
        let score = Score.demo()
        var layout = EngravingLayout(score: score, zoom: 1, height: 522, width: 1024)
        XCTAssertEqual(layout.rows.count, 6)
        XCTAssertEqual(layout.geometry.labelWidth, 152)
        XCTAssertGreaterThanOrEqual(layout.geometry.space, 6.3)
        XCTAssertLessThanOrEqual(layout.size.height, 522)

        layout.fit(height: 722, width: 1440)
        XCTAssertGreaterThanOrEqual(layout.geometry.space, 8.2)
        XCTAssertLessThanOrEqual(layout.size.height, 610)
        let height = layout.size.height
        layout.fit(height: 1000, width: 1440)
        XCTAssertEqual(layout.size.height, height)

        layout.fit(height: 404, width: 900)
        XCTAssertGreaterThanOrEqual(layout.geometry.space, 6.3)
        XCTAssertGreaterThanOrEqual(layout.rows.filter { $0.bottom <= 404 }.count, 5)
        let enlarged = EngravingLayout(score: score, zoom: 2, height: 404, width: 900)
        XCTAssertGreaterThan(enlarged.geometry.space, layout.geometry.space)
        XCTAssertGreaterThan(enlarged.size.height, layout.size.height)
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
        let controls = [canvas.nameButton(row: row), canvas.moreButton(row: row), canvas.soundButton(row: row),
                        canvas.button(row: row, slot: 0), canvas.button(row: row, slot: 1)]
        for button in controls.suffix(2) {
            XCTAssertGreaterThanOrEqual(button.width, 22)
            XCTAssertGreaterThanOrEqual(button.height, 22)
        }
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

extension EngravingTests {
    private func percussionPart(_ keys: [Int], notes: [Note] = []) throws -> Track {
        var part = Track(name: "Percussion", program: DrumKit.program, clef: .bass, notes: notes)
        try part.applySound(.drumKit)
        let hits = SoundPreset.drumKit.percussionHits
        part.percussion = try keys.map { key in try XCTUnwrap(hits.first { $0.pitch == key }) }
        return part
    }

    func testEmptySharedStaffReservesEveryPositionAndOneHitIsAlwaysCentered() throws {
        var part = try percussionPart([35, 49])
        part.percussion?[0].position = -8
        part.percussion?[1].position = 8
        let single = try percussionPart([81], notes: [Note(pitch: 81)])
        var ordinary = single
        ordinary.percussion = nil
        let score = Score(key: 5, tracks: [part, single, ordinary])
        for zoom in [0.5, 1, 2] {
            let layout = EngravingLayout(score: score, zoom: zoom, height: 128)
            let shared = layout.rows[0]
            let space = layout.geometry.space
            XCTAssertEqual(shared.lines.count, 5)
            XCTAssertGreaterThan(shared.y(8, space: space) - space * 0.8, shared.top)
            XCTAssertLessThan(shared.y(-8, space: space) + space * 0.8, shared.bottom)
            XCTAssertEqual(shared.hit(at: 8)?.pitch, 49)
            XCTAssertEqual(shared.hit(at: -8)?.pitch, 35)
            XCTAssertNil(shared.hit(at: 0))
            let centered = layout.rows[1]
            XCTAssertEqual(centered.lines.count, 1)
            XCTAssertEqual(centered.hit(at: -1)?.position, 4)
            let head = try XCTUnwrap(centered.measures[0]?.columns.first?.heads.first)
            XCTAssertEqual(head.step, 0)
            XCTAssertNil(head.accidental)
            XCTAssertEqual(head.shape, .triangle)
            let pitched = layout.rows[2]
            XCTAssertEqual(pitched.lines.count, 5)
            XCTAssertEqual(pitched.middle, 22)
            XCTAssertEqual(pitched.measures[0]?.columns.first?.low, score.keySignature.step(Note(pitch: 81)))
        }
    }

    @MainActor
    func testSharedHitsUseNamedAccessibleTargetsAndStaggerAdjacentHeads() async throws {
        _ = NSApplication.shared
        let keys = [35, 38, 49, 81]
        var part = try percussionPart(keys, notes: keys.map { Note(pitch: $0) })
        part.percussion?[0].head = .diamond
        let single = try percussionPart([81], notes: [Note(pitch: 81)])
        let score = Score(key: -5, bars: 2, tracks: [part, single])
        let workspace = Workspace(score: score, sounds: SoundStore { SoundLibrary() })
        workspace.zoom = 0.5
        let canvas = StaffCanvas(workspace)
        try draw(canvas)
        let chord = try XCTUnwrap(canvas.staff.rows.first?.measures[0]?.columns.first)
        XCTAssertEqual(chord.heads.map(\.step), [-3, 1, 4, 5])
        XCTAssertEqual(chord.heads.compactMap(\.shape), [.diamond, .normal, .triangle, .cross])
        XCTAssertTrue(chord.heads.allSatisfy { $0.accidental == nil })
        let upper = try XCTUnwrap(canvas.targets[0]?.filter { [49, 81].contains($0.note.pitch) })
        XCTAssertEqual(Set(upper.map(\.anchor.x)).count, 2)
        let rest = try XCTUnwrap(canvas.restTargets[1]?.first { $0.tick == score.ticksPerBar })
        XCTAssertGreaterThan(rest.rect.midY, canvas.staff.rows[1].center)
        let children = try XCTUnwrap(canvas.accessibilityChildren() as? [NSAccessibilityElement])
        XCTAssertEqual(children.count, 5)
        let crash = try XCTUnwrap(children.first { $0.accessibilityLabel()?.contains("Crash Cymbal 1") == true })
        XCTAssertTrue(crash.accessibilityPerformPress())
        XCTAssertEqual(workspace.selectedNotes.map(\.pitch), [49])
        let label = try XCTUnwrap(canvas.accessibilityValue() as? String)
        for text in ["Crash Cymbal 1", "Space above", "cross notehead"] { XCTAssertTrue(label.contains(text), label) }
        XCTAssertTrue(children.last?.accessibilityLabel()?.contains("Center line") == true)
        XCTAssertEqual(workspace.score, score)
    }

    @MainActor
    func testPointerEntryStacksHitsAndMovesOnlyToAssignedPositions() async throws {
        _ = NSApplication.shared
        let triangle = Note(pitch: 81, velocity: 73, articulation: .accent)
        let part = try percussionPart([35, 38, 49, 81], notes: [triangle])
        let score = Score(key: 3, bars: 2, tracks: [part])
        let conductor = Conductor(beforePreparing: { _ in }, output: {})
        let workspace = Workspace(score: score, sounds: SoundStore { SoundLibrary() }, conductor: conductor)
        workspace.resolveConflict = { _, _, _, _ in
            XCTFail("Distinct simultaneous hits should coexist")
            return .cancel
        }
        workspace.zoom = 0.5
        workspace.chooseTool(.pencil)
        workspace.duration = Score.ppq
        let canvas = StaffCanvas(workspace)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 320),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = canvas
        defer { window.close(); conductor.reset() }
        try draw(canvas)
        func event(_ type: NSEvent.EventType, _ position: Int, tick: Int = 0) throws -> NSEvent {
            let y = canvas.staff.rows[0].y(position, space: canvas.grid.space)
            let point = NSPoint(x: canvas.grid.x(tick), y: y)
            return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: canvas.convert(point, to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1))
        }
        canvas.mouseMoved(with: try event(.mouseMoved, 0))
        XCTAssertNil(canvas.guide)
        XCTAssertEqual(canvas.positionHints?.row, 0)
        canvas.mouseDown(with: try event(.leftMouseDown, 0))
        canvas.mouseUp(with: try event(.leftMouseUp, 0))
        XCTAssertEqual(workspace.score, score)
        canvas.mouseMoved(with: try event(.mouseMoved, 5))
        XCTAssertEqual(canvas.guide?.pitch, 49)
        XCTAssertEqual(canvas.guide?.action, .chord)
        XCTAssertNil(canvas.positionHints)
        canvas.mouseDown(with: try event(.leftMouseDown, 5))
        canvas.mouseUp(with: try event(.leftMouseUp, 5))
        XCTAssertEqual(Set(workspace.score.tracks[0].notes.map(\.pitch)), [49, 81])
        XCTAssertTrue(workspace.score.tracks[0].notes.allSatisfy { $0.start == 0 && $0.spelling == nil })
        workspace.undo()
        workspace.chooseTool(.pointer)
        canvas.mouseDown(with: try event(.leftMouseDown, 4))
        canvas.mouseDragged(with: try event(.leftMouseDragged, 0))
        XCTAssertNil(canvas.guide)
        canvas.mouseUp(with: try event(.leftMouseUp, 0))
        XCTAssertEqual(workspace.selectedTrack?.notes, [triangle])
        canvas.mouseDown(with: try event(.leftMouseDown, 4))
        canvas.mouseDragged(with: try event(.leftMouseDragged, 1))
        XCTAssertEqual(canvas.guide?.pitch, 38)
        canvas.mouseUp(with: try event(.leftMouseUp, 1))
        var expected = triangle
        expected.pitch = 38
        XCTAssertEqual(workspace.selectedTrack?.notes, [expected])
    }

    @MainActor
    func testReleasingEraserDuringPendingPlaybackDiscardsTheDrag() async throws {
        _ = NSApplication.shared
        let note = Note(pitch: 60)
        let score = Score(tracks: [Track(notes: [note])])
        let workspace = Workspace(score: score, sounds: SoundStore { SoundLibrary() })
        defer { workspace.conductor.reset() }
        let canvas = StaffCanvas(workspace)
        canvas.drag = ScoreGesture(action: .erase, origin: .zero, trackID: workspace.selectedTrackID)
        canvas.erased.insert(note.id)
        let release = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 0))
        workspace.togglePlayback()
        XCTAssertNotNil(workspace.loadingProgress)
        canvas.mouseUp(with: release)
        XCTAssertNil(canvas.drag)
        XCTAssertTrue(canvas.erased.isEmpty)
        XCTAssertEqual(workspace.score, score)
    }
}
