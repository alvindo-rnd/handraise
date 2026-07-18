# Handraise

**A vendor-agnostic, AI-workflow-native status light for RGB keyboards.**
*Your keyboard raises its hand when your agent needs you.*

Every branded keyboard ships a configurator for how it *looks* (Razer Synapse, Logitech G Hub,
VIA/Vial…). Handraise is the first that's **vendor-agnostic** and configures how your keyboard
*reacts* — turning its backlight into a live, glance-able status indicator:

- 🟣 **pulsing** while your AI agent is working
- 🫧 **breathing** when it needs your input or a permission
- ⚪ **static** when it's your turn

…and you can wire in builds, tests, CI, calendar, or literally anything else via a local webhook.

> **In one line:** existing tools configure how your keyboard *looks*; Handraise configures how
> it *reacts* to what you and your agents are doing — across brands, not just one.

macOS today. Free and open source (MIT).

---

## Try it in your browser first

Before installing anything, check whether your keyboard is controllable — locally, nothing leaves
your machine — at the **[connection tester](https://alvindo-rnd.github.io/handraise/)** (`docs/index.html`).
It detects your board, verifies it exposes the raw-HID control interface, and for a recognized
CIDOO can run a **safe live blink** (effect-only, never writes to flash, reverts on power-cycle).

## Status

| | State |
|---|---|
| **Working today** | CIDOO V65 knob→scroll + RGB status light for **Claude Code**, with multi-session aggregation |
| **Designed, not yet built** | Generic webhook/CLI trigger · Gemini CLI & Codex sources · VIA/QMK keyboard adapter · menubar/sound fallback · configurator UI |

The full technical design and roadmap is in **[PRODUCT-ARCHITECTURE.md](PRODUCT-ARCHITECTURE.md)**.
Want to help? See **[CONTRIBUTING.md](CONTRIBUTING.md)** — adding a keyboard or a trigger source is
the most useful thing you can do.

---

## Install (current CIDOO V65 setup)

```sh
./install.sh
```

Installs Karabiner-Elements and Hammerspoon (Homebrew if available, otherwise straight from GitHub
releases), copies the config files into place (backing up anything already there), sets up the RGB
driver in its own venv, merges the Claude Code hooks into `~/.claude/settings.json`, launches both
apps, and prints the few permission clicks macOS makes you do by hand.

### What each piece does

| File | Installs to | Purpose |
|---|---|---|
| `karabiner.json` | `~/.config/karabiner/` | CIDOO knob (and only the CIDOO) → F18 / F19 keys |
| `init.lua` | `~/.hammerspoon/` | Swallows F18/F19, posts real scroll-wheel events (`LINES_PER_DETENT` = speed) |
| `ghostty-config` | `~/.config/ghostty/config` | Tab/split keybinds + cmd+opt+arrows → ctrl+alt+arrow escapes for Claude Code |
| `claude-keybindings.json` | `~/.claude/keybindings.json` | Claude Code model picker on ctrl+alt+arrows (up/down = model, left/right = effort) |
| `cidoo_rgb.py` | `~/.config/cidoo-rgb/` (+ venv) | Drives the keyboard backlight effect; wired into Claude Code hooks in `~/.claude/settings.json` |
| `docs/index.html` | GitHub Pages | The in-browser WebHID connection tester / landing page |

---

## How it works

Three layers — this is the architecture the project is generalizing toward
([details](PRODUCT-ARCHITECTURE.md)):

1. **Triggers** emit a state. Today: Claude Code hooks (`UserPromptSubmit`→working, `Stop`→ready,
   `Notification`→waiting). Designed: Gemini/Codex hooks, build/test completion, a generic webhook.
2. **State engine** normalizes to `working` / `ready` / `waiting` / `error` and **aggregates across
   parallel sessions**, so one Ghostty split finishing doesn't yank the light while another is
   still working (`cidoo_rgb.py` already does this via `~/.config/cidoo-rgb/sessions/`).
3. **Keyboard adapter** drives the backlight over raw HID — volatile-only, never touching flash.

### RGB status light (Claude Code → backlight)

When the CIDOO is **plugged in over USB**, three hooks in `~/.claude/settings.json` set the state:

| Claude Code hook | State | Effect |
|---|---|---|
| `UserPromptSubmit` | Claude is working | pulsing (effect 3) |
| `Stop` | your turn | static (effect 6) |
| `Notification` (permission/tool needed) | Claude needs a decision | breathing (effect 5) |
| `Notification` (plain "waiting for input") | your turn | static (effect 6) |

Test by hand:
`~/.config/cidoo-rgb/venv/bin/python ~/.config/cidoo-rgb/cidoo_rgb.py --list`, then
`... cidoo_rgb.py working`. Edit the `STATES` map in `cidoo_rgb.py` to change effect ids.

### Claude Code model shortcuts (cmd+opt+arrows)

macOS terminals can't hand `cmd+opt` to a TUI, so Ghostty translates `cmd+opt+arrow` into
ctrl+alt+arrow escape sequences (`\x1b[1;7A/B/C/D`), and Claude Code binds those to the model
picker. From chat, any `cmd+opt+arrow` opens the picker; up/down pick the model, left/right change
effort. This overrides Ghostty's default `cmd+opt+arrow` split navigation — the splits live on
F5/F6/F9–F12 instead. The two files are a pair; ship both together.

---

## Two gotchas worth knowing

### The knob has two USB identities (Bluetooth vs cable)

The CIDOO V65 enumerates as **two different devices** depending on how it's connected, and Karabiner
conditions match on `vendor_id`/`product_id`:

| Connection | `vendor_id` | `product_id` |
|---|---|---|
| Bluetooth | `9306` (`0x245A`) | `33398` (`0x8276`) |
| USB cable | `12815` (`0x320F`) | `20565` (`0x5055`) |

`karabiner.json` lists **both** identities — in the two `device_if` conditions *and* in the
`devices` list. If scrolling breaks after switching between cable and Bluetooth, confirm both
VID/PID pairs are still present. Re-check live values with:

```sh
ioreg -p IOUSB -l -w 0 | grep -E '"idVendor"|"idProduct"|"USB Product Name"'
```

The RGB path only works over the **wired** identity (`0x320F`/`0x5055`), where the board re-IDs as
its SinoWealth RGB controller. (In the browser tester, that vendor interface shows up as an
unlabeled "Unknown Device (0000:0000)" entry — that's the one to pick.)

### Why the odd F18/F19 relay?

Karabiner's native scroll output (`mouse_key.vertical_wheel`) posts its first wheel event only after
a 20 ms timer, but the knob's press+release arrives within ~1 ms — so it emits nothing, ever. Key
output works fine, hence: knob → F18/F19 (Karabiner) → scroll (Hammerspoon event tap). Don't
"simplify" this back to `mouse_key`; it cannot work.

---

## Safety: it can't brick your board

Every RGB write is **volatile-only**. We change the lighting *effect* (`0x81`) and brightness
(`0x80`) but **never send the save/commit command (`0x09`)**, so nothing is written to flash —
every change reverts on power-cycle. This is the RGB *config* path, not firmware. The same rule
generalizes to every future keyboard adapter (see the flash-safety rules in
[PRODUCT-ARCHITECTURE.md](PRODUCT-ARCHITECTURE.md) §4.4).

### How the RGB control was found (so you can extend it)

- Over **Bluetooth** (`0x245A`/`0x8276`) the board exposes no writable channel — RGB is only
  controllable over the **USB cable**, where it re-enumerates as a SinoWealth chip (`0x320F`/`0x5055`).
- Wired, it has a VIA-style raw-HID interface on **usage_page `0xFF60` / usage `0x61`** — the *only*
  interface macOS lets a program open. The proper RGB-matrix interface (`0xFF1C`) is bundled with
  the keyboard collection and macOS blocks it, which is why OpenRGB-style control doesn't work here.
- On `0xFF60`, RGB uses HID command `0x07` + a vendor sub-opcode, with a mandatory `0x5A 0xA5`
  trailer on every 32-byte report. Sub-opcodes: `0x80` brightness, `0x81` effect, `0x82` speed,
  `0x83` color.
- **Effect and brightness work; color (`0x83`) does not** on this board, so states are shown by
  *animation*, not hue. Effect ids seen: `0` off, `2` fast, `3` pulsing, `4` color-cycle, `5`
  breathing, `6` static. Getting arbitrary colors would need capturing CIDOO's Windows app over USB
  to find the real color opcode — a great "help wanted" (see CONTRIBUTING).

---

## Built on

[Hammerspoon](https://www.hammerspoon.org/) (MIT) · [Karabiner-Elements](https://karabiner-elements.pqrs.org/)
(public domain) · [hidapi](https://github.com/libusb/hidapi) (BSD) · [Ghostty](https://ghostty.org/) (MIT).
Not affiliated with CIDOO, Anthropic, OpenAI, or Google — "works with" names describe compatibility
only.

## License

MIT — see [LICENSE](LICENSE).
