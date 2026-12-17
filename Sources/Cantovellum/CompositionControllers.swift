import SwiftUI
import ScoreCore

enum ControllerTool: String, CaseIterable {
    case move = "Move", pencil = "Pencil", ramp = "Ramp", erase = "Erase"

    var hint: String {
        switch self {
        case .move: "Click a point to inspect it or drag to move it."
        case .pencil: "Draw a curve on the grid. Each stroke replaces its range."
        case .ramp: "Drag between two levels to draw a linear ramp."
        case .erase: "Click a point or drag across a range to erase."
        }
    }
}

struct ControllerStroke {
    let tool: ControllerTool
    let start: Control
    private(set) var last: Control
    private var samples: [Int: Int]

    init(tool: ControllerTool, start: Control) {
        self.tool = tool
        self.start = start
        last = start
        samples = [start.tick: start.value]
    }

    mutating func extend(to next: Control, grid: Int) {
        if tool == .ramp { samples.removeAll(keepingCapacity: true) }
        if tool == .pencil || tool == .ramp {
            let from = tool == .ramp ? start : last
            let (lo, hi) = from.tick < next.tick ? (from, next) : (next, from)
            for tick in stride(from: lo.tick, to: hi.tick, by: max(1, grid)) {
                let fraction = Double(tick - lo.tick) / Double(hi.tick - lo.tick)
                samples[tick] = Int((Double(lo.value) + fraction * Double(hi.value - lo.value)).rounded())
            }
            samples[from.tick] = from.value
            samples[next.tick] = next.value
        }
        last = next
    }

    var range: ClosedRange<Int> {
        if tool == .pencil, let low = samples.keys.min(), let high = samples.keys.max() { return low...high }
        return min(start.tick, last.tick)...max(start.tick, last.tick)
    }

    func applying(to controls: [Control]) -> [Control] {
        let span = range
        var result = controls.filter { point in
            if point.number != start.number { return true }
            if tool == .move { return point.tick != start.tick && point.tick != last.tick }
            return !span.contains(point.tick)
        }
        switch tool {
        case .move: result.append(last)
        case .pencil, .ramp:
            result += samples.map { Control(tick: $0.key, number: start.number, value: $0.value) }
        case .erase:
            if result.count == controls.count { return controls }
        }
        return result.sorted { $0.tick < $1.tick }
    }
}

struct ControllerEditor: View {
    @EnvironmentObject private var workspace: Workspace
    @Binding var partID: String
    @State private var number = 11
    @State private var tool = ControllerTool.pencil
    @State private var grid = 120
    @State private var zoom = 4
    @State private var firstBar = 0
    @State private var tick = ""
    @State private var value = ""
    @State private var stroke: ControllerStroke?

    private var score: Score { workspace.score }
    private var track: Track? { score.tracks.first { $0.id == partID } }
    private var bars: Int { min(zoom, score.bars) }
    private var page: Int { min(firstBar, score.bars - bars) }
    private var activeTick: Int { min(workspace.playhead, score.lengthTicks - 1) }
    private var points: [Control] {
        (track?.controls ?? []).filter { $0.number == number }.sorted { $0.tick < $1.tick }
    }
    private var enteredTick: Int? {
        guard let input = Int(tick), (0..<score.lengthTicks).contains(input) else { return nil }
        return input
    }
    private var enteredValue: Int? {
        guard let input = Int(value), (0...127).contains(input) else { return nil }
        return input
    }

    var body: some View {
        VStack(spacing: 10) {
            controls
            if let index = score.tracks.firstIndex(where: { $0.id == partID }) {
                let events = points
                HStack {
                    Picker("Tool", selection: $tool) {
                        ForEach(ControllerTool.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 295)
                    Spacer()
                    Text(tool.hint).font(.callout).foregroundStyle(.secondary)
                }
                ControllerPlot(score: score, events: events, number: number, tool: tool,
                               grid: min(grid, score.ticksPerBar), color: .trackColor(index),
                               firstBar: page, bars: bars, playhead: workspace.playhead, selected: enteredTick,
                               stroke: $stroke, seek: workspace.seek, finish: finish)
                navigation
                inspector(events)
            } else {
                ContentUnavailableView("No parts", systemImage: "slider.horizontal.3",
                                       description: Text("Add a part to draw controller events."))
            }
        }
        .padding(16)
        .onAppear { goToPlayhead() }
        .onChange(of: partID) { goToPlayhead() }
        .onChange(of: number) { goToPlayhead() }
        .onChange(of: track?.controls) {
            stroke = nil
            if let event = points.last(where: { $0.tick == enteredTick }) { value = String(event.value) }
        }
        .onChange(of: tool) { stroke = nil }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            CompositionPartPicker(partID: $partID).frame(width: 214)
            Menu {
                ForEach([1, 11, 64], id: \.self) { cc in
                    Button(controllerName(cc)) { number = cc }
                }
                Divider()
                ForEach(0..<8, id: \.self) { group in
                    Menu("CC \(group * 16)–\(group * 16 + 15)") {
                        ForEach(0..<16, id: \.self) { item in
                            let cc = group * 16 + item
                            Button(controllerName(cc)) { number = cc }
                        }
                    }
                }
            } label: {
                Text(controllerName(number))
            }
            .frame(width: 185)
            .help("Choose a MIDI controller")
            if number == 64 {
                Text("Pedal down ≥ 64").foregroundStyle(.secondary)
            }
            Spacer()
            Picker("Grid", selection: $grid) {
                ForEach([4, 8, 16, 32, 64], id: \.self) { divisor in
                    Text("1/\(divisor)").tag(Score.ppq * 4 / divisor)
                }
            }.frame(width: 118)
        }
    }

