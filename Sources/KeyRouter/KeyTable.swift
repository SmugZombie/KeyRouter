import CoreGraphics
import Foundation

/// One physical key: its HID usage (Keyboard/Keypad page 0x07) and, if macOS has one,
/// the virtual key code used to synthesize it with CGEvent.
struct KeyDef {
    let name: String            // canonical lowercase name used in config.json
    let hidUsage: UInt32
    let virtualKey: CGKeyCode?  // nil = macOS has no virtual key for it (still mappable as a source key)
    var auxKey: Int32? = nil    // for consumer keys: the NX_KEYTYPE_* media key used to pass it through
}

enum KeyTable {
    static let all: [KeyDef] = build()
    static let byName: [String: KeyDef] = Dictionary(all.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
    static let byUsage: [UInt32: KeyDef] = Dictionary(all.map { ($0.hidUsage, $0) }, uniquingKeysWith: { a, _ in a })

    static let aliases: [String: String] = [
        "enter": "return", "esc": "escape", "delete": "backspace", "bksp": "backspace",
        "del": "forward_delete", "capslock": "caps_lock", "pgup": "page_up", "pgdn": "page_down",
        "ins": "insert", "spacebar": "space",
        "ctrl": "left_ctrl", "control": "left_ctrl", "shift": "left_shift",
        "alt": "left_alt", "opt": "left_alt", "option": "left_alt",
        "cmd": "left_cmd", "command": "left_cmd",
        "-": "minus", "=": "equal", "[": "left_bracket", "]": "right_bracket", "\\": "backslash",
        ";": "semicolon", "'": "quote", "`": "grave", ",": "comma", ".": "period", "/": "slash",
    ]

    /// Consumer-page (0x0C) usages are stored as consumerTag | usage, to keep them apart from keyboard usages.
    static let consumerTag: UInt32 = 0x000C_0000
    /// Windows scan-code names are stored as scanTag | code. No Mac keyboard produces these.
    static let scanTag: UInt32 = 0xFFFE_0000

    /// Name shown in learn mode and used as the config key.
    /// Unknown usages become "hid_0xNN" (keyboard page) or "consumer_0xNN" (media keys, knobs).
    static func name(forUsage usage: UInt32) -> String {
        if let def = byUsage[usage] { return def.name }
        if usage & 0xFFFF_0000 == consumerTag { return String(format: "consumer_0x%02x", usage & 0xFFFF) }
        return String(format: "hid_0x%02x", usage)
    }

    /// Resolves a config name (including aliases and "hid_0xNN") to a key.
    static func resolve(_ raw: String) -> KeyDef? {
        let lower = raw.lowercased()
        let name = aliases[lower] ?? lower
        if let def = byName[name] { return def }
        if name.hasPrefix("hid_0x"), let usage = UInt32(name.dropFirst(6), radix: 16) {
            return KeyDef(name: KeyTable.name(forUsage: usage), hidUsage: usage, virtualKey: byUsage[usage]?.virtualKey)
        }
        // Windows names unnamed keys by scan code ("scan_0x5f", "scan_0xe05f"). Accepted so a config shared
        // with Windows still loads; such a key never matches on a Mac.
        if name.hasPrefix("scan_0x"), let code = UInt32(name.dropFirst(7), radix: 16), code <= 0xFFFF {
            return KeyDef(name: String(format: "scan_0x%02x", code), hidUsage: scanTag | code, virtualKey: nil)
        }
        if name.hasPrefix("consumer_0x"), let usage = UInt32(name.dropFirst(11), radix: 16) {
            let tagged = consumerTag | usage
            return byUsage[tagged] ?? KeyDef(name: KeyTable.name(forUsage: tagged), hidUsage: tagged, virtualKey: nil)
        }
        return nil
    }

    private static func build() -> [KeyDef] {
        var d: [KeyDef] = []
        func add(_ n: String, _ u: UInt32, _ vk: CGKeyCode?) { d.append(KeyDef(name: n, hidUsage: u, virtualKey: vk)) }

        // Letters a–z: HID 0x04–0x1D
        let letterVK: [CGKeyCode] = [0x00, 0x0B, 0x08, 0x02, 0x0E, 0x03, 0x05, 0x04, 0x22, 0x26, 0x28, 0x25, 0x2E,
                                     0x2D, 0x1F, 0x23, 0x0C, 0x0F, 0x01, 0x11, 0x20, 0x09, 0x0D, 0x07, 0x10, 0x06]
        for (i, vk) in letterVK.enumerated() {
            add(String(UnicodeScalar(UInt8(97 + i))), 0x04 + UInt32(i), vk)
        }
        // Digits 1–9, 0: HID 0x1E–0x27
        let digitVK: [CGKeyCode] = [0x12, 0x13, 0x14, 0x15, 0x17, 0x16, 0x1A, 0x1C, 0x19, 0x1D]
        for (i, vk) in digitVK.enumerated() {
            add(i == 9 ? "0" : String(i + 1), 0x1E + UInt32(i), vk)
        }

        add("return", 0x28, 0x24)
        add("escape", 0x29, 0x35)
        add("backspace", 0x2A, 0x33)
        add("tab", 0x2B, 0x30)
        add("space", 0x2C, 0x31)
        add("minus", 0x2D, 0x1B)
        add("equal", 0x2E, 0x18)
        add("left_bracket", 0x2F, 0x21)
        add("right_bracket", 0x30, 0x1E)
        add("backslash", 0x31, 0x2A)
        add("non_us_hash", 0x32, 0x2A)
        add("semicolon", 0x33, 0x29)
        add("quote", 0x34, 0x27)
        add("grave", 0x35, 0x32)
        add("comma", 0x36, 0x2B)
        add("period", 0x37, 0x2F)
        add("slash", 0x38, 0x2C)
        add("caps_lock", 0x39, 0x39)

        // F1–F12: HID 0x3A–0x45
        let fVK: [CGKeyCode] = [0x7A, 0x78, 0x63, 0x76, 0x60, 0x61, 0x62, 0x64, 0x65, 0x6D, 0x67, 0x6F]
        for (i, vk) in fVK.enumerated() { add("f\(i + 1)", 0x3A + UInt32(i), vk) }

        // PC keys, mapped the way macOS treats them on PC keyboards
        add("print_screen", 0x46, 0x69)   // F13
        add("scroll_lock", 0x47, 0x6B)    // F14
        add("pause", 0x48, 0x71)          // F15
        add("insert", 0x49, 0x72)         // Help
        add("home", 0x4A, 0x73)
        add("page_up", 0x4B, 0x74)
        add("forward_delete", 0x4C, 0x75)
        add("end", 0x4D, 0x77)
        add("page_down", 0x4E, 0x79)
        add("right", 0x4F, 0x7C)
        add("left", 0x50, 0x7B)
        add("down", 0x51, 0x7D)
        add("up", 0x52, 0x7E)

        // Keypad
        add("num_lock", 0x53, 0x47)       // Keypad Clear
        add("kp_divide", 0x54, 0x4B)
        add("kp_multiply", 0x55, 0x43)
        add("kp_minus", 0x56, 0x4E)
        add("kp_plus", 0x57, 0x45)
        add("kp_enter", 0x58, 0x4C)
        let kpVK: [CGKeyCode] = [0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59, 0x5B, 0x5C]
        for (i, vk) in kpVK.enumerated() { add("kp_\(i + 1)", 0x59 + UInt32(i), vk) }
        add("kp_0", 0x62, 0x52)
        add("kp_decimal", 0x63, 0x41)
        add("non_us_backslash", 0x64, 0x0A)  // ISO § key
        add("application", 0x65, nil)
        add("power", 0x66, nil)
        add("kp_equal", 0x67, 0x51)

        // F13–F24: HID 0x68–0x73 (macOS has virtual keys up to F20)
        let f13VK: [CGKeyCode?] = [0x69, 0x6B, 0x71, 0x6A, 0x40, 0x4F, 0x50, 0x5A, nil, nil, nil, nil]
        for (i, vk) in f13VK.enumerated() { add("f\(13 + i)", 0x68 + UInt32(i), vk) }

        // Volume keys on the keyboard page. Sent as media keys, since a CGEvent with these key codes
        // does not change the volume.
        d.append(KeyDef(name: "mute", hidUsage: 0x7F, virtualKey: 0x4A, auxKey: 7))
        d.append(KeyDef(name: "volume_up", hidUsage: 0x80, virtualKey: 0x48, auxKey: 0))
        d.append(KeyDef(name: "volume_down", hidUsage: 0x81, virtualKey: 0x49, auxKey: 1))

        // Modifiers: HID 0xE0–0xE7
        add("left_ctrl", 0xE0, 0x3B)
        add("left_shift", 0xE1, 0x38)
        add("left_alt", 0xE2, 0x3A)
        add("left_cmd", 0xE3, 0x37)
        add("right_ctrl", 0xE4, 0x3E)
        add("right_shift", 0xE5, 0x3C)
        add("right_alt", 0xE6, 0x3D)
        add("right_cmd", 0xE7, 0x36)
        // Consumer page (0x0C): media keys and volume knobs. Passed through as macOS media keys.
        func media(_ n: String, _ u: UInt32, _ aux: Int32) {
            d.append(KeyDef(name: n, hidUsage: consumerTag | u, virtualKey: nil, auxKey: aux))
        }
        media("media_volume_up", 0xE9, 0)       // NX_KEYTYPE_SOUND_UP
        media("media_volume_down", 0xEA, 1)     // NX_KEYTYPE_SOUND_DOWN
        media("media_mute", 0xE2, 7)            // NX_KEYTYPE_MUTE
        media("media_play_pause", 0xCD, 16)     // NX_KEYTYPE_PLAY
        media("media_next", 0xB5, 17)           // NX_KEYTYPE_NEXT
        media("media_previous", 0xB6, 18)       // NX_KEYTYPE_PREVIOUS
        media("media_fast_forward", 0xB3, 19)   // NX_KEYTYPE_FAST
        media("media_rewind", 0xB4, 20)         // NX_KEYTYPE_REWIND
        media("brightness_up", 0x6F, 2)         // NX_KEYTYPE_BRIGHTNESS_UP
        media("brightness_down", 0x70, 3)       // NX_KEYTYPE_BRIGHTNESS_DOWN
        return d
    }
}
