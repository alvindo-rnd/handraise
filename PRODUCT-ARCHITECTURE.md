# Knob Status — Architecture & Roadmap

> An **open-source (MIT)** programmable status-light platform for RGB keyboards. AI-coding-tool
> status is the flagship use case; a generic webhook/CLI trigger makes it a platform, not a fixed
> integration list.
>
> **Positioning note:** this started as a commercial exploration, and the research below was done
> to a product-grade standard. The project is now **open source** — the research stands, but the
> framing shifts from "will people pay?" to "will people adopt, and can it be sustainably
> maintained by a community?" See §8.

*This revision folds in five parallel research streams (CLI hooks, VIA/QMK RGB control,
flash-safety, reverse-engineering law + browser detection, broader trigger sources) and a
senior-architect design review. Findings are cited inline.*

---

## 1. Context — why this exists

Today the repo is personal dotfiles: Karabiner + Hammerspoon remap a CIDOO V65 knob to a
scroll wheel, and a reverse-engineered Python HID driver (`cidoo_rgb.py`) turns the backlight
into a live status light for **Claude Code** (pulsing = working, static = your turn, breathing =
needs permission), with multi-session aggregation. It works but is hardwired to one tool and one
keyboard, configured by editing files, and pinned to exact USB IDs.

The goal is a real product: **multiple trigger sources, multiple keyboards, configured through a
UI.** The key strategic move this document makes is to **widen the trigger surface beyond AI
coding** — because the research shows the AI-only market is a sliver, while the same engine plus a
generic trigger primitive serves every developer and many knowledge workers.

### The reframe (most important decision)
Position it as **"a programmable keyboard status light"** whose killer built-in integrations happen
to be AI coding tools — not "an AI-coding status light." Same engine, same effort, far broader
audience. In an open-source context this widens the *contributor* and *user* base: the platform
(config UI + webhook + multi-source aggregation + safe multi-keyboard drivers) is the valuable
shared substrate; any single hook or board driver is an easy community contribution on top.

