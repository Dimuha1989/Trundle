import AppKit
import Foundation

/// Schedules refreshes: every refresh interval, on wake from sleep, and with
/// exponential backoff after repeated failures. One timer at a time, with
/// generous tolerance so macOS can coalesce wake-ups.
@MainActor
final class RefreshScheduler {
    nonisolated static let maxBackoff: TimeInterval = 30 * 60
    /// Give Wi-Fi a moment to reconnect after wake before fetching.
    static let wakeDelay: TimeInterval = 5

    private let action: () async -> Bool
    private var interval: TimeInterval
    private var failures = 0
    private var timer: Timer?
    private var wakeObserver: NSObjectProtocol?

    /// `action` performs a refresh and returns true on success.
    init(interval: TimeInterval, action: @escaping () async -> Bool) {
        self.interval = interval
        self.action = action
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.schedule(after: Self.wakeDelay) }
        }
    }

    deinit {
        timer?.invalidate()
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
    }

    func start() { schedule(after: 0) }

    func update(interval: TimeInterval) {
        guard interval != self.interval else { return }
        self.interval = interval
        schedule(after: Self.nextDelay(interval: interval, failures: failures))
    }

    /// Run a refresh now (e.g. the Refresh button) and reschedule from here.
    func refreshNow() { schedule(after: 0) }

    private func schedule(after delay: TimeInterval) {
        timer?.invalidate()
        let t = Timer(timeInterval: max(delay, 0.01), repeats: false) { [weak self] _ in
            Task { @MainActor in await self?.fire() }
        }
        t.tolerance = min(60, max(1, delay * 0.1))
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func fire() async {
        let ok = await action()
        failures = ok ? 0 : failures + 1
        schedule(after: Self.nextDelay(interval: interval, failures: failures))
    }

    /// Pure so it can be unit tested: the normal interval after a success,
    /// doubling per consecutive failure, capped at 30 minutes (but never
    /// shorter than the normal interval).
    nonisolated static func nextDelay(interval: TimeInterval, failures: Int) -> TimeInterval {
        guard failures > 0 else { return interval }
        let backoff = interval * pow(2, Double(min(failures, 10)))
        return max(interval, min(backoff, maxBackoff))
    }
}
