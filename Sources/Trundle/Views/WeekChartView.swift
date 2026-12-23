import SwiftUI

/// Weekly usage from reset to reset, as a running total or per day, with
/// arrows for earlier weeks.
struct WeekChartView: View {
    @ObservedObject var history: HistoryStore
    let red: Double
    @StateObject private var model = WeekChartModel()

    var body: some View {
        let weeks = history.weeks
        let index = min(model.weeksBack, max(weeks.count - 1, 0))
        if weeks.indices.contains(index) {
            let week = weeks[index]
            let days = model.mode == .perDay ? HistoryRules.days(week) : []

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 2) {
                    Text(title(week, isCurrent: index == 0)).font(.body.weight(.semibold))
                    Spacer()
                    arrow("chevron.left", "Previous week", enabled: index + 1 < weeks.count) { model.show(index + 1) }
                    arrow("chevron.right", "Next week", enabled: index > 0) { model.show(index - 1) }
                }
                Picker("Chart", selection: $model.mode) {
                    ForEach(WeekChartMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                WeekPlot(week: week, mode: model.mode, days: days, red: red, hover: model.hover) { model.hover = $0 }
                    .frame(height: 84)
                Text(model.mode == .total
                     ? totalCaption(week, isCurrent: index == 0)
                     : dayCaption(days, isCurrent: index == 0 && week.end > Date()))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Color.primary.opacity(0.72))
                if let summary = summary(week, in: weeks) {
                    Text(summary)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Color.primary.opacity(0.72))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .contain)
        }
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
    case total, perDay
    var id: String { rawValue }
    var title: String { self == .total ? "Total" : "Per day" }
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
        guard mode == .perDay else { return 100 }
        let most = days.map(\.used).max() ?? 0
        return [10.0, 20, 40, 60, 100].first { $0 >= most } ?? 100
    }

    var body: some View {
        GeometryReader { geo in
            let plot = CGRect(x: 0, y: 4, width: geo.size.width - Self.axisWidth, height: geo.size.height - Self.labelHeight - 4)

            Canvas { context, _ in
                drawAxes(context, plot)
                if mode == .perDay {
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
        .accessibilityLabel(mode == .total ? "Weekly usage chart" : "Usage per day chart")
        .accessibilityValue(mode == .total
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
            context.draw(label("\(Int(percent))%"), at: CGPoint(x: plot.maxX + 5, y: y(percent, plot)), anchor: .leading)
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
