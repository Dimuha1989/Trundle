import SwiftUI

/// Weekly usage from reset to reset, as a running total, per day, or split
/// by tool, with arrows for earlier weeks.
struct WeekChartView: View {
    @ObservedObject var history: HistoryStore
    @ObservedObject var tools: ToolUsageStore
    let red: Double
    @StateObject private var model = WeekChartModel()

    var body: some View {
        let weeks = history.weeks
        let index = min(model.weeksBack, max(weeks.count - 1, 0))
        if weeks.indices.contains(index) {
            let week = weeks[index]
            let mode = model.mode == .byTool && !tools.isAvailable ? .total : model.mode
            let days = mode == .perDay ? HistoryRules.days(week) : []
            let rows = mode == .byTool ? ToolRules.totals(tools.contents.buckets, from: week.start, to: week.end) : []
            let toolDays = mode == .byTool ? ToolRules.days(tools.contents.buckets, rows: rows, from: week.start, to: week.end) : []

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 2) {
                    Text(title(week, isCurrent: index == 0)).font(.body.weight(.semibold))
                    Spacer()
                    arrow("chevron.left", "Previous week", enabled: index + 1 < weeks.count) { model.show(index + 1) }
                    arrow("chevron.right", "Next week", enabled: index > 0) { model.show(index - 1) }
                }
                Picker("Chart", selection: $model.mode) {
                    ForEach(WeekChartMode.allCases.filter { $0 != .byTool || tools.isAvailable }) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                WeekPlot(week: week, mode: mode, days: days, toolDays: toolDays, red: red, hover: model.hover) { model.hover = $0 }
                    .frame(height: 84)
                ZStack(alignment: .topLeading) {
                    // Invisible copies of the tallest text each view can show,
                    // so switching view or week never resizes the popover.
                    Group {
                        captions("Caption", summary: weeks.count > 1 ? "Comparison\nBusiest day" : nil)
                        if let most = mostToolRows(weeks) { ToolRows(rows: most, day: nil, shares: nil) }
                    }
                    .hidden()
                    .accessibilityHidden(true)

                    if mode == .byTool {
                        let day = model.hover.flatMap { hover in toolDays.first { $0.start <= hover && hover < $0.end } }
                        ToolRows(rows: rows, day: day, shares: shares(week, day: day))
                    } else {
                        captions(mode == .total
                                 ? totalCaption(week, isCurrent: index == 0)
                                 : dayCaption(days, isCurrent: index == 0 && week.end > Date()),
                                 summary: summary(week, in: weeks))
                    }
                }
            }
            .accessibilityElement(children: .contain)
        }
    }

    private func captions(_ caption: String, summary: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(caption)
            if let summary { Text(summary).fixedSize(horizontal: false, vertical: true) }
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(Color.primary.opacity(0.72))
    }

    /// The most rows any week's By tool list has, or nil without tools.
    private func mostToolRows(_ weeks: [HistoryWeek]) -> [ToolTotal]? {
        guard tools.isAvailable else { return nil }
        return weeks.map { ToolRules.totals(tools.contents.buckets, from: $0.start, to: $0.end) }.max { $0.count < $1.count }
    }

    /// Estimated shares of the weekly limit, for the week or one day of it.
    private func shares(_ week: HistoryWeek, day: ToolDay?) -> LimitSplit.Shares? {
        let contents = tools.contents
        guard let costPerPoint = contents.costPerPoint else { return nil }
        // Without logs from the start of the week, what's left over could
        // just as well be Claude Code work that was never seen.
        let covered = contents.work.first.map { $0.time <= week.start } ?? false
        guard let day else {
            return LimitSplit.shares(contents.work, from: week.start, to: week.end,
                                     used: covered ? week.samples.last?.weekly : nil, costPerPoint: costPerPoint)
        }
        let used = HistoryRules.days(week).first { $0.start == day.start }
        let known = covered && (used?.quality == .exact || used?.quality == .estimated)
        return LimitSplit.shares(contents.work, from: day.start, to: day.end, used: known ? used?.used : nil, costPerPoint: costPerPoint)
    }

    private func arrow(_ symbol: String, _ label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.caption.weight(.semibold))
                .frame(width: 22, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.3)
        .accessibilityLabel(label)
        .help(label)
    }

    private func title(_ week: HistoryWeek, isCurrent: Bool) -> String {
        if isCurrent && week.end > Date() { return "This week" }
        let format = Date.FormatStyle().day().month(.abbreviated)
        return "\(week.start.formatted(format)) – \(week.end.formatted(format))"
    }

    private func totalCaption(_ week: HistoryWeek, isCurrent: Bool) -> String {
        if let hovered = model.hover.flatMap(week.nearest) {
            return "\(hovered.time.formatted(.dateTime.weekday(.abbreviated).hour().minute())): \(Formatting.percent(hovered.weekly)) used"
        }
        guard week.samples.count > 1 else { return "Recording started. The line grows as you use Claude." }
        let last = Formatting.percent(week.samples.last?.weekly)
        return isCurrent && week.end > Date() ? "\(last) used so far" : "\(last) used at the last reading"
    }

    /// How the week compares with the one before, and its busiest day.
    private func summary(_ week: HistoryWeek, in weeks: [HistoryWeek]) -> String? {
        var parts: [String] = []
        if let comparison = HistoryRules.comparison(week, in: weeks, now: Date()) { parts.append(comparison) }
        if let day = HistoryRules.busiest(HistoryRules.days(week)) {
            parts.append("Busiest day: \(day.start.formatted(.dateTime.weekday(.wide))) (\(DayText.amount(day)))")
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    private func dayCaption(_ days: [DayUsage], isCurrent: Bool) -> String {
        if let hover = model.hover {
            let name = hover.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
            guard let day = days.first(where: { $0.start <= hover && hover < $0.end }) else { return "\(name): no data yet" }
            return "\(name): \(DayText.sentence(day))"
        }
        if isCurrent, let today = days.last, Calendar.current.isDateInToday(today.start) {
            return "Today: \(DayText.sentence(today))"
        }
        return days.contains { $0.used > 0 } ? "Share of the weekly limit used each day" : "No usage recorded"
    }
}

enum WeekChartMode: String, CaseIterable, Identifiable {
    case total, perDay, byTool
    var id: String { rawValue }
    var title: String {
        switch self {
        case .total: return "Total"
        case .perDay: return "Per day"
        case .byTool: return "By tool"
        }
    }
}

/// Colours for the tools, in a fixed order that stays distinguishable for
/// colour-blind readers, with separate steps for dark mode.
private enum ToolColors {
    private static let pairs = [(0x257DE0, 0x338CED), (0xF47230, 0xE76624), (0x00B894, 0x00A888), (0xF2A600, 0xD28E05)]

    static func color(_ index: Int) -> Color {
        let pair = pairs[min(index, pairs.count - 1)]
        return Color(nsColor: NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return TortoiseIcon.Colors.rgb(dark ? pair.1 : pair.0)
        })
    }
}

