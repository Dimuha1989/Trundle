import Foundation

enum Formatting {
    /// "3d 5h", "2h 17m", "12m", "<1m", "now". Nil when the reset time is unknown.
    static func countdown(until date: Date?, now: Date) -> String? {
        guard let date else { return nil }
        let seconds = Int(date.timeIntervalSince(now).rounded(.up))
        if seconds <= 0 { return "now" }
        let days = seconds / 86_400
        let hours = (seconds % 86_400) / 3_600
        let minutes = (seconds % 3_600) / 60
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(minutes)m" }
        if minutes > 0 { return "\(minutes)m" }
        return "<1m"
    }

    static func percent(_ value: Double?) -> String {
        guard let value else { return "–" }
        return "\(Int(value.rounded()))%"
    }

    /// "950", "12.3K", "4.1M", "1.2B".
    static func tokens(_ value: Int) -> String {
        guard value >= 1_000 else { return "\(value)" }
        let units: [(Double, String)] = [(1_000, "K"), (1_000_000, "M"), (1_000_000_000, "B")]
        var index = 0
        // Pick the largest unit that fits, then step up if rounding would
        // print 1000 of it (999_999 → "1M", not "1000K").
        while index + 1 < units.count, Double(value) >= units[index + 1].0 { index += 1 }
        var scaled = Double(value) / units[index].0
        if index + 1 < units.count, scaled.rounded() >= 1_000 {
            index += 1
            scaled = Double(value) / units[index].0
        }
        let text = scaled < 10 ? String(format: "%.1f", scaled) : String(format: "%.0f", scaled)
        return (text.hasSuffix(".0") ? String(text.dropLast(2)) : text) + units[index].1
    }

    /// Percentage when there is one, otherwise compact tokens, otherwise "–".
    static func amount(percent: Double?, tokens: Int?) -> String {
        if percent != nil { return Self.percent(percent) }
        if let tokens { return Self.tokens(tokens) }
        return "–"
    }

    static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}
