import Foundation
import ServiceManagement

/// Pure mirror of `SMAppService.Status` so status handling can be tested.
enum LaunchAtLoginStatus: Equatable {
    case enabled
    case notRegistered
    case requiresApproval
    case notFound

    init(_ status: SMAppService.Status) {
        switch status {
        case .enabled:
            self = .enabled
        case .notRegistered:
            self = .notRegistered
        case .requiresApproval:
            self = .requiresApproval
        case .notFound:
            self = .notFound
        @unknown default:
            self = .notFound
        }
    }

    var isEnabled: Bool {
        self == .enabled
    }

    /// Whether an enable request is effectively active after registration.
    var enablingSucceeded: Bool {
        self == .enabled
    }

    /// Whether disabling leaves login launch inactive.
    var disablingSucceeded: Bool {
        self != .enabled
    }
}

enum LaunchAtLogin {
    static var isEnabled: Bool {
        LaunchAtLoginStatus(SMAppService.mainApp.status).isEnabled
    }

    static var status: LaunchAtLoginStatus {
        LaunchAtLoginStatus(SMAppService.mainApp.status)
    }

    @discardableResult
    static func set(_ enabled: Bool) -> Bool {
        let service = SMAppService.mainApp
        let current = LaunchAtLoginStatus(service.status)

        if enabled {
            switch current {
            case .enabled:
                return true
            case .requiresApproval:
                Log.write("launch at login requires approval in System Settings")
                SMAppService.openSystemSettingsLoginItems()
                return false
            case .notRegistered, .notFound:
                do {
                    try service.register()
                    let updated = LaunchAtLoginStatus(service.status)
                    if updated == .requiresApproval {
                        Log.write("launch at login requires approval in System Settings")
                        SMAppService.openSystemSettingsLoginItems()
                    } else if !updated.enablingSucceeded {
                        Log.write("launch at login not enabled after register")
                    }
                    return updated.enablingSucceeded
                } catch {
                    Log.write("launch at login failed: \(error)")
                    return false
                }
            }
        } else {
            switch current {
            case .notRegistered, .notFound:
                return true
            case .enabled, .requiresApproval:
                do {
                    try service.unregister()
                    return LaunchAtLoginStatus(service.status).disablingSucceeded
                } catch {
                    Log.write("launch at login failed: \(error)")
                    return false
                }
            }
        }
    }
}
