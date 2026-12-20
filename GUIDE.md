# KeyRouter guide: keys, actions and recipes

This guide lists every key name KeyRouter understands, every action a key can trigger, and ready-to-use recipes, such as a **mute button for Microsoft Teams**.

Your config lives at `~/Library/Application Support/KeyRouter/config.json`. Click **Edit Config…** in the menu to open it in KeyRouter's built-in editor: it checks the config as you type and points to any mistake, and **Save & Reload** (⌘S) applies it at once. If you edit the file in another app, click **Reload Config** afterwards. Turn off smart quotes there: JSON needs straight quotes.

## How a mapping works

Each line of a layer maps a **source key** (a key on the keyboard KeyRouter took over) to an **action**:

```json
{
  "passThroughUnmapped": true,
  "layers": {
    "base": {
      "kp_multiply": "media_mute",
      "f13": { "type": "launch", "app": "Safari" }
    }
  }
}
```

- **`passThroughUnmapped`**: `true` lets keys you didn't map type normally. `false` makes them do nothing, which suits a dedicated macro pad.
- **`layers`**: `base` is always active. Other layers are switched on by a `layer` or `toggle_layer` key. A key is looked up in the active layer first, then in `base`.
- **Not sure what a key is called?** Turn on **Learn mode** and press it. Its name appears under **Last key** and in the **Keys seen** list.

## Source keys: what you can press

Use these names on the left side of a mapping. They are the same as the names Learn mode shows.

| Group | Names |
|---|---|
| Letters | `a` to `z` |
| Digits (top row) | `0` to `9` |
| Punctuation | `minus` `equal` `left_bracket` `right_bracket` `backslash` `semicolon` `quote` `grave` `comma` `period` `slash` `non_us_backslash` `non_us_hash` |
| Typing | `return` `escape` `backspace` `tab` `space` `caps_lock` |
| Navigation | `insert` `home` `end` `page_up` `page_down` `forward_delete` `up` `down` `left` `right` |
| Function keys | `f1` to `f24` |
| PC keys | `print_screen` `scroll_lock` `pause` `application` `power` |
| Numpad | `num_lock` `kp_0` to `kp_9` `kp_decimal` `kp_plus` `kp_minus` `kp_multiply` `kp_divide` `kp_enter` `kp_equal` |
| Modifiers | `left_ctrl` `right_ctrl` `left_shift` `right_shift` `left_alt` `right_alt` `left_cmd` `right_cmd` |
| Volume (keyboard page) | `mute` `volume_up` `volume_down` |
| Media keys and knobs | `media_mute` `media_volume_up` `media_volume_down` `media_play_pause` `media_next` `media_previous` `media_fast_forward` `media_rewind` `brightness_up` `brightness_down` |
| Anything else | `hid_0xNN` for an unnamed keyboard key, `consumer_0xNN` for an unnamed media key or knob (Learn mode shows the exact code). `scan_0xNNNN` names an unnamed key on Windows; the Mac accepts it but never matches it. |

**Aliases** you can use instead: `enter` (return), `esc` (escape), `delete` or `bksp` (backspace), `del` (forward_delete), `ins` (insert), `pgup`, `pgdn`, `capslock`, `spacebar`, `ctrl`, `shift`, `alt`, `opt`, `option`, `cmd`, `command` (the left modifiers), and the symbols `-` `=` `[` `]` `\` `;` `'` `` ` `` `,` `.` `/`.

### Chords on the source side

A source can include modifiers held **on the same keyboard**, such as `"shift+kp_1"`. A chord match wins over the plain key. Modifiers held on your *other* keyboards don't count, because KeyRouter only sees the keyboard it took over.

## Output keys: what you can send

Any source name can also be sent, with these exceptions and notes:

- **Can't be sent:** `f21` to `f24`, `application`, `power`, and `hid_0x…`/`consumer_0x…` codes. macOS has no key for them.
- **Media keys** (`media_*`, `brightness_up`, `brightness_down`, and `mute`, `volume_up`, `volume_down`) are sent as real media keys, exactly like the keys on an Apple keyboard. They can't be combined with modifiers.
- **PC keys** are sent the way macOS treats them on PC keyboards: `print_screen` = F13, `scroll_lock` = F14, `pause` = F15, `insert` = Help, `num_lock` = Clear.
- `home` and `end` on a Mac scroll to the top and bottom of a document. For line start and end, send `cmd+left` and `cmd+right`.

**Modifiers** for output combos: `ctrl` (also `control`, `^`), `alt` (also `opt`, `option`, `⌥`), `shift` (`⇧`), `cmd` (also `command`, `⌘`). Join them with `+`, in any order: `"cmd+shift+4"`, `"ctrl+alt+right"`.

## Actions