### How this differs from existing keyboard configurators (the positioning)
Keyboard configuration software is not new — nearly every branded board ships one (Razer Synapse,
Logitech G Hub, SteelSeries GG, CIDOO's own app) and the open-firmware world has VIA / Vial for
QMK boards. Knob Status is **not "another configurator."** It's different on two axes at once:

1. **Vendor-agnostic, not siloed.** Every existing tool is locked to one manufacturer's hardware —
   Synapse only drives Razer, G Hub only Logitech, CIDOO's app only CIDOO. Knob Status is *one tool
   across devices* (CIDOO today, VIA/QMK next, more via community adapters), the way OpenRGB is for
   static RGB — but focused on *status*, not scenes.
2. **Dynamic & AI-workflow-native, not static personalization.** Existing configurators are about
   *presets you save to the board* — pick a color, record a macro, store a profile. Knob Status is
   about *live state the board reflects in real time*: your AI agent working / waiting / done, a
   build passing, CI failing, a meeting starting. **No vendor configurator integrates with AI
   coding workflows at all** — that category doesn't exist yet, and the research found no product
   filling it.

One-line version: *existing tools configure how your keyboard looks; Knob Status configures how it
reacts to what you and your agents are doing — across brands, not just one.*

### Confirmed v1 scope
- **Trigger sources:** hook-based AI CLIs (Claude Code, Gemini CLI, Codex) **+ a generic local
  webhook/CLI primitive** (the platform multiplier) + local command/build/test completion.
- **Keyboards:** CIDOO V65 (done) + VIA/QMK-with-RAW-enabled boards (one adapter, standard
  opcodes) + a **non-keyboard fallback** (menubar dot / sound).
- **Deferred out of v1** (per review): browser extension, other-CIDOO reverse-engineering,
  Cursor/desktop heuristics. Rationale in §8. As an open-source project these become natural
  "good first issue" / community-adapter territory rather than paid-roadmap items.
- **Landing page:** `docs/index.html` (GitHub Pages, HTTPS) ships a **WebHID connection tester** so
  anyone can check in-browser whether their board exposes the controllable `0xFF60/0x61` interface
  — and, for a recognized CIDOO, run a safe volatile blink. Lowers the "will it work for me?"
  adoption barrier before install.

---

## 2. Core architecture: source → normalized state → actuator

```
 TRIGGER SOURCES            STATE ENGINE                ACTUATORS
 (input adapters)           (normalize + aggregate)     (output adapters)
 ────────────────           ───────────────────────     ─────────────────
 Claude Code hook  ─┐                                 ┌─► CIDOO V65   (raw HID)
 Gemini CLI hook   ─┤                                 ├─► VIA/QMK     (raw HID, std opcodes)
 Codex hook        ─┼──► per-session states ──►       ├─► fallback    (menubar / sound)
 cmd/build/test    ─┤    aggregate (configurable) ──► ├─► [post-v1: other boards]
 GENERIC WEBHOOK   ─┤    → display state              └────────┐
 [post-v1: browser]─┘         │                                │
                              │  core daemon                   │
                              │  (localhost ingest +           │
                              │   file-backed session store +  │
                              │   config + device lifecycle)   │
                              └──────────── Configurator UI ────┘

 (Knob→scroll remap = SEPARATE module: Karabiner + Hammerspoon; not in this pipeline.)
```

### 2.1 State vocabulary — two layers, not one *(review fix)*
Separate **per-session states** (what a source emits) from the **display state** (what the
aggregate resolves to). Emitting `idle` from a source is a category error — `idle` is an aggregate
fact ("no sessions").

- **Per-session states:** `working`, `ready`, `waiting`, **`error`**.
  `error` is v1, not "future nuance" — a crashed/rate-limited/failed run is exactly the moment a
  glanceable light earns its keep.
- **Display states:** the above + `idle` (no active sessions).
- Optionally distinguish `attention` (agent asked a question mid-run) from `waiting` (permission
  gate); decide explicitly, may collapse into `waiting` for v1.
- **Version the vocabulary in the payload** (`schema: 1`) from day one.

### 2.2 Aggregation is configurable policy, not an invariant *(review fix)*
`cidoo_rgb.py`'s `waiting > working > ready` priority + stale-session reaping + settle-reapply is
the crown-jewel logic and must be lifted into the daemon — **but as the default of a configurable
strategy, not a hardcoded law.** With many sources (two CLIs + webhooks + a build), users will
disagree about precedence, and a forgotten `waiting` tab must not pin the light forever. Provide:
per-source enable/mute/weight, precedence config, and TTL. Keep the file-backed session store as
the crash-recovery substrate.

---

## 3. Trigger sources (input) — research-backed

### 3.1 AI coding CLIs — hook coverage confirmed
| Tool | working | finished | waiting-for-approval | Mechanism |
|---|---|---|---|---|
| **Claude Code** | `UserPromptSubmit` | `Stop` | `Notification` (`notification_type: permission_prompt` / `agent_needs_input`) | `settings.json` hooks, stdin JSON. ~29 events available. |
| **Gemini CLI** | `BeforeAgent` | `AfterAgent` | `Notification` (`notification_type: ToolPermission`) | `settings.json` hooks, stdin JSON. Observability-only. |
| **Codex CLI** | `UserPromptSubmit` (new hooks) | `notify` **or** `Stop` | `PermissionRequest` (**needs newer TOML `hooks`**) | `config.toml`. NB: legacy `notify` only fires turn-complete, **not** approval — must use the newer `[[hooks.*]]` for `waiting`. |
| **Aider** | ✗ | single generic beep | ✗ (conflated with finished) | Only `--notifications-command`, no payload. Lowest priority; needs PTY scraping for 3-state. |

Design implication: Claude Code + Gemini CLI are clean 3-state sources; Codex is 3-state via the
newer hooks; Aider is best-effort 1-state. Keep each source's event→state map in config.

### 3.2 The generic webhook + CLI primitive — the platform multiplier
Single highest-leverage feature. Turns a fixed integration list into a platform (prior art:
Luxafor webhook mode, Home Assistant webhooks, BetterTouchTool named triggers).

- **Server:** embedded HTTP bound strictly to `127.0.0.1` (loopback binding does **not** trigger
  macOS Local Network TCC), launchd-managed. This is the *same* ingest endpoint all other sources
  use — one transport (§5).
- **CLI shim + HTTP, one config:**
  ```
  knob trigger deploy-failed            # looks up rules.toml
  knob set --color '#ff0000' --pulse --duration 3s
  POST http://127.0.0.1:PORT/trigger/deploy-failed   (Authorization: Bearer <token>)
  ```
- Lets power users wire CI, PagerDuty/Datadog (via relay), Zapier/IFTTT, or any script to the
  light with zero app changes.

### 3.3 Built-in non-AI triggers (broad appeal, clean detection)
Prioritized from research — these make it a developer/knowledge-worker product, not an AI niche:
1. **Local command/build/test completion** via exit-code wrapping (`somecmd && knob done`) — zero
   permissions, zero network, perfectly reliable, reuses the working→done UX. *Strongest.*
2. **CI status** via `gh run watch` (exit code) — no webhook infra, huge GitHub Actions audience.
3. **Calendar meeting-soon / in-meeting** via **EventKit** (public, App-Store-safe, offline) —
   broadens past developers.
4. **Battery + thermal** via `IOPowerSources` / `ProcessInfo.thermalState` — push-based, no
   permissions, gives ambient value even with nothing else configured.

Deferred/fragile (documented, not v1): Slack/Discord (OAuth app burden), Focus/DND (needs Full
Disk Access, format churn → MAS rejection), per-app mic/camera attribution (breaks App Store),
now-playing via private MediaRemote (entitlement-enforced since macOS 15.4). Device-level
mic-in-use (`AVCaptureDevice` KVO, no TCC) is a safe "in a call" proxy if wanted.

---

## 4. Actuators (output) — research-backed

### 4.1 Richer adapter interface *(review fix)*
`apply(state, behavior)` is too thin. Define up front:
- `capabilities()` — per-key vs whole-board, effect vocabulary, brightness range, color support
  (recall: V65 ignores the color opcode `0x83`).
- `attach()` / `detach()` — **connection lifecycle is the #1 field failure for HID daemons**:
  unplug/replug, sleep/wake, multiple keyboards. Absent = every adapter reinvents it badly.
- `restore()` — put the user's lighting back on exit (they didn't buy a board stuck on your color).

