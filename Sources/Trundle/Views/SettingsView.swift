import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @StateObject private var login = LoginItemModel()

    var body: some View {
        Form {
            Section("Data source") {
                Picker("Source", selection: $settings.providerMode) {
                    ForEach(ProviderMode.allCases) { Text($0.title).tag($0) }
                }
                Text(settings.providerMode.explanation)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if settings.providerMode == .auto || settings.providerMode == .local {
                Section("Local log limits (optional)") {
                    TokenLimitField(title: "Session (5 h) tokens", value: $settings.sessionTokenLimit)
                    TokenLimitField(title: "Weekly tokens", value: $settings.weeklyTokenLimit)
                    Text("Local logs only see Claude Code, not claude.ai chat, and can't know your real limit. Leave at 0 to show raw token counts; set a number to see a percentage against it.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section("Menu bar") {
                Picker("Show", selection: $settings.showsTokens) {
                    Text("Percentage").tag(false)
                    Text("Tokens").tag(true)
                }
                .pickerStyle(.segmented)
                Text(settings.showsTokens
                     ? "New tokens Claude has used on this Mac. Chats and other devices aren't included."
                     : "How much of your plan's limits you've used, everywhere.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Refresh") {
                Stepper(value: $settings.refreshMinutes, in: AppSettings.refreshRange) {
                    Text("Every \(settings.refreshMinutes) min")
                }
                Text("Also refreshes on wake from sleep. After repeated failures it waits longer between tries, up to 30 min.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Alerts and startup") {
                Toggle("Notify when a limit reaches red", isOn: $settings.notificationsEnabled)
                Toggle("Notify when a used-up session resets", isOn: $settings.notifySessionReset)
                Toggle("Notify when the week may run out early", isOn: $settings.notifyFastPace)
                Text("Each alert is sent once per session or week.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Launch at login", isOn: Binding(
                    get: { login.status == .enabled || login.status == .needsApproval },
                    set: { login.set(enabled: $0) }
                ))
                if login.status == .needsApproval {
                    HStack {
                        Text("Waiting for approval in System Settings.").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Open Login Items") { LoginItem.openSystemSettings() }.controlSize(.small)
                    }
                }
                if let error = login.error {
                    Text(error).font(.caption).foregroundStyle(.orange)
                }
            }

            Section("Colour thresholds") {
                Stepper(value: $settings.redThreshold, in: 10...100, step: 5) {
                    Text("Red at \(Int(settings.redThreshold))%")
                }
                Stepper(value: $settings.amberThreshold, in: 5...95, step: 5) {
                    Text("Amber at \(Int(settings.amberThreshold))%")
                }
                Text("The menu bar turns red when either count reaches the red level. Amber only colours the bars in the popover.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440, height: 620)
        .onAppear {
            login.reload()
        }
    }

}

@MainActor
private final class LoginItemModel: ObservableObject {
    @Published private(set) var status = LoginItem.status
    @Published private(set) var error: String?

    func reload() { status = LoginItem.status }

    func set(enabled: Bool) {
        error = LoginItem.set(enabled: enabled)
        reload()
    }
}

private struct TokenLimitField: View {
    let title: String
    @Binding var value: Int

    var body: some View {
        TextField(title, value: $value, format: .number)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
    }
}
