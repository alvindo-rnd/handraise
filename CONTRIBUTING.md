# Contributing to Knob Status

Thanks for helping. The whole point of this project being open source is that **the two things that
make it valuable — the list of supported keyboards and the list of triggers — grow through
contributions.** Those are exactly the two contribution surfaces below.

Please read [PRODUCT-ARCHITECTURE.md](PRODUCT-ARCHITECTURE.md) first — it explains the
source → normalized-state → actuator design everything plugs into.

## The golden rule: never write to flash

Every keyboard adapter **must be volatile-only.** Change the live lighting; never send the
vendor's save/commit command (for the CIDOO/VIA family that's opcode `0x09` / `id_custom_save`).
This is what makes the project safe to run on anyone's hardware — a write to flash can wear out or
corrupt the controller. Concretely:

- Blacklist the commit opcode at the transport layer, not just "remember not to call it."
- Prefer a genuine direct/streaming mode where the device has one.
- **Test:** after your adapter runs, power-cycle the board — it must revert to its saved lighting.
  If it doesn't, a save path leaked; find and block it before opening a PR.

Details and per-controller specifics: [PRODUCT-ARCHITECTURE.md](PRODUCT-ARCHITECTURE.md) §4.4.

## Add a keyboard (actuator adapter)

The most impactful contribution — it's what makes the project vendor-agnostic.

1. **Check controllability.** Open the [connection tester](docs/index.html) and see whether your
   board exposes a raw-HID interface. VIA/QMK boards built with `RAW_ENABLE`/`VIA_ENABLE` usually do
   (usage page `0xFF60` / usage `0x61`); many stock `default` keymaps don't.
2. **Find the protocol.**
   - **VIA/QMK boards:** use the standard custom-value opcodes — `id_custom_set_value` (`0x07`),
     channel (rgb_matrix = 3), value (brightness = 1, effect = 2, speed = 3, color/hue-sat = 4).
     No per-board reverse engineering needed for the standard set. Mind VIA v3-vs-v2 differences and
     that Vial is a separate protocol (`0xFE` prefix).
   - **Proprietary boards (CIDOO, SinoWealth, etc.):** capture USB traffic (Wireshark + USBPcap on
     Windows) while the vendor's own app changes lighting, then reimplement the observed protocol.
     **Clean-room only** — observe and reimplement behavior; never copy the vendor's code, strings,
     or binaries. Note down VID/PID, the report layout, and the commit opcode to blacklist.
3. **Implement the adapter interface:** `capabilities()` (per-key vs whole-board, effect set,
   brightness range, color support), `attach()` / `detach()` (handle unplug/replug/sleep-wake),
   `apply(state, behavior)`, and `restore()` (put the user's lighting back on exit).
4. **Document it** in the hardware-support table and add the VID/PID to the tester's `KNOWN` map in
   `docs/index.html` so others can detect it.

`cidoo_rgb.py` is the reference implementation for a reverse-engineered board.

## Add a trigger (source adapter)

Anything that can emit a state (`working` / `ready` / `waiting` / `error`) for a session.

- **AI CLIs with hooks** (Claude Code, Gemini CLI, Codex): map the tool's lifecycle events to
  states and POST them to the daemon. See the hook mappings in
  [PRODUCT-ARCHITECTURE.md](PRODUCT-ARCHITECTURE.md) §3.1.
- **Anything else** (builds, tests, CI, calendar, custom scripts): the generic local webhook/CLI is
  the intended path — no code changes needed once it exists. If you want a first-class built-in,
  add a small source adapter.
- Keep each source's event→state mapping in config so users can tune it.

## Good first issues

- **Reverse-engineer CIDOO color control** — capture the Windows app's USB traffic to find the real
  color opcode (`0x83` is a no-op). Would let CIDOO states use hue, not just animation.
- Add a VID/PID to the tester's `KNOWN` map for a board you've confirmed exposes `0xFF60/0x61`.
- Improve the tester's messaging for boards the browser can't fully inspect.

## Development notes

- **Platform:** macOS today. macOS **Input Monitoring** must be granted to whatever process opens
  the HID device (the browser, for the tester; the daemon, once it exists).
- **Landing page / tester:** `docs/index.html` is self-contained (no build step, no external
  requests). Serve it locally over `http://localhost` (a secure context, so WebHID works without
  HTTPS): `cd docs && python3 -m http.server 8765`.
- Keep the core small and dependency-light; put fragile, board- or site-specific work in adapters.

## Pull requests

- One adapter / one concern per PR.
- Include how you tested it, and for keyboard adapters, **explicitly confirm the power-cycle revert
  check passed.**
- No copied vendor code. Note your reverse-engineering method for anything proprietary.

By contributing, you agree your contributions are licensed under the project's [MIT license](LICENSE).
