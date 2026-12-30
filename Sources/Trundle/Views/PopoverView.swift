import SwiftUI

struct PopoverView: View {
    static let width: CGFloat = 290

    @ObservedObject var store: UsageStore
    @ObservedObject var settings: AppSettings
    let openSettings: () -> Void
    let onSize: (CGSize) -> Void

    var body: some View {
        let state = store.displayState
        let snapshot = state.snapshot

        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(nsImage: TortoiseIcon.image(height: 16, level: (snapshot?.weeklyUsedPercent ?? 0) / 100, colors: .green))
                    .accessibilityHidden(true)
                Text("Trundle").font(.headline.weight(.semibold))
                Spacer()
                if store.isRefreshing { ProgressView().controlSize(.small) }
            }
            .frame(height: 18)

            if store.problem == .claudeCodeSignedOut {
                VStack(alignment: .leading, spacing: 8) {
                    StatusBanner(text: "Claude Code is signed out, so your percentages aren't available. Sign in and they'll come back.")
                    Button("Sign In…") { store.signIn() }
                        .buttonStyle(PillButtonStyle())
                }
            } else if let reason = snapshot?.fallbackReason?.errorDescription {
                StatusBanner(text: reason)
            } else if case .unavailable(let reason, _) = state {
                StatusBanner(text: "Unavailable: \(reason)")
            }

            let local = snapshot?.isLocalEstimate == true

            UsageRow(title: local ? "Session (5 h)" : "Session",
                     percent: snapshot?.sessionUsedPercent,
                     tokens: settings.showsTokens || snapshot?.sessionUsedPercent == nil ? snapshot?.sessionTokens : nil,
                     resetsAt: snapshot?.sessionResetsAt,
                     noResetText: local ? "No active session" : "Reset time unknown",
                     level: settings.thresholds.level(for: snapshot?.sessionUsedPercent),
                     muted: state.isMuted,
                     now: store.now)

            UsageRow(title: local ? "Last 7 days" : "Weekly",
                     percent: snapshot?.weeklyUsedPercent,
                     tokens: settings.showsTokens || snapshot?.weeklyUsedPercent == nil ? snapshot?.weeklyTokens : nil,
                     resetsAt: snapshot?.weeklyResetsAt,
                     noResetText: local ? "Rolling window, no single reset" : "Reset time unknown",
                     level: settings.thresholds.level(for: snapshot?.weeklyUsedPercent),
                     muted: state.isMuted,
                     now: store.now,
                     note: pace(state))

            if local {
                Text("Estimated from Claude Code on this Mac, without chats.")
                    .font(.caption)
                    .foregroundStyle(Color.primary.opacity(0.72))
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !local || !store.history.weeks.isEmpty {
                WeekChartView(history: store.history, tools: store.tools, red: settings.redThreshold)
            }

            FooterLine(state: state)

            Divider()

            HStack {
                Button {
                    store.refreshNow()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(store.isRefreshing)
                .keyboardShortcut("r")

                Button("Settings…") { openSettings() }
                    .keyboardShortcut(",")

                Spacer()

                Button("Quit") { NSApplication.shared.terminate(nil) }
                    .keyboardShortcut("q")
            }
            .buttonStyle(PillButtonStyle())
        }
        .padding(16)
        .frame(width: Self.width)
        .fixedSize(horizontal: false, vertical: true)
        // Report the real content size so the panel always matches it.
        .background(GeometryReader { geo in
            Color.clear.preference(key: ContentSize.self, value: geo.size)
        })
        .onPreferenceChange(ContentSize.self) { size in
            DispatchQueue.main.async { onSize(size) }
        }
    }

    /// Where the week is heading, for live numbers only.
    private func pace(_ state: DisplayState) -> String? {
        guard case .current(let s) = state else { return nil }
        return Pace.forecast(used: s.weeklyUsedPercent, resetsAt: s.weeklyResetsAt, now: s.fetchedAt)?.text(now: store.now)
    }
}

private struct ContentSize: PreferenceKey {
    static let defaultValue = CGSize.zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        // Views without a size contribute the zero default; don't let that
        // overwrite the measured one, or the panel would never resize.
        let next = nextValue()
        if next != .zero { value = next }
    }
}

/// Small rounded buttons that sit on the glass without an opaque bezel.
private struct PillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout)
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(configuration.isPressed ? 0.2 : 0.09), in: Capsule())
            .contentShape(Capsule())
    }
}

private struct UsageRow: View {
    let title: String
    let percent: Double?
    let tokens: Int?
    let resetsAt: Date?
    let noResetText: String
    let level: UsageLevel
    let muted: Bool
    let now: Date
    var note: String?

    private var tint: Color {
        if muted { return .secondary }
        switch level {
        case .critical: return .red
        case .warning: return .orange
        case .normal: return .accentColor
        case .unknown: return .secondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.body.weight(.semibold))
                Spacer()
                Text(amountText)
                    .font(.body.weight(.semibold).monospacedDigit())
                    .foregroundStyle(muted || (percent == nil && tokens == nil) ? .secondary : .primary)
            }
            if percent != nil || tokens == nil {
                UsageBar(fraction: percent.map { $0 / 100 }, color: tint)
            }
            Text(resetText)
                .font(.caption.monospacedDigit())
                .foregroundStyle(Color.primary.opacity(0.72))
            if let note {
                Text(note)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Color.primary.opacity(0.72))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var amountText: String {
        let tokenText = tokens.map { "\(Formatting.tokens($0)) tokens" }
        switch (percent, tokenText) {
        case (let p?, let t?): return "\(Formatting.percent(p)) · \(t)"
        case (let p?, nil): return Formatting.percent(p)
        case (nil, let t?): return t
        case (nil, nil): return "Unavailable"
        }
    }

    private var resetText: String {
        guard let countdown = Formatting.countdown(until: resetsAt, now: now) else { return noResetText }
        return countdown == "now" ? "Resetting now" : "Resets in \(countdown)"
    }
}

private struct UsageBar: View {
    let fraction: Double?
    let color: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule()
                    .fill(color)
                    .frame(width: geo.size.width * min(max(fraction ?? 0, 0), 1))
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

private struct StatusBanner: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .font(.caption)
            .foregroundStyle(Color.primary.opacity(0.72))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
    }
}

private struct FooterLine: View {
    let state: DisplayState

    var body: some View {
        switch state {
        case .loading:
            Text("Loading…").font(.caption).foregroundStyle(Color.primary.opacity(0.72))
        case .current(let s):
            Text("Updated \(Formatting.time(s.fetchedAt)) · \(s.source)")
                .font(.caption).foregroundStyle(Color.primary.opacity(0.72))
        case .stale(let s):
            Text("Stale: last updated \(Formatting.time(s.fetchedAt)) · \(s.source)")
                .font(.caption).foregroundStyle(.orange)
        case .unavailable(_, let s?):
            Text("Showing last good data from \(Formatting.time(s.fetchedAt)) · \(s.source)")
                .font(.caption).foregroundStyle(Color.primary.opacity(0.72))
        case .unavailable(_, nil):
            EmptyView()
        }
    }
}