| Action | Form | What it does |
|---|---|---|
| Keystroke | `"cmd+c"` or `{ "type": "keystroke", "key": "cmd+c" }` | Sends a key or combo. Held keys auto-repeat with your system repeat settings. |
| Media key | `"media_play_pause"` or `{ "type": "media", "key": "volume_up" }` | Sends a media key. |
| App shortcut | `{ "type": "app_shortcut", "app": "com.microsoft.teams2", "key": "cmd+shift+m" }` | Brings a **running** app to the front, sends the shortcut, then switches back to where you were. Does nothing if the app isn't running. Add `"return": false` to stay in the app. |
| Type text | `{ "type": "text", "text": "Best regards,\n" }` | Types any Unicode text, on any keyboard layout. `\n` presses Return. |
| Launch app | `{ "type": "launch", "app": "Safari" }` | Opens or switches to an app: a name, a bundle id (`com.apple.Safari`) or a path. |
| Open | `{ "type": "open", "url": "https://example.com" }` | Opens a URL, a file or a folder (`~/Downloads`). |
| Shell | `{ "type": "shell", "command": "say hi" }` | Runs a command with `zsh -lc`, in the background. |
| Macro | `{ "type": "macro", "steps": [ … ] }` | Runs actions in order. Steps can be any action above, plus delays. |
| Delay | `{ "type": "delay", "ms": 200 }` | Waits, inside a macro. |
| Hold layer | `{ "type": "layer", "layer": "nav" }` | Activates a layer while the key is held. |
| Toggle layer | `{ "type": "toggle_layer", "layer": "nav" }` | Switches a layer on or off. The menu shows the active layer. |
| Disable | `{ "type": "none" }` | The key does nothing. |

## Recipes

Each recipe shows the lines to put inside a layer, usually `base`. Replace the source key (`kp_multiply`, `f13`, …) with any key from your keyboard.

### Microsoft Teams: mute and unmute

Teams on the Mac has no global shortcuts: **⌘⇧M** only toggles your microphone while Teams is the frontmost app. The `app_shortcut` action handles that. It brings Teams forward, presses ⌘⇧M and switches straight back to the app you were in.

```json
{
  "kp_multiply": { "type": "app_shortcut", "app": "com.microsoft.teams2", "key": "cmd+shift+m" }
}
```

More Teams buttons, using the same pattern:

```json
{
  "kp_divide": { "type": "app_shortcut", "app": "com.microsoft.teams2", "key": "cmd+shift+o" },
  "kp_minus": { "type": "app_shortcut", "app": "com.microsoft.teams2", "key": "cmd+shift+k" },
  "kp_enter": { "type": "app_shortcut", "app": "com.microsoft.teams2", "key": "cmd+shift+h" }
}
```

| Teams shortcut | Does |
|---|---|
| `cmd+shift+m` | Mute or unmute the microphone |
| `cmd+shift+o` | Turn the camera on or off |
| `cmd+shift+k` | Raise or lower your hand |
| `cmd+shift+h` | Leave the call |

Notes:
- `com.microsoft.teams2` is the current Teams app. Classic Teams is `com.microsoft.teams`. You can also write the name, `"Microsoft Teams"`.
- Shortcuts can change between Teams versions. In Teams, press **⌘.** to see the current list.
- Teams briefly comes to the front and goes back. That's how the shortcut gets to it.

### Zoom: mute and video

Zoom has its own global shortcuts. In **Zoom → Settings → Keyboard Shortcuts**, tick **Enable Global Shortcut** next to *Mute/Unmute My Audio*. Then a plain keystroke works from any app, without switching windows:

```json
{
  "kp_multiply": "cmd+shift+a",
  "kp_divide": "cmd+shift+v"
}
```

Without global shortcuts, use `app_shortcut` with `"app": "us.zoom.xos"`.

### Google Meet in a browser

Meet's **⌘D** (microphone) and **⌘E** (camera) only work while the Meet tab is the active tab in the browser. If it is:

```json
{
  "kp_multiply": { "type": "app_shortcut", "app": "Google Chrome", "key": "cmd+d" }
}
```

### Mute the microphone for every app

This mutes the Mac's input itself, so it works for any call app. The call app won't show a muted icon, because to it the microphone just went silent. Press again to restore the input level to 75%.

```json
{
  "pause": { "type": "shell", "command": "osascript -e 'if input volume of (get volume settings) = 0 then' -e 'set volume input volume 75' -e 'else' -e 'set volume input volume 0' -e 'end if'" }
}
```

### Speaker volume and media controls

```json
{
  "kp_plus": "volume_up",
  "kp_minus": "volume_down",
  "kp_multiply": "media_mute",
  "kp_enter": "media_play_pause",
  "kp_6": "media_next",
  "kp_4": "media_previous"
}
```

Holding a volume key repeats it, just like on an Apple keyboard. Unmapped media keys and knobs on your keyboard already pass through as media keys, so they work without any config.

### Useful macOS shortcuts

```json
{
  "print_screen": "cmd+shift+4",
  "scroll_lock": "cmd+shift+5",
  "insert": "cmd+space",
  "f13": "ctrl+up",
  "f14": "ctrl+left",
  "f15": "ctrl+right",
  "f16": "ctrl+cmd+q",
  "f17": "cmd+tab"
}
```

