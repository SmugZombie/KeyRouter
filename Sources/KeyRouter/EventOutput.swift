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
