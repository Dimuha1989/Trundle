import Combine
import Foundation

@MainActor
final class UsageStore: ObservableObject {
    @Published private(set) var snapshot: UsageSnapshot?
    @Published private(set) var lastError: String?
    /// Why the real percentages are missing, if they are.
    @Published private(set) var problem: UsageError?
    private var signInWatch: Task<Void, Never>?
    @Published private(set) var isRefreshing = false
    /// Ticks once a minute so countdowns and the stale check stay current
    /// without a busy timer.
    @Published private(set) var now = Date()

    let settings: AppSettings
    let history: HistoryStore
    let tools: ToolUsageStore
    private let mockOverride: UsageProvider?
    private let local: LocalLogProvider
    private let claudeCode = ClaudeCodeProvider()
    private var clock: Timer?
    private var scheduler: RefreshScheduler?
    private let notifications: NotificationManager?
    private var cancellables: Set<AnyCancellable> = []
    private var refreshAgain = false
    private var lastRefreshSucceeded = false

    /// `mockOverride` (from `--mock-scenario`) replaces every real source.
    /// Mock mode sends no notifications unless `testAlerts` is set.
    init(settings: AppSettings, mockOverride: UsageProvider? = nil, testAlerts: Bool = false) {
        self.settings = settings
        self.mockOverride = mockOverride
        self.notifications = mockOverride == nil ? NotificationManager() : (testAlerts ? NotificationManager(defaults: nil) : nil)
        // Mock mode gets invented history and never touches the real file.
        self.history = mockOverride == nil
            ? HistoryStore(file: HistoryStore.defaultFile)
            : HistoryStore(file: nil, samples: HistoryStore.mockSamples())
        self.tools = mockOverride == nil ? ToolUsageStore() : ToolUsageStore(mock: ToolUsageStore.mockContents())
        self.local = LocalLogProvider(limits: settings.localLimits)

        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.now = Date() }
        }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        clock = timer

        // Switching source clears what is on screen so numbers from one
        // source are never shown as if they came from another.
        settings.$providerMode
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in self?.clearAndRefresh() }
            .store(in: &cancellables)

        settings.$sessionTokenLimit.combineLatest(settings.$weeklyTokenLimit)
            .dropFirst()
            .debounce(for: .milliseconds(400), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                Task {
                    await self.local.update(limits: self.settings.localLimits)
                    await self.refresh()
                }
            }
            .store(in: &cancellables)

        // The scheduler drives every periodic refresh: on start, every
        // interval, on wake, and with backoff after failures.
        let scheduler = RefreshScheduler(interval: settings.refreshInterval) { [weak self] in
            await self?.refresh() ?? false
        }
        self.scheduler = scheduler
        settings.$refreshMinutes
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] minutes in self?.scheduler?.update(interval: TimeInterval(minutes * 60)) }
            .store(in: &cancellables)

        // Ask for notification permission when the user turns alerts on.
        Publishers.Merge3(settings.$notificationsEnabled.dropFirst(), settings.$notifySessionReset.dropFirst(),
                          settings.$notifyFastPace.dropFirst())
            .filter { $0 }
            .sink { [weak self] _ in
                Task {
                    guard let self else { return }
                    if let notifications = self.notifications, await !notifications.requestAuthorization() {
                        self.settings.notificationsEnabled = false
                        self.settings.notifySessionReset = false
                        self.settings.notifyFastPace = false
                    }
                }
            }
            .store(in: &cancellables)

        // Alerts may already be on when the app first runs, e.g. with copied
        // settings. macOS asks once and ignores this if already answered.
        if let notifications, settings.alertOptions != AlertOptions() {
            Task { _ = await notifications.requestAuthorization() }
        }

        settings.$notifySessionReset
            .dropFirst()
            .filter { !$0 }
            .sink { [weak self] _ in self?.notifications?.cancelSessionResets() }
            .store(in: &cancellables)

        scheduler.start()
    }

    /// The Refresh button: refresh now and restart the interval from here.
    func refreshNow() { scheduler?.refreshNow() }

    var displayState: DisplayState {
        DisplayState.make(snapshot: snapshot, error: lastError, now: now, refreshInterval: settings.refreshInterval)
    }

    // MARK: - Refresh

    private var provider: UsageProvider {
        if let mockOverride { return mockOverride }
        switch settings.providerMode {
        case .local: return local
        case .claudeCode: return claudeCode
        case .auto: return FallbackProvider(primaryName: "Claude Code", primary: claudeCode, fallback: local)
        }
    }

    private func clearAndRefresh() {
        snapshot = nil
        lastError = nil
        Task { await refresh() }
    }

    /// Adds this Mac's token counts to figures that come without them.
    private func withTokens(_ s: UsageSnapshot) -> UsageSnapshot {
        guard !s.isLocalEstimate else { return s }
        var s = s
        s.sessionTokens = tools.newTokens(since: s.sessionResetsAt?.addingTimeInterval(-LocalLogProvider.sessionLength))
        s.weeklyTokens = tools.newTokens(since: s.weeklyResetsAt?.addingTimeInterval(-HistoryWeek.length))
        return s
    }

    /// Starts Claude Code's sign-in, then checks every few seconds for ten
    /// minutes so the percentages come back by themselves.
    func signIn() {
        claudeCode.openSignIn()
        signInWatch?.cancel()
        signInWatch = Task { [weak self] in
            for _ in 0..<60 {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                guard !Task.isCancelled, let self, self.problem == .claudeCodeSignedOut else { return }
                await self.refresh()
            }
        }
    }

    /// Returns true when the latest fetch succeeded (used for backoff).
    @discardableResult
    func refresh() async -> Bool {
        // A request that arrives mid-refresh (e.g. a settings change) runs
        // once more afterwards instead of being dropped.
        guard !isRefreshing else { refreshAgain = true; return lastRefreshSucceeded }
        isRefreshing = true
        repeat {
            refreshAgain = false
            let mode = settings.providerMode
            do {
                let result = try await provider.fetch()
                guard mode == settings.providerMode else { continue }
                snapshot = withTokens(result)
                problem = result.fallbackReason
                history.record(result)
                lastError = nil
                lastRefreshSucceeded = true
            } catch {
                guard mode == settings.providerMode else { continue }
                // Keep the last good snapshot so the UI can show it, clearly labelled.
                lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                problem = error as? UsageError
                lastRefreshSucceeded = false
            }
        } while refreshAgain
        isRefreshing = false
        now = Date()
        Task {
            await tools.refresh(weeks: history.weeks)
            if let snapshot { self.snapshot = withTokens(snapshot) }
        }
        notifications?.process(state: displayState, red: settings.redThreshold, options: settings.alertOptions)
        return lastRefreshSucceeded
    }
}
