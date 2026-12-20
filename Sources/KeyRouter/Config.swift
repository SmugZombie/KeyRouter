import AppKit
import CoreGraphics
import Foundation

struct ConfigError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// An output key plus modifiers, e.g. "cmd+shift+4".
struct KeyCombo {
    let virtualKey: CGKeyCode
    let flags: CGEventFlags

    static func parse(_ text: String) throws -> KeyCombo {
        let (flags, key) = try splitChord(text)
        guard let vk = key.virtualKey else {
            throw ConfigError(message: "\"\(key.name)\" can be read from the keyboard but macOS cannot send it")
        }
        return KeyCombo(virtualKey: vk, flags: Modifiers.withLeftDeviceBits(flags))
    }
}

/// Splits "ctrl+shift+a" into (modifiers, key). A lone modifier name such as "cmd" is the key itself.
func splitChord(_ text: String) throws -> (CGEventFlags, KeyDef) {
    let parts = text.split(separator: "+", omittingEmptySubsequences: false).map {
        $0.trimmingCharacters(in: .whitespaces)
    }
    guard let last = parts.last, !last.isEmpty else { throw ConfigError(message: "Empty key in \"\(text)\"") }
    var flags: CGEventFlags = []
    for word in parts.dropLast() {
        guard let f = Modifiers.parse(word) else { throw ConfigError(message: "Unknown modifier \"\(word)\" in \"\(text)\"") }
        flags.insert(f)
    }
    guard let key = KeyTable.resolve(last) else { throw ConfigError(message: "Unknown key \"\(last)\" in \"\(text)\"") }
    return (flags, key)
}

/// What a source key does.
indirect enum Action {
    case keystroke(KeyCombo)
    case media(Int32)          // a media key (NX_KEYTYPE_*): mute, volume, play/pause, next, brightness…
    case appShortcut(app: String, combo: KeyCombo, returnToPrevious: Bool)
    case text(String)
    case launch(String)        // app path, bundle id or app name
    case open(String)          // URL or file path
    case shell(String)
    case macro([Action])
    case delay(Int)            // ms, only meaningful inside a macro
    case layer(String)         // momentary layer while held
    case toggleLayer(String)
    case swallow               // do nothing
}

extension Action: Decodable {
    private enum K: String, CodingKey { case type, key, text, app, url, command, steps, ms, layer, returnToPrevious = "return" }

    /// A key string as an output: a media key name ("media_mute", "volume_up") becomes a media key,
    /// anything else a keystroke ("cmd+shift+m").
    static func output(_ s: String) throws -> Action {
        let (flags, key) = try splitChord(s)
        if let aux = key.auxKey {
            guard flags.isEmpty else { throw ConfigError(message: "Media key \"\(key.name)\" can't be combined with modifiers in \"\(s)\"") }
            return .media(aux)
        }
        return .keystroke(try KeyCombo.parse(s))
    }

    init(from decoder: Decoder) throws {
        // Shorthand: "cmd+c" means a keystroke.
        if let s = try? decoder.singleValueContainer().decode(String.self) {
            self = try Action.output(s)
            return
        }
        let c = try decoder.container(keyedBy: K.self)
        let type = try c.decode(String.self, forKey: .type)
        switch type {
        case "keystroke", "media": self = try Action.output(try c.decode(String.self, forKey: .key))
        case "app_shortcut":
            self = .appShortcut(app: try c.decode(String.self, forKey: .app),
                                combo: try KeyCombo.parse(try c.decode(String.self, forKey: .key)),
                                returnToPrevious: try c.decodeIfPresent(Bool.self, forKey: .returnToPrevious) ?? true)
        case "text": self = .text(try c.decode(String.self, forKey: .text))
        case "launch": self = .launch(try c.decode(String.self, forKey: .app))
        case "open": self = .open(try c.decode(String.self, forKey: .url))
        case "shell": self = .shell(try c.decode(String.self, forKey: .command))
        case "macro": self = .macro(try c.decode([Action].self, forKey: .steps))
        case "delay": self = .delay(try c.decode(Int.self, forKey: .ms))
        case "layer": self = .layer(try c.decode(String.self, forKey: .layer))
        case "toggle_layer": self = .toggleLayer(try c.decode(String.self, forKey: .layer))
        case "none": self = .swallow
        default:
            throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "Unknown action type \"\(type)\"")
        }
    }
}