/// One line per tool: the chart's key and its figures in one, then what this
/// Mac can't see.
private struct ToolRows: View {
    let rows: [ToolTotal]
    let day: ToolDay?
    /// Nil until there are enough readings to estimate from.
    let shares: LimitSplit.Shares?

    var body: some View {
        let slots = ToolRules.slots(rows)
        VStack(alignment: .leading, spacing: 4) {
            line(Text(day.map { $0.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) } ?? "Whole week"),
                 "New tokens", "Of limit")
                .foregroundStyle(Color.primary.opacity(0.72))
            ForEach(Array((day?.totals ?? rows).enumerated()), id: \.element.id) { index, row in
                line(name(row.tool.name, ToolColors.color(slots[index])), Formatting.tokens(row.newTokens), share(row.tool))
            }
            line(name("Chats, other devices", Color.primary.opacity(0.35)), "–", shares?.elsewhere.map(LimitSplit.text) ?? "–")
            Text(shares == nil ? "Shares appear once there's enough to learn from." : "Shares of the limit are estimates.")
                .foregroundStyle(Color.primary.opacity(0.72))
        }
        .font(.caption.monospacedDigit())
    }

    private func share(_ tool: Tool) -> String {
        switch tool.limit {
        case .separate: return "none"
        case .unknown: return "?"
        case .uses: return shares.map { LimitSplit.text($0.tools[tool] ?? 0) } ?? "–"
        }
    }

    private func name(_ text: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 9, height: 9)
            Text(text)
        }
    }

    private func line(_ name: some View, _ tokens: String, _ share: String) -> some View {
        HStack(spacing: 0) {
            name
            Spacer(minLength: 4)
            Text(tokens)
            Text(share).frame(width: 52, alignment: .trailing)
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

/// Words for one day's figure, honest about gaps in the recording.
enum DayText {
    static func sentence(_ day: DayUsage) -> String {
        let text = amount(day)
        return text.hasSuffix("recorded") ? text : text + " of weekly limit"
    }

    static func amount(_ day: DayUsage) -> String {
        let value = day.used > 0 && day.used < 0.5 ? "under 1%" : Formatting.percent(day.used)
        switch day.quality {
        case .exact: return value
        case .estimated: return "about " + value
        case .atLeast: return day.used < 0.5 ? "partly recorded" : "at least " + value
        case .unknown: return "not recorded"
        }
    }
}

/// An observable object rather than @State, which the Command Line Tools
/// can't compile (see README).
@MainActor
private final class WeekChartModel: ObservableObject {
    private static let modeKey = "chartMode"
    /// Remembered between openings.
    @Published var mode = UserDefaults.standard.string(forKey: modeKey).flatMap(WeekChartMode.init) ?? .total {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: Self.modeKey); hover = nil }
    }
    @Published var weeksBack = 0
    @Published var hover: Date?

    func show(_ index: Int) { weeksBack = index; hover = nil }
}

