import CoreGraphics

enum Modifiers {
    static let generic: CGEventFlags = [.maskControl, .maskAlternate, .maskShift, .maskCommand]

    // Device-dependent (left/right) bits from IOLLEvent.h. Some apps read these.
    private static let lCtrl: UInt64 = 0x0000_0001, lShift: UInt64 = 0x0000_0002, rShift: UInt64 = 0x0000_0004
    private static let lCmd: UInt64 = 0x0000_0008, rCmd: UInt64 = 0x0000_0010
    private static let lAlt: UInt64 = 0x0000_0020, rAlt: UInt64 = 0x0000_0040, rCtrl: UInt64 = 0x0000_2000

    static func isModifier(_ usage: UInt32) -> Bool { (0xE0...0xE7).contains(usage) }

    private static func bits(forUsage usage: UInt32) -> (CGEventFlags, UInt64)? {
        switch usage {
        case 0xE0: return (.maskControl, lCtrl)
        case 0xE1: return (.maskShift, lShift)
        case 0xE2: return (.maskAlternate, lAlt)
        case 0xE3: return (.maskCommand, lCmd)
        case 0xE4: return (.maskControl, rCtrl)
        case 0xE5: return (.maskShift, rShift)
        case 0xE6: return (.maskAlternate, rAlt)
        case 0xE7: return (.maskCommand, rCmd)
        default: return nil
        }
    }

    /// Full flags (generic and left/right bits) for a set of held modifier usages.
    static func flags(forUsages usages: Set<UInt32>) -> CGEventFlags {
        var raw: UInt64 = 0
        for u in usages {
            if let (f, dev) = bits(forUsage: u) { raw |= f.rawValue | dev }
        }
        return CGEventFlags(rawValue: raw)
    }

    /// Only ctrl/alt/shift/cmd, with no side information. Used for chord lookups.
    static func genericFlags(forUsages usages: Set<UInt32>) -> CGEventFlags {
        flags(forUsages: usages).intersection(generic)
    }

    /// Adds left-side device bits so synthesized combos look like real left-hand modifiers.
    static func withLeftDeviceBits(_ f: CGEventFlags) -> CGEventFlags {
        var raw = f.rawValue
        if f.contains(.maskControl) { raw |= lCtrl }
        if f.contains(.maskShift) { raw |= lShift }
        if f.contains(.maskAlternate) { raw |= lAlt }
        if f.contains(.maskCommand) { raw |= lCmd }
        return CGEventFlags(rawValue: raw)
    }

    static func parse(_ word: String) -> CGEventFlags? {
        switch word.lowercased() {
        case "ctrl", "control", "^": return .maskControl
        case "alt", "opt", "option", "⌥": return .maskAlternate
        case "shift", "⇧": return .maskShift
        case "cmd", "command", "⌘": return .maskCommand
        default: return nil
        }
    }

    /// Canonical prefix such as "ctrl+alt+shift+cmd+" (always in this order).
    static func prefix(_ f: CGEventFlags) -> String {
        var s = ""
        if f.contains(.maskControl) { s += "ctrl+" }
        if f.contains(.maskAlternate) { s += "alt+" }
        if f.contains(.maskShift) { s += "shift+" }
        if f.contains(.maskCommand) { s += "cmd+" }
        return s
    }
}