struct Config {
    var passThroughUnmapped = true
    /// layer name → (canonical source chord, such as "shift+f1" or "caps_lock") → action
    var layers: [String: [String: Action]] = [:]

    static let empty = Config()
}

extension Config: Decodable {
    private enum K: String, CodingKey { case passThroughUnmapped, mappings, layers }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        passThroughUnmapped = try c.decodeIfPresent(Bool.self, forKey: .passThroughUnmapped) ?? true
        var raw = try c.decodeIfPresent([String: [String: Action]].self, forKey: .layers) ?? [:]
        if let base = try c.decodeIfPresent([String: Action].self, forKey: .mappings) {
            raw["base", default: [:]].merge(base) { existing, _ in existing }
        }
        for (layer, map) in raw {
            var canon: [String: Action] = [:]
            for (source, action) in map {
                let (flags, key) = try splitChord(source)
                canon[Modifiers.prefix(flags) + key.name] = action
            }
            layers[layer] = canon
        }
    }
}

enum ConfigStore {
    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("KeyRouter", isDirectory: true)
    }
    static var fileURL: URL { directory.appendingPathComponent("config.json") }
    static var learnedKeysURL: URL { directory.appendingPathComponent("learned-keys.txt") }

    /// The key names seen in learn mode, one per line, so they can be copied into the config.
    static func saveLearnedKeys(_ names: [String]) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? (names.joined(separator: "\n") + (names.isEmpty ? "" : "\n")).write(to: learnedKeysURL, atomically: true, encoding: .utf8)
    }

    static func load() throws -> Config {
        try ensureExists()
        let data = try Data(contentsOf: fileURL)
        do {
            return try JSONDecoder().decode(Config.self, from: data)
        } catch let e as DecodingError {
            throw ConfigError(message: describe(e))
        }
    }

    static func ensureExists() throws {
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try defaultConfig.data(using: .utf8)!.write(to: fileURL)
        }
    }

    static func revealInEditor() {
        try? ensureExists()
        NSWorkspace.shared.open(fileURL)
    }

    private static func describe(_ e: DecodingError) -> String {
        func path(_ c: DecodingError.Context) -> String {
            c.codingPath.map(\.stringValue).joined(separator: ".")
        }
        switch e {
        case .dataCorrupted(let c):
            if let underlying = c.underlyingError as? ConfigError { return "\(path(c)): \(underlying.message)" }
            return "\(path(c)): \(c.debugDescription)"
        case .keyNotFound(let k, let c): return "\(path(c)): missing \"\(k.stringValue)\""
        case .typeMismatch(_, let c), .valueNotFound(_, let c): return "\(path(c)): \(c.debugDescription)"
        @unknown default: return e.localizedDescription
        }
    }

    static let defaultConfig = """
    {
      "passThroughUnmapped": true,
      "layers": {
        "base": {
          "f1": "cmd+c",
          "f2": "cmd+v",
          "shift+f1": "cmd+shift+4",
          "f3": { "type": "launch", "app": "com.apple.Safari" },
          "f4": { "type": "open", "url": "https://developer.apple.com" },
          "f5": { "type": "text", "text": "Best regards,\\n" },
          "f6": { "type": "shell", "command": "say 'Hello from KeyRouter'" },
          "f7": { "type": "macro", "steps": [
            "cmd+space",
            { "type": "delay", "ms": 200 },
            { "type": "text", "text": "Terminal" },
            { "type": "delay", "ms": 100 },
            "return"
          ] },
          "caps_lock": { "type": "layer", "layer": "nav" },
          "pause": { "type": "toggle_layer", "layer": "nav" }
        },
        "nav": {
          "h": "left",
          "j": "down",
          "k": "up",
          "l": "right",
          "u": "page_up",
          "d": "page_down",
          "q": { "type": "none" }
        }
      }
    }

    """
}