    private func controllerName(_ number: Int) -> String {
        switch number {
        case 1: "CC 1  ·  Modulation"
        case 11: "CC 11  ·  Expression"
        case 64: "CC 64  ·  Sustain"
        default: "CC \(number)"
        }
    }

    private var navigation: some View {
        HStack(spacing: 9) {
            Button("Previous bars", systemImage: "chevron.left") { firstBar = max(0, page - bars) }
                .disabled(page == 0)
            Text("Bars \(page + 1)–\(page + bars)").monospacedDigit().frame(minWidth: 102)
            Button("Next bars", systemImage: "chevron.right") { firstBar = min(score.bars - bars, page + bars) }
                .disabled(page + bars == score.bars)
            Slider(value: Binding(get: { Double(page) }, set: { firstBar = Int($0.rounded()) }),
                   in: 0...Double(max(1, score.bars - bars)))
                .disabled(bars == score.bars).accessibilityLabel("First visible bar")
            Picker("Zoom", selection: $zoom) {
                Text("1 bar").tag(1)
                ForEach([2, 4, 8, 16], id: \.self) { Text("\($0) bars").tag($0) }
            }
            .frame(width: 140)
            .onChange(of: zoom) { firstBar = page }
            Button("At Playhead", action: goToPlayhead)
        }
        .labelStyle(.iconOnly).controlSize(.small)
    }

    private func inspector(_ events: [Control]) -> some View {
        let before = events.last { $0.tick < (enteredTick ?? activeTick) }
        let after = events.first { $0.tick > (enteredTick ?? activeTick) }
        return HStack(spacing: 8) {
            Button("Previous event", systemImage: "chevron.left") {
                if let before { select(before) }
            }.labelStyle(.iconOnly).disabled(before == nil)
            Button("Next event", systemImage: "chevron.right") {
                if let after { select(after) }
            }.labelStyle(.iconOnly).disabled(after == nil)
            Text("Tick")
            TextField("Tick", text: $tick).frame(width: 95).onSubmit(set)
                .help("Absolute tick from 0 to \(score.lengthTicks - 1)")
            Text(enteredTick.map(score.compositionTime) ?? "Invalid tick")
                .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            Spacer()
            Text("Value")
            TextField("0–127", text: $value).frame(width: 50).onSubmit(set)
            Button("Set Point", action: set).buttonStyle(.borderedProminent)
                .disabled(enteredTick == nil || enteredValue == nil)
            Button("Delete", systemImage: "trash", role: .destructive) {
                if let event = events.last(where: { $0.tick == enteredTick }) {
                    finish(ControllerStroke(tool: .erase, start: event))
                }
            }.disabled(!events.contains { $0.tick == enteredTick })
        }.monospacedDigit()
    }

    private func goToPlayhead() {
        stroke = nil
        let events = points
        let previous = events.last { $0.tick <= activeTick }
        select(Control(tick: activeTick, number: number, value: previous?.value ?? (number == 11 ? 100 : 0)))
    }

    private func select(_ point: Control) {
        let bar = point.tick / score.ticksPerBar
        if !(page * score.ticksPerBar...(page + bars) * score.ticksPerBar).contains(point.tick) {
            firstBar = min(bar, score.bars - bars)
        }
        tick = String(point.tick)
        value = String(point.value)
    }

    private func set() {
        guard let enteredTick, let enteredValue else { return }
        finish(ControllerStroke(tool: .pencil, start: Control(tick: enteredTick, number: number, value: enteredValue)))
    }

    private func finish(_ edit: ControllerStroke) {
        guard edit.start.number == number else { return }
        if edit.tool != .move || edit.start != edit.last {
            workspace.editTrack(partID, "\(edit.tool.rawValue) CC \(number)") {
                $0.controls = edit.applying(to: $0.controls)
            }
        }
        select(edit.last)
    }
}

