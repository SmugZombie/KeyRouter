import AppKit
import CoreGraphics
import IOKit.hid
import ServiceManagement

enum Permissions {
    /// Accessibility: needed to post synthetic CGEvents.
    static var postEvents: Bool { CGPreflightPostEventAccess() }
    static func requestPostEvents() { _ = CGRequestPostEventAccess() }

    static func openInputMonitoringSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
    }
    static func openAccessibilitySettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }
    private static func open(_ s: String) { if let u = URL(string: s) { NSWorkspace.shared.open(u) } }

    static var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                NSLog("KeyRouter: launch at login change failed: \(error)")
            }
        }
    }
}
