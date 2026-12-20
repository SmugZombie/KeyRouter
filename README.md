# KeyRouter

A macOS menu-bar app that takes over **one specific keyboard** and remaps its keys. All other keyboards keep working normally.

Website: https://smugzombie.github.io/KeyRouter/ · **[Guide: every key, action and recipe](GUIDE.md)** (for example a Teams mute button)

**On Windows?** [KeyRouter for Windows](https://github.com/SmugZombie/KeyRouter-Windows) (preview) uses the same config file, so you can copy it between a Mac and a PC. See [Sharing a config with Windows](GUIDE.md#sharing-a-config-with-windows).

How it works:

1. macOS only lets **root** seize a keyboard, so KeyRouter has two parts:
   - **KeyRouterHelper**, a launchd daemon inside the app bundle (registered with `SMAppService.daemon`), runs as root. It matches the keyboard with `IOHIDManager` by VendorID and ProductID (plus LocationID when two identical keyboards are connected), opens it with `kIOHIDOptionsTypeSeizeDevice` so its keystrokes no longer reach the system, and forwards each HID usage to the app over XPC.
   - **KeyRouter.app**, the menu-bar app, runs as you. It looks each key up in your config, handles layers, and posts the output with `CGEvent(...).post(tap: .cghidEventTap)`.
2. The helper only accepts connections from `com.omnilabs.KeyRouter` signed with the same Team ID as itself. When the app quits or crashes, the helper releases the keyboard at once.
3. Keyboard keys (usage page 0x07) and Consumer Control keys (page 0x0C: media keys, volume knobs) are forwarded. Unmapped media keys are passed through as macOS media keys.

A `CGEventTap` alone can't do this reliably, because events at that level don't say which physical keyboard sent them.

## Download

Get the notarized app from [Releases](https://github.com/SmugZombie/KeyRouter/releases/latest): unzip `KeyRouter-<version>.zip`, move **KeyRouter.app** to `/Applications`, open it, and follow [First run](#first-run). Requires macOS 13 or later.

For Windows, see [KeyRouter for Windows](https://github.com/SmugZombie/KeyRouter-Windows).

## Build

To build it yourself, you need macOS 13 or later, Xcode, and a **developer signing identity** (Developer ID Application or Apple Development). The helper refuses ad-hoc signed callers, so ad-hoc builds don't work.

```bash
./build-app.sh            # build into build/KeyRouter.app
./build-app.sh install    # build, copy to /Applications, relaunch
./build-app.sh release    # notarized build and zip for a GitHub release (see the script for setup)
```

The script picks the first Developer ID Application identity, then the first Apple Development one. To choose one:

```bash
SIGN_IDENTITY="Apple Development: Your Name (TEAMID)" ./build-app.sh install
```

Run it from `/Applications`: the daemon is registered at the app's location. After a rebuild, the app notices the helper binary changed and restarts the helper by itself. A stable signing identity keeps the permissions across rebuilds.

To change the bundle id, edit `Resources/Info.plist`, `Resources/LaunchDaemons/*.plist`, `HelperConstants` in `Sources/KeyRouterShared/HelperProtocol.swift` and the `--identifier` in `build-app.sh`. The app runs without the sandbox and is meant to be distributed outside the App Store.

The icon is drawn by `tools/make-icon.swift`; run `swift tools/make-icon.swift` to regenerate `Resources/AppIcon.icns`.

## First run

1. Click the keyboard icon in the menu bar, choose your keyboard in **Keyboard**, and turn on **Take over this keyboard**.
2. **Approve the helper:** click **Approve…** and turn on KeyRouter under *System Settings → General → Login Items & Extensions → Allow in the Background*.
3. **Input Monitoring for the helper:** click **Grant…** next to "Input Monitoring for KeyRouterHelper". Drag `KeyRouterHelper` from the Finder window that opens into the Input Monitoring list (or add `/Applications/KeyRouter.app/Contents/MacOS/KeyRouterHelper` with **+**) and switch it on.
4. **Accessibility** (to send keys): click **Grant…** and switch on KeyRouter.
5. Click **Check again**. The status should read **Routing <keyboard>**.
6. Turn on **Learn mode** and press keys. Each key's config name (for example `f13`, `kp_7`, `media_volume_up` or `hid_0x87`) appears under **Last key** and in the **Keys seen** list, which is also saved to `~/Library/Application Support/KeyRouter/learned-keys.txt`.
7. Click **Edit Config…**, add mappings in the built-in editor, and press **Save & Reload** (⌘S). The editor checks the config as you type and won't save a broken one.

To release the keyboard, turn off the toggle or quit the app. **Uninstall Helper** turns KeyRouter off and removes the daemon.

Troubleshooting: the helper logs to the unified log under the subsystem `com.omnilabs.KeyRouter.helper`:

```bash
/usr/bin/log show --last 10m --info --predicate 'subsystem == "com.omnilabs.KeyRouter.helper"'
```

## Config

The config file is `~/Library/Application Support/KeyRouter/config.json`. `config.example.json` is the same file as the one created on first run.

```json
{
  "passThroughUnmapped": true,
  "layers": {
    "base": {
      "f1": "cmd+c",
      "shift+f1": "cmd+shift+4",
      "f3": { "type": "launch", "app": "com.apple.Safari" },
      "caps_lock": { "type": "layer", "layer": "nav" }
    },
    "nav": { "h": "left", "j": "down", "k": "up", "l": "right" }
  }
}
```

- **`passThroughUnmapped`**: when this is `true`, unmapped keys type normally. When it is `false`, unmapped keys do nothing, which suits a dedicated macro pad.
- **Left side (source key)**: a key name with optional modifiers that are held *on that same keyboard*, for example `shift+f1`. Modifier order doesn't matter. A chord match beats a plain key match.
- **Lookup order**: the active layer first, then `base`.
- **`mappings`**: you can use a top-level `"mappings": {...}` instead of `layers.base`.

| Action | Form |
|---|---|
| Keystroke | `"cmd+shift+4"` or `{ "type": "keystroke", "key": "cmd+c" }` |
| Media key | `"media_mute"`, `"volume_up"`, `"media_play_pause"` (sent as real media keys) |
| App shortcut | `{ "type": "app_shortcut", "app": "com.microsoft.teams2", "key": "cmd+shift+m" }` (brings a running app forward, sends the shortcut, switches back) |
| Type text | `{ "type": "text", "text": "Hello\n" }` (any Unicode; `\n` sends Return) |
| Launch app | `{ "type": "launch", "app": "com.apple.Safari" }` (a bundle id, `/path/To.app` or `Safari`) |
| Open URL/file | `{ "type": "open", "url": "https://…" }` |
| Shell | `{ "type": "shell", "command": "say hi" }` (runs with `zsh -lc`) |
| Macro | `{ "type": "macro", "steps": ["cmd+space", {"type":"delay","ms":150}, {"type":"text","text":"Notes"}, "return"] }` |
| Momentary layer | `{ "type": "layer", "layer": "nav" }` (active while the key is held) |
| Toggle layer | `{ "type": "toggle_layer", "layer": "nav" }` |
| Disable key | `{ "type": "none" }` |

**Modifiers:** `ctrl`, `alt`/`opt`/`option`, `shift`, `cmd`/`command`.

**Key names:** `a`–`z`, `0`–`9`, `f1`–`f24`, `return`, `escape`, `backspace`, `tab`, `space`, `minus`, `equal`, `left_bracket`, `right_bracket`, `backslash`, `semicolon`, `quote`, `grave`, `comma`, `period`, `slash`, `caps_lock`, `print_screen`, `scroll_lock`, `pause`, `insert`, `home`, `end`, `page_up`, `page_down`, `forward_delete`, `left`, `right`, `up`, `down`, `num_lock`, `kp_0`–`kp_9`, `kp_plus`, `kp_minus`, `kp_multiply`, `kp_divide`, `kp_enter`, `kp_decimal`, `kp_equal`, `non_us_backslash`, `mute`, `volume_up`, `volume_down`, `left_ctrl`/`right_ctrl`, `left_shift`/`right_shift`, `left_alt`/`right_alt` and `left_cmd`/`right_cmd`. Any other HID usage is `hid_0xNN`.

## Behavior notes

- **Plain and chord mappings:** a plain mapping (`caps_lock` → `escape`) keeps any modifiers held on the seized keyboard, so shift+caps_lock sends shift+escape. A chord mapping (`cmd+a` → `ctrl+b`) sends exactly the target combo.
- **Key repeat:** synthetic events don't auto-repeat, so KeyRouter repeats held keystrokes itself using your system key-repeat settings.
- **Marker:** every posted event has `eventSourceUserData = 0x4B524F55`, so your own event taps can recognize KeyRouter's events.
- **Seized keyboard limits:**
  - Caps Lock can't toggle caps state or its LED, so it's best used as a layer or a remapped key.
  - Media keys on a Consumer Control interface (usage page 0x0C) are captured as `media_*` names (or `consumer_0xNN`) and can be mapped as source keys. They can also be sent as output keys; see [GUIDE.md](GUIDE.md).
  - Apple's `fn` key isn't captured.
- **Built-in keyboard:** you can seize it, but keep pass-through on.

## Code map

| File | Purpose |
|---|---|
| `HIDKeyboardRouter.swift` | Keyboard discovery, helper control, key handling, layers, pass-through, repeat |
| `Config.swift` | Config format and parsing, default config |
| `KeyTable.swift` | HID usage ↔ name ↔ macOS virtual key code |
| `Modifiers.swift` | Modifier flags, including left/right device bits |
| `EventOutput.swift` | CGEvent posting, Unicode typing, the action runner |
| `HelperClient.swift` | Installs the helper daemon, XPC connection to it, helper updates |
| `Permissions.swift` | Accessibility, launch at login, settings links |
| `KeyRouterApp.swift` | SwiftUI menu-bar UI |
| `ConfigEditor.swift` | Built-in config editor: live validation, Save & Reload |
| `Sources/KeyRouterHelper/main.swift` | Root daemon: seizes the keyboard, forwards keys, verifies the caller's signature |
| `Sources/KeyRouterShared/HelperProtocol.swift` | XPC protocols and identifiers shared by both |
| `tools/make-icon.swift` | Draws the app icon |

## License

MIT. See [LICENSE](LICENSE).
