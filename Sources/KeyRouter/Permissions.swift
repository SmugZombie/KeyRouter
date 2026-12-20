import AppKit
import ApplicationServices
import CoreGraphics
import IOKit.hid
import ServiceManagement

enum Permissions {
    /// Accessibility: needed to post synthetic CGEvents. System Settings lists it under Accessibility
    /// ("Device Control and Data Access" on newer macOS). AXIsProcessTrusted reflects a change at once,
    /// while CGPreflightPostEventAccess can keep its first answer for the life of the process, so ask both.
    static var postEvents: Bool { AXIsProcessTrusted() || CGPreflightPostEventAccess() }

    /// Adds KeyRouter (this exact app) to the Accessibility list and shows macOS's prompt.
    static func requestPostEvents() {
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
        _ = CGRequestPostEventAccess()
    }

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
