import AppKit
import Combine
import SwiftUI

/// Owns the menu bar item and the panel that drops down from it.
@MainActor
final class StatusItemController: NSObject {
    private let store: UsageStore
    private let settings: AppSettings
    private let openSettings: () -> Void
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var panel: GlassPanel?
    private var monitors: [Any] = []
    private var cancellables: Set<AnyCancellable> = []
    private var closedAt = Date.distantPast

    init(store: UsageStore, settings: AppSettings, openSettings: @escaping () -> Void) {
        self.store = store
        self.settings = settings
        self.openSettings = openSettings
        super.init()

        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        item.button?.imagePosition = .imageLeading

        // objectWillChange fires before the value changes, so read it on
        // the next turn of the run loop.
        store.objectWillChange.merge(with: settings.objectWillChange)
            .debounce(for: .milliseconds(20), scheduler: RunLoop.main)
            .sink { [weak self] in self?.updateLabel() }
            .store(in: &cancellables)
        updateLabel()
    }

    private func updateLabel() {
        guard let button = item.button else { return }
        let label = LabelRenderer.label(state: store.displayState, thresholds: settings.thresholds, showsTokens: settings.showsTokens)
        button.image = label.icon
        button.attributedTitle = label.title
        button.setAccessibilityLabel(label.accessibility)
    }

    @objc private func toggle() {
        if panel != nil {
            closePopover()
        } else if Date().timeIntervalSince(closedAt) > 0.2 {
            // The click that closed the panel (focus loss) must not reopen it.
            showPopover()
        }
    }

    func showPopover() {
        guard panel == nil, let button = item.button, let buttonWindow = button.window else { return }

        let anchor = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let screen = buttonWindow.screen ?? NSScreen.main
        let panel = GlassPanel(anchor: anchor, screen: screen)
        panel.setContent(PopoverView(
            store: store,
            settings: settings,
            openSettings: { [weak self] in
                self?.closePopover()
                self?.openSettings()
            },
            onSize: { [weak panel] size in panel?.fit(size) }
        ))
        panel.onDismiss = { [weak self] in self?.closePopover() }
        self.panel = panel
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(nil)   // no focus ring until Tab is pressed
        button.highlight(true)

        // Clicks in other apps or on the desktop close it, like a system menu.
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            Task { @MainActor in self?.closePopover() }
        }) { monitors.append(monitor) }
    }

    private func closePopover() {
        guard let panel else { return }
        self.panel = nil
        closedAt = Date()
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        panel.onDismiss = nil
        panel.orderOut(nil)
        panel.contentView = nil
        item.button?.highlight(false)
    }
}