### 4.2 The keyboards
| Adapter | Transport / reality | Status |
|---|---|---|
| **CIDOO V65** | raw HID `0xFF60`, `[0x07,…]` + `5A A5` trailer, never commit | ✅ built |
| **VIA/QMK (RAW enabled)** | standard VIA custom-value opcodes: `id_custom_set_value`=0x07, channel (rgb_matrix=3), value (brightness=1/effect=2/speed=3/color=4). Works **without the VIA app**. | new, high value |
| **Fallback** | menubar dot / sound / notification | new, guarantees baseline |

**"One adapter" is true only with caveats** (research): the board must have shipped
`RAW_ENABLE`/`VIA_ENABLE` firmware (many `default` keymaps don't → uncontrollable); **VIA v3
changed the opcode set** vs v2 (branch on protocol version); **Vial** shares the transport but is
a separate fork (`0xFE` prefix, self-describing) — handle or exclude explicitly; non-QMK boards
(many Keychron, Razer, Corsair, Logitech) are proprietary walls. Reuse existing raw-protocol tools
as reference: `qmk_hid`, `vitaly`, `srwi/qmk-via-api`; per-key beyond basic opcodes needs the
crowd-sourced `the-via/keyboards` definitions. **Notably, no existing "sync RGB to app status"
macOS product was found — the niche is unclaimed.**

### 4.3 Color control — a per-board capability, not a given *(user-flagged gap)*
Color is **not uniform** across boards, so the product must treat it as an optional capability
(hence `capabilities()` in §4.1), never a requirement.

- **VIA/QMK boards (easy path):** stock VIA's `id_custom_set_value` (0x07), rgb_matrix channel,
  `value_id 4` sets **global hue/sat** — clean and standard. But VIA has **no standard per-key
  color command**; true per-key needs a vendor-specific firmware extension.
- **CIDOO V65 (not yet solved):** the driver deliberately distinguishes states by **animation, not
  hue**, because arbitrary color isn't wired to the opcode we tried (`0x83` is a no-op). Research
  confirms: **no CIDOO entry exists in OpenRGB**, and OpenRGB's SinoWealth drivers target a
  different vendor (`0x258A`, not CIDOO's `0x320F`) with several *mutually incompatible* report
  formats (520-byte `06 08 …` raw RGB triples; 1032-byte `06 09 BC …` planar; 8-byte per-key
  `0A 0C 01 …` with a commit) — none using `0x83`. The board's real color protocol is **bespoke
  and can't be inferred from existing code**.
  - **To solve it:** capture USB traffic (Wireshark + USBPcap on Windows) while CIDOO's own
    lighting app sets a custom color; that reveals the actual sub-opcode + buffer layout. A
    direct-mode streaming approach is plausible (that's how the analogous boards work). Good
    open-source "help wanted" task — but keep the flash-safety rules (§4.4): find the color opcode,
    **not** the commit opcode.
- **Design rule:** states must remain distinguishable **without color** (as CIDOO does today, via
  animation). Color is an *enhancement* on capable boards — the mapping UI offers color where
  `capabilities()` reports it, and falls back to effect/animation where it doesn't. Never ship a
  state scheme that's ambiguous in monochrome.

### 4.4 Flash-safety rules — enforce on EVERY adapter
The bricking/wear risk is real (QMK EEPROM-corruption issues exist) but **the danger is opcode
choice, not rate** — volatile paths can stream at full frame rate forever with zero wear.
1. **Blacklist the commit/save opcode (`0x09` / `id_custom_save`) at the transport layer** — not
   "remember not to call it." This is the single rule that generalizes your CIDOO policy.
2. **Prefer a genuine direct/streaming mode** where the device has one (OpenRGB's
   `SETCUSTOMMODE`+`UPDATELEDS` pattern) — architecturally incapable of flash writes (RAM buffer only).
3. For QMK firmware you control: only `_noeeprom` variants (`rgb_matrix_mode_noeeprom`,
   `rgb_matrix_sethsv_noeeprom`, …); never the non-suffixed sibling in a hot path.
4. **Gotcha:** VIA's *own app* auto-saves (`id_custom_save`) after a debounce — so speaking raw
   VIA HID yourself is *safer* than proxying through VIA, because you control whether `0x09` ever
   goes out.
5. **Power-cycle revert is your canary:** flash untouched ⇒ board reverts on replug. If it
   doesn't, a save path leaked — find and block it before shipping that adapter.
6. Unknown controllers with no published endurance spec (e.g. SinoWealth SH68F90): zero
   persistence writes, ever — the existing CIDOO posture.

---

## 5. Ingest transport & daemon

- **One localhost HTTP endpoint** (`127.0.0.1:PORT/…`) for all sources — CLIs POST via a shim, the
  webhook primitive and (future) browser extension need HTTP anyway. Don't run two transports.
- **Security *(review fix — must be more than one line)*:** bearer token in a user-only-readable
  file, passed to clients via the configurator (not URL-embedded); strict `Origin`/CORS allowlist;
  reject unauthenticated requests with nothing identifying (the port *will* be scanned — localhost
  probing is a known fingerprinting vector).
- **Degrade gracefully when the daemon is down *(review fix)*:** hooks must fail fast (~100 ms
  timeout) so Claude Code hook latency never becomes user-visible; the CLI shim falls back to
  writing the file-backed session store, which the daemon replays on restart. This preserves the
  original file-per-session robustness.
- Daemon owns: ingest, session store, configurable aggregation, config, device lifecycle,
  dispatch to actuator(s).

---

## 6. Configurator UI
Given the webhook/extension already imply an HTTP surface, a **local web UI served by the daemon**
is the most consistent v1 choice (one surface, no native-app signing story yet). It should:
- Detect/pick the active keyboard (ship the README's `ioreg` VID/PID helper as a "detect my
  keyboard" action).
- Map each state → effect/color/brightness (live preview is post-v1 polish, not v1).
- Toggle sources, edit event→state maps, set aggregation precedence/weights/TTL.
- Configure the knob→scroll module (speed, per-app), write-through to Hammerspoon **and own the
  conflict story** if the user also hand-edits those files.
- Show live current state + active sessions (support/debug aid).

A SwiftUI menubar app is the nicer long-term feel — deferred until packaging is settled (§7).

---

## 7. Packaging, lifecycle & legal

### 7.1 Do the signing/notarization spike in Phase 1 *(review fix — hidden dependency)*
Notarization, launchd-under-TCC, and Input-Monitoring prompts routinely force architecture
changes, and **Python-in-a-signed-notarized-bundle (py2app/PyInstaller) is a known swamp.** The
"Python for v1" choice is actually *gated* by this. So sign+notarize a hello-world Python daemon +
launchd agent **before** building four phases of Python. If it's miserable, pick Go/Swift now.

Also required and currently missing:
- **macOS Input Monitoring is a hard, device-wide consent gate** (the raw-HID interface rides a
  composite keyboard device, so macOS blocks `IOHIDDeviceOpen` until granted). Bake the prompt +
  explanation into onboarding.
- **Clean uninstaller** — the product injects launchd agents, Karabiner rules, Hammerspoon config,
  and hooks into users' Claude/Codex/Gemini settings. Merge-not-clobber on install (already done
  for Claude), full removal on uninstall.
- **Diagnostics/debug-bundle** command — §5 accepts support obligation; produce the artifact that
  makes support possible.

### 7.2 Legal / ethical — research-backed, low-risk if disciplined
- **Reverse-engineering:** passively observing USB traffic and independently reimplementing a
  functional lighting protocol, sold commercially, sits on repeatedly-won ground — *Sega v.
  Accolade*, *Sony v. Connectix* (commercial competing products, both won on fair use),
  *Lexmark v. Static Control* (DMCA can't block interoperable accessories), plus §102(b)
  (protocols are unprotectable methods) and the §1201(f) interoperability exception (and passive
  sniffing usually doesn't even trigger §1201). OpenRGB has run this playbook for years without
  reported takedowns.
- **Keep clean-room documentation** as evidentiary insurance: spec from observed traffic only, no
  manufacturer code/strings/tables copied (the *Atari v. Nintendo* loss was about illicitly
  obtained source, not RE itself).
- **Trademark:** "works with CIDOO V65" / "supports Model X" is nominative fair use (*New Kids on
  the Block*) — plain text, no logos/trade dress, add an "unaffiliated" disclaimer. Never imply
  partnership with CIDOO/Anthropic/OpenAI/Google.
- **Separate, weaker risk:** a manufacturer EULA anti-reverse-engineering clause (contract, not
  copyright; enforceability against third-party reimplementers is split). And a well-funded vendor
  can send a nuisance C&D regardless of merit — a business cost, not a doctrinal weakness.
- **Preserve upstream licenses:** Hammerspoon (MIT), Karabiner-Elements (public-domain-ish),
  hidapi (BSD side), Ghostty (MIT) — all permit commercial redistribution; bundle attributions.
- **Transparency:** be loud about the event tap + HID driver + permissions; quiet installers lose
  the security-conscious buyer.

---

## 8. Open-source strategy (replaces the commercial-risk analysis)

The original draft's biggest risk was the *paid* addressable market — a sliver of buyers who were
also the most likely to DIY. **Open-sourcing dissolves that risk rather than mitigating it:** the
people most able to rebuild it are now the people most likely to *contribute* to it. The strategy
shifts from "capture willingness-to-pay" to "maximize adoption and make contribution easy."

What that changes:
- **The moat becomes the community, not secrecy.** The reverse-engineered protocols, the safe-write
  rules, the aggregation logic, and the adapter interfaces are all published — value accrues from
  being the *canonical* place these live (like OpenRGB is for RGB control).
- **Adapters are the contribution surface.** A clean source-adapter and actuator-adapter API (with
  a documented "add your keyboard" / "add your tool" guide) turns the per-board/per-site treadmill
  from a maintenance burden you carry alone into distributed community work. Ship 2–3 of each as
  worked examples; let contributors extend.
- **Lower the try-it barrier.** The WebHID tester (§1) + a one-command installer + honest hardware
  support table drive adoption more than any paid landing page would.

Remaining real risks (now maintenance/trust, not revenue):
- **Maintenance treadmill** — site redesigns, macOS TCC changes, firmware revs. Mitigation: keep
  fragile per-site/per-board work at the community edge (adapters, board-definition contributions),
  keep the core small and stable, and lean on crowd-sourced definitions (`the-via/keyboards`).
- **Safety & trust** — an open project that installs an event tap + HID driver must be auditable:
  clear code, no obfuscation, documented permissions, and the never-write-flash guarantee visible
  in the source. This is an asset open source gives you for free vs. a closed binary.
- **Bus factor / sustainability** — optional funding (GitHub Sponsors) is fine, but design so the
  project survives without any single maintainer: small core, good docs, example-driven adapters.

---

## 9. Roadmap *(resequenced per review)*

**Phase 0 — Open-source foundation & de-risk (before building the daemon)**
- Add `LICENSE` (MIT), `CONTRIBUTING.md` (esp. the "add a keyboard / add a source" adapter guide),
  a hardware-support table, and a code of conduct. Publish the repo + the `docs/` landing page.
- Confirm RGB-protocol provenance is clean-room (§7.2) — matters even more when the code is public.
- **Signing/notarization spike** → settle Python-vs-Go (§7.1). (Still relevant: users install a
  daemon; unsigned Gatekeeper friction hurts open-source adoption too.)

**Phase 1 — Core engine + one demoable product**
- Daemon: localhost ingest (+ token/CORS/degradation), file-backed session store, configurable
  aggregation (lift from `cidoo_rgb.py`), device lifecycle (`attach/detach/restore`).
- Source-adapter + actuator-adapter interfaces (`capabilities/apply`).
- Keep CIDOO V65 + Claude Code working end-to-end (parity), **plus a minimal UI** (device detect +
  state→color mapping) — one keyboard + one tool + a UI is demoable; three adapters and no UI is not.

**Phase 2 — Breadth that widens the market**
- **Generic webhook + CLI primitive** (highest leverage) and **local command/build/test wrapper**.
- Gemini CLI + Codex source adapters.
- VIA/QMK actuator (standard opcodes, RAW-enabled boards) + fallback actuator.
- Add `error` state end-to-end.

**Phase 3 — Configurator UI (full) + ambient built-ins**
- Full UI: source toggles, event→state maps, aggregation precedence, knob/scroll settings, live
  state view. EventKit calendar + battery/thermal built-ins.

**Phase 4 — Packaging & distribution**
- Notarized installer, launchd, Input-Monitoring onboarding, **uninstaller + diagnostics bundle**.
- Distribution: GitHub releases + a **Homebrew tap/cask** (the natural open-source channel).
- Optional **GitHub Sponsors**; no activation/licensing (it's MIT).

**Post-v1 (deferred, with rationale):** browser extension (a *second product* — Manifest V3
content-script → service-worker → `fetch(localhost)` with `host_permissions`, DOM `data-testid`/
ARIA + stop-button + `webRequest` timing signals, CWS privacy-policy review, and real per-redesign
brittleness — serves the weakest use case since web-tool users are already looking at the browser);
other-CIDOO/per-board RE (treadmill, near-zero market delta over V65 + VIA/QMK); Cursor/desktop
heuristics; SwiftUI menubar app; Slack/Discord/email; Windows/Linux (needs entirely different input
plumbing — separate product line).

---

## 10. Open decisions
- **Daemon runtime:** Python (reuse proven code) vs Go/Swift — *decided by the Phase 0 packaging spike*, not by preference.
- **`attention` vs `waiting`:** separate states or collapse for v1.
- **Vial boards:** support via their self-describing protocol, or exclude and document.
- **Repo name / org:** the product name ("Knob Status" is a placeholder) and whether it lives under a personal account or a dedicated org (matters for community perception + bus factor).
