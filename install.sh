#!/bin/bash
# CIDOO V65 knob -> scroll + Ghostty split keybinds — one-shot setup for a new Mac.
# Installs Karabiner-Elements + Hammerspoon (brew if available, GitHub otherwise),
# puts the config files in place (backing up anything already there), and prints
# the manual permission steps macOS requires you to click yourself.
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"

msg() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }

github_latest_asset() { # $1 = owner/repo, $2 = filename pattern
  curl -fsSL "https://api.github.com/repos/$1/releases/latest" |
    grep -o '"browser_download_url": *"[^"]*"' | cut -d'"' -f4 | grep "$2" | head -1
}

# --- Karabiner-Elements ---
if [ -d "/Applications/Karabiner-Elements.app" ]; then
  msg "Karabiner-Elements already installed"
elif command -v brew >/dev/null 2>&1 && brew install --cask karabiner-elements; then
  msg "Karabiner-Elements installed via Homebrew"
else
  msg "Downloading Karabiner-Elements from GitHub releases..."
  url="$(github_latest_asset pqrs-org/Karabiner-Elements '\.dmg$')"
  tmp="$(mktemp -d)"
  curl -fSL -o "$tmp/karabiner.dmg" "$url"
  vol="$(hdiutil attach -nobrowse "$tmp/karabiner.dmg" | awk -F'\t' '/\/Volumes\//{print $NF}')"
  sudo installer -pkg "$vol"/*.pkg -target /   # asks for your password
  hdiutil detach "$vol"
  rm -rf "$tmp"
fi

# --- Hammerspoon ---
if [ -d "/Applications/Hammerspoon.app" ]; then
  msg "Hammerspoon already installed"
elif command -v brew >/dev/null 2>&1 && brew install --cask hammerspoon; then
  msg "Hammerspoon installed via Homebrew"
else
  msg "Downloading Hammerspoon from GitHub releases..."
  url="$(github_latest_asset Hammerspoon/hammerspoon '\.zip$')"
  tmp="$(mktemp -d)"
  curl -fSL -o "$tmp/hammerspoon.zip" "$url"
  unzip -q -o "$tmp/hammerspoon.zip" -d /Applications/
  xattr -dr com.apple.quarantine /Applications/Hammerspoon.app 2>/dev/null || true
  rm -rf "$tmp"
fi

# --- Configs (existing files are backed up alongside) ---
backup() { [ -f "$1" ] && cp "$1" "$1.bak.$(date +%Y%m%d%H%M%S)" || true; }

msg "Installing configs"
mkdir -p ~/.config/karabiner ~/.hammerspoon ~/.config/ghostty ~/.claude
backup ~/.config/karabiner/karabiner.json
cp "$DIR/karabiner.json" ~/.config/karabiner/karabiner.json
backup ~/.hammerspoon/init.lua
cp "$DIR/init.lua" ~/.hammerspoon/init.lua
backup ~/.config/ghostty/config
cp "$DIR/ghostty-config" ~/.config/ghostty/config
backup ~/.claude/keybindings.json
cp "$DIR/claude-keybindings.json" ~/.claude/keybindings.json

# --- CIDOO RGB status light (Claude Code hooks -> keyboard backlight effect) ---
msg "Installing CIDOO RGB status-light helper"
RGB_BASE="$HOME/.config/cidoo-rgb"
mkdir -p "$RGB_BASE"
cp "$DIR/cidoo_rgb.py" "$RGB_BASE/cidoo_rgb.py"
if [ ! -x "$RGB_BASE/venv/bin/python" ]; then
  python3 -m venv "$RGB_BASE/venv"
fi
"$RGB_BASE/venv/bin/pip" install --quiet --upgrade pip hidapi
PYBIN="$RGB_BASE/venv/bin/python"
SCRIPT="$RGB_BASE/cidoo_rgb.py"
# Merge hooks into ~/.claude/settings.json without clobbering existing keys.
backup ~/.claude/settings.json
PYBIN="$PYBIN" SCRIPT="$SCRIPT" "$RGB_BASE/venv/bin/python" - <<'PY'
import json, os
p = os.path.expanduser("~/.claude/settings.json")
try:
    cfg = json.load(open(p))
except Exception:
    cfg = {}
py, sc = os.environ["PYBIN"], os.environ["SCRIPT"]
def hook(state):
    return {"hooks": [{"type": "command", "command": f"{py} {sc} {state}"}]}
cfg.setdefault("hooks", {})
cfg["hooks"]["UserPromptSubmit"] = [hook("working")]
cfg["hooks"]["Stop"] = [hook("ready")]
cfg["hooks"]["Notification"] = [hook("--notification")]
json.dump(cfg, open(p, "w"), indent=2)
print("  merged RGB hooks into", p)
PY

# --- Launch so the permission prompts appear ---
open -a "Karabiner-Elements" || true
open -a "Hammerspoon" || true

msg "Done. macOS requires these clicks (one-time, cannot be scripted):"
cat <<'EOF'
  1. Karabiner: approve the driver extension when prompted
     (System Settings -> General -> Login Items & Extensions -> Driver Extensions)
  2. Karabiner: grant Input Monitoring to karabiner_grabber when prompted
  3. Hammerspoon: grant Accessibility when prompted
  4. Hammerspoon menu-bar icon -> Preferences -> tick "Launch Hammerspoon at login"
  5. Pair the CIDOO V65 over Bluetooth (or plug in its dongle/cable)
  6. Ghostty: press Cmd+Shift+, to reload its config
  7. Claude Code: restart it so it re-reads ~/.claude/keybindings.json
     and the new RGB status-light hooks in ~/.claude/settings.json

Then turn the knob — it should scroll. Inside Claude Code, cmd+opt+arrows
drive the model picker (up/down = model, left/right = effort). With the
keyboard plugged in via USB, its backlight now breathes while Claude works,
goes static when it's your turn, and pulses when Claude needs input.
(RGB control needs the USB cable; over Bluetooth the light just stays put.)
EOF