private struct WeekPlot: View {
    let week: HistoryWeek
    let mode: WeekChartMode
    let days: [DayUsage]
    let toolDays: [ToolDay]
    let red: Double
    let hover: Date?
    let onHover: (Date?) -> Void

    private static let axisWidth: CGFloat = 32
    private static let labelHeight: CGFloat = 14
    /// Longer than this between readings means the app wasn't running, so
    /// the line in between is a guess and drawn dashed.
    private static let gap = HistoryRules.continuous

    private var hovered: HistorySample? { hover.flatMap(week.nearest) }

    /// Top of the scale. Totals always run to 100% so weeks compare fairly;
    /// a single day is a small part of that, so days get a fitted scale.
    private var top: Double {
        if mode == .byTool { return ToolRules.roundTop(toolDays.map(\.newTokens).max() ?? 0) }
        guard mode == .perDay else { return 100 }
        let most = days.map(\.used).max() ?? 0
        return [10.0, 20, 40, 60, 100].first { $0 >= most } ?? 100
    }

    var body: some View {
        GeometryReader { geo in
            let plot = CGRect(x: 0, y: 4, width: geo.size.width - Self.axisWidth, height: geo.size.height - Self.labelHeight - 4)

            Canvas { context, _ in
                drawAxes(context, plot)
                if mode == .byTool {
                    drawTools(context, plot)
                } else if mode == .perDay {
                    drawBars(context, plot)
                } else {
                    if week.end > Date() { drawEvenPace(context, plot) }
                    drawLine(context, plot)
                    if let hovered { drawCrosshair(context, plot, hovered) }
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    let fraction = min(max(point.x / plot.width, 0), 1)
                    onHover(week.start.addingTimeInterval(Double(fraction) * HistoryWeek.length))
                case .ended:
                    onHover(nil)
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(mode == .total ? "Weekly usage chart" : mode == .perDay ? "Usage per day chart" : "New tokens per day by tool chart")
        .accessibilityValue(mode == .byTool
            ? toolDays.filter { $0.newTokens > 0 }.map { "\($0.start.formatted(.dateTime.weekday(.wide))) \(Formatting.tokens($0.newTokens))" }.joined(separator: ", ")
            : mode == .total
            ? week.samples.last.map { "\(Formatting.percent($0.weekly)) used" } ?? "No readings"
            : days.map { "\($0.start.formatted(.dateTime.weekday(.wide))) \(DayText.amount($0))" }.joined(separator: ", "))
    }

    private func point(_ sample: HistorySample, _ plot: CGRect) -> CGPoint {
        CGPoint(x: x(sample.time, plot), y: y(sample.weekly, plot))
    }
    private func x(_ time: Date, _ plot: CGRect) -> CGFloat {
        plot.minX + plot.width * CGFloat(min(max(time.timeIntervalSince(week.start) / HistoryWeek.length, 0), 1))
    }
    private func y(_ percent: Double, _ plot: CGRect) -> CGFloat {
        plot.maxY - plot.height * CGFloat(min(max(percent, 0), top) / top)
    }

    private func drawAxes(_ context: GraphicsContext, _ plot: CGRect) {
        func label(_ text: String) -> Text {
            Text(text).font(.system(size: 9).monospacedDigit()).foregroundColor(Color.primary.opacity(0.65))
        }
        for percent in [0, top / 2, top] {
            let line = Path { $0.move(to: CGPoint(x: plot.minX, y: y(percent, plot))); $0.addLine(to: CGPoint(x: plot.maxX, y: y(percent, plot))) }
            context.stroke(line, with: .color(.primary.opacity(percent == 0 ? 0.25 : 0.12)), lineWidth: 1)
            context.draw(label(mode == .byTool ? Formatting.tokens(Int(percent)) : "\(Int(percent))%"), at: CGPoint(x: plot.maxX + 5, y: y(percent, plot)), anchor: .leading)
        }

        // Day names sit between midnights; a sliver of a day gets no name.
        let calendar = Calendar.current
        var day = calendar.startOfDay(for: week.start)
        while day < week.end {
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            let from = max(day, week.start), to = min(next, week.end)
            if day > week.start {
                let tick = Path { $0.move(to: CGPoint(x: x(day, plot), y: plot.maxY)); $0.addLine(to: CGPoint(x: x(day, plot), y: plot.maxY + 3)) }
                context.stroke(tick, with: .color(.primary.opacity(0.25)), lineWidth: 1)
            }
            if to.timeIntervalSince(from) > 14 * 3600 {
                context.draw(label(day.formatted(.dateTime.weekday(.abbreviated))),
                             at: CGPoint(x: (x(from, plot) + x(to, plot)) / 2, y: plot.maxY + 9))
            }
            day = next
        }
    }

    /// Stacked bars per day, with a small gap between tools.
    private func drawTools(_ context: GraphicsContext, _ plot: CGRect) {
        for day in toolDays where day.newTokens > 0 {
            let left = x(day.start, plot) + 2, right = x(day.end, plot) - 2
            guard right > left else { continue }
            let dimmed = hover.map { $0 < day.start || $0 >= day.end } ?? false
            let slots = ToolRules.slots(day.totals)
            var base = plot.maxY
            for (index, total) in day.totals.enumerated() where total.newTokens > 0 {
                let height = plot.height * CGFloat(Double(total.newTokens) / top)
                let gap: CGFloat = height > 3 ? 1.5 : 0
                let bar = CGRect(x: left, y: base - height + gap, width: right - left, height: max(height - gap, 1))
                context.fill(Path(roundedRect: bar, cornerRadius: min(1.5, bar.height / 2)),
                             with: .color(ToolColors.color(slots[index]).opacity(dimmed ? 0.4 : 1)))
                base -= height
            }
        }
    }

    private func drawBars(_ context: GraphicsContext, _ plot: CGRect) {
        for day in days where day.used > 0 {
            let left = x(day.start, plot) + 2, right = x(day.end, plot) - 2
            guard right > left else { continue }
            let height = max(plot.maxY - y(day.used, plot), 2), radius = min(4, height, (right - left) / 2)
            let bar = CGRect(x: left, y: plot.maxY - height, width: right - left, height: height)
            // Rounded at the top only; the base sits flat on the axis.
            let shape = Path { p in
                p.move(to: CGPoint(x: bar.minX, y: bar.maxY))
                p.addArc(tangent1End: CGPoint(x: bar.minX, y: bar.minY), tangent2End: CGPoint(x: bar.maxX, y: bar.minY), radius: radius)
                p.addArc(tangent1End: CGPoint(x: bar.maxX, y: bar.minY), tangent2End: CGPoint(x: bar.maxX, y: bar.maxY), radius: radius)
                p.addLine(to: CGPoint(x: bar.maxX, y: bar.maxY))
                p.closeSubpath()
            }
            let dimmed = hover.map { $0 < day.start || $0 >= day.end } ?? false
            let solid = day.quality == .exact ? 1.0 : 0.55   // lighter when not fully recorded
            context.fill(shape, with: .color(.accentColor.opacity(solid * (dimmed ? 0.45 : 1))))
        }
    }

    /// Using the limit evenly from reset to reset; above it means running ahead.
    private func drawEvenPace(_ context: GraphicsContext, _ plot: CGRect) {
        let line = Path { $0.move(to: CGPoint(x: plot.minX, y: plot.maxY)); $0.addLine(to: CGPoint(x: plot.maxX, y: plot.minY)) }
        context.stroke(line, with: .color(.primary.opacity(0.3)), lineWidth: 1)
        context.draw(Text("Even pace").font(.system(size: 9)).foregroundColor(Color.primary.opacity(0.65)),
                     at: CGPoint(x: plot.minX + plot.width * 0.74, y: plot.maxY - plot.height * 0.62), anchor: .leading)
    }

    private func drawLine(_ context: GraphicsContext, _ plot: CGRect) {
        guard let last = week.samples.last else { return }
        let color = last.weekly >= red ? Color.red : Color.accentColor

        // Unbroken runs of readings are drawn as one path each, so joints
        // stay smooth; the gaps between runs are dashed.
        var runs: [[HistorySample]] = []
        for sample in week.samples {
            if let previous = runs.last?.last, sample.time.timeIntervalSince(previous.time) <= Self.gap {
                runs[runs.count - 1].append(sample)
            } else {
                runs.append([sample])
            }
        }
        for run in runs where run.count > 1 {
            let points = run.map { point($0, plot) }
            var area = Path()
            area.addLines([CGPoint(x: points[0].x, y: plot.maxY)] + points + [CGPoint(x: points[points.count - 1].x, y: plot.maxY)])
            context.fill(area, with: .color(color.opacity(0.14)))
            var line = Path()
            line.addLines(points)
            context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        for (before, after) in zip(runs, runs.dropFirst()) {
            guard let from = before.last, let to = after.first else { continue }
            context.stroke(Path { $0.move(to: point(from, plot)); $0.addLine(to: point(to, plot)) },
                           with: .color(color.opacity(0.55)), style: StrokeStyle(lineWidth: 2, dash: [3, 3]))
        }
        if hovered == nil { dot(context, point(last, plot), color) }
    }

    private func drawCrosshair(_ context: GraphicsContext, _ plot: CGRect, _ sample: HistorySample) {
        let p = point(sample, plot)
        context.stroke(Path { $0.move(to: CGPoint(x: p.x, y: plot.minY)); $0.addLine(to: CGPoint(x: p.x, y: plot.maxY)) },
                       with: .color(.primary.opacity(0.35)), lineWidth: 1)
        dot(context, p, (week.samples.last?.weekly ?? 0) >= red ? .red : .accentColor)
    }

    private func dot(_ context: GraphicsContext, _ p: CGPoint, _ color: Color) {
        context.fill(Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)), with: .color(Color(nsColor: .windowBackgroundColor)))
        context.fill(Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)), with: .color(color))
    }
}
