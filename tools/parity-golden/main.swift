// Prints the Mac parser's verdict for every config fixture, for the "mac" and the "windows" view of the
// "platforms" section. The Windows version (KeyRouter-Windows) runs its parser over the same fixtures and
// must produce the same lines, so a config means the same thing on both platforms.
//
// Run from this repo, with the Windows repo next to it:
//   F=../KeyRouter-Windows/tests/KeyRouter.Core.Tests/Fixtures
//   swiftc -O -o /tmp/parity-golden tools/parity-golden/main.swift \
//       Sources/KeyRouter/Config.swift Sources/KeyRouter/KeyTable.swift Sources/KeyRouter/Modifiers.swift
//   /tmp/parity-golden "$F" > "$F/expected-from-mac.tsv"
import Foundation
func kind(_ a: Action) -> String {
    switch a {
    case .keystroke: return "keystroke"
    case .media: return "media"
    case .appShortcut: return "app_shortcut"
    case .text: return "text"
    case .launch: return "launch"
    case .open: return "open"
    case .shell: return "shell"
    case .macro(let steps): return "macro(" + steps.map(kind).joined(separator: ",") + ")"
    case .delay: return "delay"
    case .layer(let l): return "layer:" + l
    case .toggleLayer(let l): return "toggle_layer:" + l
    case .swallow: return "none"
    }
}
let dir = CommandLine.arguments[1]
let files = try! FileManager.default.contentsOfDirectory(atPath: dir).filter { $0.hasSuffix(".json") }.sorted()
var out: [String] = []
for f in files {
    let data = FileManager.default.contents(atPath: dir + "/" + f)!
    for platform in ["mac", "windows"] {
        Config.platform = platform
        var line = "\(f)\t\(platform)\t"
        if let c = try? JSONDecoder().decode(Config.self, from: data) {
            var entries: [String] = []
            for (layer, map) in c.layers { for (k, a) in map { entries.append("\(layer)/\(k)=\(kind(a))") } }
            line += "valid pass=\(c.passThroughUnmapped) " + entries.sorted().joined(separator: ";")
        } else {
            line += "invalid"
        }
        out.append(line)
    }
}
print(out.joined(separator: "\n"))
