import AppKit

/// Builds the menu bar label: the tortoise, then `S 42%  W 18%`.
///
/// macOS tints both to suit a light or dark menu bar. Everything turns red
/// once a limit is reached.
enum LabelRenderer {
    struct Label {
        let icon: NSImage
        let title: NSAttributedString
        let accessibility: String
    }

    /// True when the label should turn red: live data with either count at
    /// or above the red threshold. Stale or unavailable data never alerts.
    static func isAlert(state: DisplayState, thresholds: Thresholds) -> Bool {
        guard case .current(let s) = state else { return false }
        return thresholds.level(for: s.sessionUsedPercent) == .critical
            || thresholds.level(for: s.weeklyUsedPercent) == .critical
    }

    static func label(state: DisplayState, thresholds: Thresholds, showsTokens: Bool) -> Label {
        let alert = isAlert(state: state, thresholds: thresholds)
        let muted = state.isMuted
        let textColor: NSColor = alert ? .systemRed : (muted ? .secondaryLabelColor : .labelColor)

        let s = state.snapshot
        // Someone who chose the local estimate without setting limits has no
        // percentages to wait for, so tokens are all there is.
        let onlyTokens = s?.isLocalEstimate == true && s?.fallbackReason == nil && s?.weeklyUsedPercent == nil && s?.sessionUsedPercent == nil
        let session = Formatting.amount(percent: s?.sessionUsedPercent, tokens: s?.sessionTokens, showsTokens: showsTokens || onlyTokens)
        let weekly = Formatting.amount(percent: s?.weeklyUsedPercent, tokens: s?.weeklyTokens, showsTokens: showsTokens || onlyTokens)
        let title = NSAttributedString(string: " S \(session)  W \(weekly)",
                                       attributes: [.font: font, .foregroundColor: textColor])
        return Label(icon: TortoiseIcon.menuBar(level: (state.snapshot?.weeklyUsedPercent ?? 0) / 100, color: alert ? .systemRed : nil, muted: muted), title: title, accessibility: accessibilityText(state: state, "Claude session \(session), weekly \(weekly)"))
    }

    /// The standard menu bar font, with fixed-width digits so the item
    /// doesn't change width as the numbers change.
    private static let font = NSFont.monospacedDigitSystemFont(
        ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular)

    private static func accessibilityText(state: DisplayState, _ core: String) -> String {
        switch state {
        case .loading: return "Claude usage loading"
        case .current: return core
        case .stale: return core + ", stale"
        case .unavailable: return "Claude usage unavailable"
        }
    }
}
