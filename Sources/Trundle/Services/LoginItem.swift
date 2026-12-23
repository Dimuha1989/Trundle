import Foundation
import ServiceManagement

/// Launch at login via SMAppService (macOS 13+). The system owns this
/// setting, so the app reads it back rather than storing its own copy.
enum LoginItem {
    enum Status: Equatable {
        case enabled, disabled, needsApproval, unavailable
    }

    static var status: Status {
        switch SMAppService.mainApp.status {
        case .enabled: return .enabled
        case .requiresApproval: return .needsApproval
        case .notRegistered: return .disabled
        case .notFound: return .unavailable
        @unknown default: return .unavailable
        }
    }

    /// Returns an error message, or nil on success.
    static func set(enabled: Bool) -> String? {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