| Shortcut | Does |
|---|---|
| `cmd+shift+4` / `cmd+shift+3` | Screenshot of an area / the whole screen |
| `cmd+shift+5` | Screenshot and recording toolbar |
| `cmd+space` | Spotlight |
| `ctrl+up` | Mission Control |
| `ctrl+left` / `ctrl+right` | Previous / next desktop |
| `ctrl+cmd+q` | Lock the screen |
| `cmd+tab` | Switch to the last app |

### Launch apps, open sites, type snippets

```json
{
  "f13": { "type": "launch", "app": "Microsoft Teams" },
  "f14": { "type": "open", "url": "https://calendar.google.com" },
  "f15": { "type": "open", "url": "~/Downloads" },
  "f16": { "type": "text", "text": "Thanks, talk soon!\n" }
}
```

### A macro: open Terminal with Spotlight

```json
{
  "f17": { "type": "macro", "steps": [
    "cmd+space",
    { "type": "delay", "ms": 200 },
    { "type": "text", "text": "Terminal" },
    { "type": "delay", "ms": 100 },
    "return"
  ] }
}
```

### Numpad as navigation keys (Num Lock layer)

macOS ignores Num Lock. This makes it switch the numpad between numbers and navigation, like on a PC:

```json
{
  "passThroughUnmapped": true,
  "layers": {
    "base": {
      "num_lock": { "type": "toggle_layer", "layer": "nav" }
    },
    "nav": {
      "kp_8": "up", "kp_2": "down", "kp_4": "left", "kp_6": "right",
      "kp_7": "cmd+left", "kp_1": "cmd+right",
      "kp_9": "page_up", "kp_3": "page_down",
      "kp_0": "insert", "kp_decimal": "forward_delete",
      "kp_5": { "type": "none" }
    }
  }
}
```

### A hold key for a second set of functions

Hold `kp_0` and the numpad becomes a meeting pad. Let go, and it types numbers again:

```json
{
  "passThroughUnmapped": true,
  "layers": {
    "base": {
      "kp_0": { "type": "layer", "layer": "meeting" }
    },
    "meeting": {
      "kp_1": { "type": "app_shortcut", "app": "com.microsoft.teams2", "key": "cmd+shift+m" },
      "kp_2": { "type": "app_shortcut", "app": "com.microsoft.teams2", "key": "cmd+shift+o" },
      "kp_3": { "type": "app_shortcut", "app": "com.microsoft.teams2", "key": "cmd+shift+k" }
    }
  }
}
```

## Sharing a config with Windows

[KeyRouter for Windows](https://github.com/SmugZombie/KeyRouter-Windows) reads the same config file: the same key names, actions and checks. Copy `config.json` from one to the other and it loads and means the same thing. On Windows, `cmd` is the Windows key.

Some shortcuts differ between the two, such as line start (⌘← on a Mac, Home on Windows) or Teams' mute (⌘⇧M versus Ctrl+Shift+M). Put those in a `platforms` section. Its `mac` and `windows` sections take the same `mappings`, `layers` and `passThroughUnmapped` as the top level. Each platform applies its own section over the shared mappings and ignores the other's, though both are checked for mistakes:

```json
{
  "passThroughUnmapped": true,
  "mappings": {
    "num_lock": { "type": "toggle_layer", "layer": "nav" }
  },
  "layers": {
    "nav": { "kp_8": "up", "kp_2": "down", "kp_4": "left", "kp_6": "right" }
  },
  "platforms": {
    "mac": {
      "mappings": {
        "home": "cmd+left",
        "end": "cmd+right",
        "kp_minus": { "type": "app_shortcut", "app": "com.microsoft.teams2", "key": "cmd+shift+m" }
      }
    },
    "windows": {
      "mappings": {
        "home": "home",
        "end": "end",
        "kp_minus": { "type": "app_shortcut", "app": "ms-teams", "key": "ctrl+shift+m" }
      }
    }
  }
}
```

- Only `mac` and `windows` are allowed in `platforms`.
- App names differ: on Windows, `launch` and `app_shortcut` take a program name (`ms-teams`, `notepad`) or a path, and `shell` commands run with `cmd.exe`. Keep those under `platforms`.
- KeyRouter for Mac 1.0 doesn't know `platforms` and ignores it, applying only the shared mappings.

## Troubleshooting

- **The config has an error.** The editor (and the menu) name the problem, such as an unknown key name, a missing comma with its line number, or curly quotes. Fix it, then save.
- **Keys are read but nothing is sent.** KeyRouter needs **Accessibility** permission to send keys. The menu shows a **Grant…** button if it's missing.
- **An app shortcut does nothing.** Check that the app is running and that the shortcut is right for your version of the app. Try it by hand first, with the app in front.
- **A key doesn't show up in Learn mode.** Some keys, such as Apple's `fn` key, never reach KeyRouter.
