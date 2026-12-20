import AppKit
import CoreGraphics

/// Posts synthetic keyboard events at the HID level, so they look like real keystrokes to the rest of the system.
final class EventOutput {
    /// Written into every event we post, so an event tap can recognize events that came from KeyRouter.
    static let marker: Int64 = 0x4B52_4F55 // "KROU"

    private let source = CGEventSource(stateID: .hidSystemState)

    func key(_ vk: CGKeyCode, down: Bool, flags: CGEventFlags, autorepeat: Bool = false) {
        guard let e = CGEvent(keyboardEventSource: source, virtualKey: vk, keyDown: down) else { return }
        e.flags = flags
        if autorepeat { e.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
        post(e)
    }

    /// A modifier changed: macOS represents this as a flagsChanged event carrying the new flags.
    func flagsChanged(_ vk: CGKeyCode, flags: CGEventFlags) {
        guard let e = CGEvent(keyboardEventSource: source, virtualKey: vk, keyDown: true) else { return }
        e.type = .flagsChanged
        e.flags = flags
        post(e)
    }

    func tap(_ combo: KeyCombo) {
        key(combo.virtualKey, down: true, flags: combo.flags)
        usleep(5_000)
        key(combo.virtualKey, down: false, flags: combo.flags)
    }

    /// Types arbitrary Unicode text, whatever the active keyboard layout. A newline is sent as Return.
    func type(_ text: String) {
        for ch in text {
            if ch == "\n" || ch == "\r\n" {
                tap(KeyCombo(virtualKey: 0x24, flags: []))
            } else {
                let utf16 = Array(String(ch).utf16)
                for down in [true, false] {
                    guard let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { continue }
                    e.flags = []
                    e.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: utf16)
                    post(e)
                }
            }
            usleep(3_000)
        }
    }

    /// A media key (NX_KEYTYPE_*), sent the way Apple keyboards send them: as a system-defined event.
    func media(_ key: Int32, down: Bool) {
        let state = down ? 0xA : 0xB
        guard let ev = NSEvent.otherEvent(
            with: .systemDefined, location: .zero,
            modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)),
            timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
            data1: Int(key) << 16 | state << 8, data2: -1
        ), let e = ev.cgEvent else { return }
        post(e)
    }

    private func post(_ e: CGEvent) {
        e.setIntegerValueField(.eventSourceUserData, value: Self.marker)
        e.post(tap: .cghidEventTap)
    }
}

/// Runs actions that fire once (text, macros, launching, shell) off the main thread, one at a time.
final class ActionRunner {
    private let queue = DispatchQueue(label: "KeyRouter.actions")
    private let output: EventOutput

    init(output: EventOutput) { self.output = output }

    func run(_ action: Action) {
        queue.async { [weak self] in self?.perform(action) }
    }

    private func perform(_ action: Action) {
        switch action {
        case .keystroke(let combo): output.tap(combo)
        case .media(let key):
            output.media(key, down: true)
            usleep(5_000)
            output.media(key, down: false)
        case .appShortcut(let app, let combo, let returnToPrevious):
            sendShortcut(combo, to: app, returnToPrevious: returnToPrevious)
        case .text(let s): output.type(s)
        case .delay(let ms): usleep(useconds_t(max(0, ms)) * 1000)
        case .macro(let steps): steps.forEach(perform)
        case .launch(let app): DispatchQueue.main.async { Self.launch(app) }
        case .open(let target):
            DispatchQueue.main.async {
                let url = target.contains("://") ? URL(string: target) : URL(fileURLWithPath: (target as NSString).expandingTildeInPath)
                if let url { NSWorkspace.shared.open(url) }
            }
        case .shell(let command):
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/zsh")
            p.arguments = ["-lc", command]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try? p.run()
        case .layer, .toggleLayer, .swallow:
            break
        }
    }

    /// Brings a running app to the front, sends it a shortcut, then switches back to the app that was in front.
    /// For apps whose shortcuts only work while they are focused, such as Teams' mute (cmd+shift+m).
    /// Does nothing when the app isn't running, so a mute button never starts Teams by accident.
    /// Runs on the action queue; app switching happens on the main thread.
    private func sendShortcut(_ combo: KeyCombo, to app: String, returnToPrevious: Bool) {
        var target: NSRunningApplication?
        var previous: NSRunningApplication?
        DispatchQueue.main.sync {
            target = Self.runningApp(app)
            previous = NSWorkspace.shared.frontmostApplication
        }
        guard let target, let targetURL = target.bundleURL else {
            NSLog("KeyRouter: app_shortcut: \(app) is not running")
            return
        }
        let alreadyFront = previous?.processIdentifier == target.processIdentifier
        if !alreadyFront {
            DispatchQueue.main.async { Self.activate(targetURL) }
            // Wait up to 1.5 s for it to come to the front.
            for _ in 0..<30 {
                usleep(50_000)
                var front = false
                DispatchQueue.main.sync { front = NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier }
                if front { break }
            }
            usleep(150_000) // let its window take focus
        }
        output.tap(combo)
        if returnToPrevious, !alreadyFront, let back = previous?.bundleURL {
            usleep(150_000)
            DispatchQueue.main.async { Self.activate(back) }
        }
    }

    /// Activating through Launch Services works from a background menu-bar app, unlike NSRunningApplication.activate.
    private static func activate(_ url: URL) {
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: cfg)
    }

    /// Finds a running app by bundle id ("com.microsoft.teams2"), name ("Microsoft Teams") or path.
    private static func runningApp(_ app: String) -> NSRunningApplication? {
        let apps = NSWorkspace.shared.runningApplications
        let path = (app as NSString).expandingTildeInPath
        let name = app.hasSuffix(".app") ? String(app.dropLast(4)) : app
        return apps.first { $0.bundleIdentifier?.caseInsensitiveCompare(app) == .orderedSame }
            ?? apps.first { $0.localizedName?.caseInsensitiveCompare(name) == .orderedSame }
            ?? apps.first { $0.bundleURL?.path == path }
    }

    private static func launch(_ app: String) {
        let ws = NSWorkspace.shared
        let url: URL?
        if app.hasPrefix("/") || app.hasPrefix("~") {
            url = URL(fileURLWithPath: (app as NSString).expandingTildeInPath)
        } else if app.contains("."), !app.contains(" "), let u = ws.urlForApplication(withBundleIdentifier: app) {
            url = u
        } else {
            let name = app.hasSuffix(".app") ? app : app + ".app"
            url = ["/Applications", "/System/Applications", "/System/Applications/Utilities", "/Applications/Utilities"]
                .map { URL(fileURLWithPath: $0).appendingPathComponent(name) }
                .first { FileManager.default.fileExists(atPath: $0.path) }
        }
        guard let url else { NSLog("KeyRouter: cannot find app \(app)"); return }
        ws.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}
