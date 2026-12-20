import AppKit
import SwiftUI

@main
struct KeyRouterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var router = HIDKeyboardRouter.shared

    var body: some Scene {
        MenuBarExtra {
            MenuView(router: router)
        } label: {
            Image(systemName: router.isActive && router.deviceConnected ? "keyboard.fill" : "keyboard")
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory) // menu bar only, no Dock icon
        HIDKeyboardRouter.shared.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        HIDKeyboardRouter.shared.deactivate() // the helper also releases the keyboard when this process goes away
    }
}

struct MenuView: View {
    @ObservedObject var router: HIDKeyboardRouter
    @State private var launchAtLogin = Permissions.launchAtLogin

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Circle()
                    .fill(router.isActive && router.deviceConnected ? Color.green : Color.secondary.opacity(0.5))
                    .frame(width: 9, height: 9)
                Text(router.status).font(.headline).lineLimit(2)
            }

            Picker("Keyboard", selection: Binding(get: { router.selectedID }, set: { router.select(id: $0) })) {
                Text("None").tag("none")
                if router.selectedID == "missing", let s = router.selection {
                    Text("\(s.name) (not connected)").tag("missing")
                }
                ForEach(router.keyboards) { kb in
                    Text(kb.label).tag(kb.id)
                }
            }

            if router.selectedIsBuiltIn {
                Label("This is the built-in keyboard. Keep pass-through on, or you could lock yourself out.",
                      systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
            }

            Toggle("Take over this keyboard", isOn: Binding(get: { router.enabled }, set: { router.setEnabled($0) }))
            Toggle("Learn mode (show key names, send nothing)", isOn: $router.learnOnly)

            GroupBox {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Last key").font(.caption).foregroundStyle(.secondary)
                        Text(router.lastKey).font(.system(.title3, design: .monospaced)).textSelection(.enabled)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("Layer").font(.caption).foregroundStyle(.secondary)
                        Text(router.activeLayer).font(.system(.title3, design: .monospaced))
                    }
                }
            }

            if router.learnOnly || !router.learnedKeys.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Keys seen in learn mode").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(router.learnedKeys.joined(separator: "\n"), forType: .string)
                        }
                        .disabled(router.learnedKeys.isEmpty)
                        Button("Clear") { router.clearLearnedKeys() }
                            .disabled(router.learnedKeys.isEmpty)
                    }
                    .font(.caption)
                    Text(router.learnedKeys.isEmpty ? "Press each key once…" : router.learnedKeys.joined(separator: "  "))
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let err = router.configError {
                Text(err).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }

            if router.helperNeedsApproval || router.helperNeedsInputMonitoring || !router.canPostEvents {
                VStack(alignment: .leading, spacing: 6) {
                    if router.helperNeedsApproval {
                        permissionRow("Background helper (to take over the keyboard)", button: "Approve…") {
                            router.approveHelper()
                        }
                    }
                    if router.helperNeedsInputMonitoring {
                        permissionRow("Input Monitoring for KeyRouterHelper") {
                            router.grantHelperInputMonitoring()
                        }
                        Text("Drag KeyRouterHelper from the Finder window into the list and switch it on, then click Check again.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if !router.canPostEvents {
                        permissionRow("Accessibility (to send keys)") {
                            Permissions.requestPostEvents()
                            Permissions.openAccessibilitySettings()
                        }
                    }
                    Button("Check again") { router.recheck() }
                        .font(.caption)
                }
            }

            HStack {
                Button("Edit Config…") { ConfigStore.revealInEditor() }
                Button("Reload Config") { router.reloadConfig() }
                Spacer()
                Button("Rescan") { router.refreshKeyboards() }
            }

            Toggle("Launch at login", isOn: Binding(get: { launchAtLogin }, set: {
                Permissions.launchAtLogin = $0
                launchAtLogin = Permissions.launchAtLogin
            }))

            Divider()
            HStack {
                Button("Quit KeyRouter") { NSApp.terminate(nil) }
                Spacer()
                if router.helperInstalled {
                    Button("Uninstall Helper") { router.uninstallHelper() }
                        .help("Turns KeyRouter off and removes its background helper")
                } else {
                    Text("Helper not installed").font(.caption).foregroundStyle(.secondary)
                        .help("It is installed when you turn on Take over this keyboard")
                }
            }
        }
        .padding(14)
        .frame(width: 360)
        .onAppear {
            router.refreshPermissions()
            router.refreshKeyboards()
        }
        // While the menu is open, pick up permission changes made in System Settings without a click.
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            router.refreshPermissions()
        }
    }

    private func permissionRow(_ title: String, button: String = "Grant…", action: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: "lock.fill").foregroundStyle(.orange)
            Text(title).font(.callout)
            Spacer()
            Button(button, action: action)
        }
    }
}
