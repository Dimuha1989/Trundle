import AppKit

/// Plain AppKit entry point. The app owns its status item and popover panel
/// (see StatusItemController) instead of using MenuBarExtra, whose window
/// keeps stale heights and draws its own background behind the content.
@main
enum Main {
    @MainActor private static var delegate: AppDelegate?

    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        Self.delegate = delegate   // NSApplication holds its delegate weakly
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: StatusItemController?
    private var settingsWindow: SettingsWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = Self.makeMenu()

        let settings = AppSettings()
        let store = UsageStore(
            settings: settings,
            mockOverride: MockProvider.Scenario.fromLaunchArguments().map { MockProvider(scenario: $0) },
            testAlerts: ProcessInfo.processInfo.arguments.contains("--test-alerts")
        )
        let settingsWindow = SettingsWindowController(settings: settings)
        let statusItem = StatusItemController(store: store, settings: settings) {
            settingsWindow.show()
        }
        self.settingsWindow = settingsWindow
        self.statusItem = statusItem

        // For checking the UI: --show popover | settings
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "--show"), i + 1 < args.count {
            let what = args[i + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                switch what {
                case "popover": statusItem.showPopover()
                case "settings": settingsWindow.show()
                default: break
                }
            }
        }
    }

    /// Never visible (the app has no menu bar of its own), but it supplies
    /// the shortcuts text fields rely on, such as ⌘V.
    private static func makeMenu() -> NSMenu {
        let main = NSMenu()
        func submenu(_ title: String, _ items: [NSMenuItem]) {
            let parent = NSMenuItem()
            parent.submenu = NSMenu(title: title)
            items.forEach { parent.submenu?.addItem($0) }
            main.addItem(parent)
        }
        submenu("App", [
            NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"),
        ])
        submenu("Edit", [
            NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"),
            NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"),
            NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"),
            NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"),
            NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"),
        ])
        submenu("Window", [
            NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"),
        ])
        return main
    }
}
