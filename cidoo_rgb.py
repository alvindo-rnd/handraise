#!/usr/bin/env python3
"""Drive the CIDOO V65 RGB backlight over its vendor HID interface (macOS).

Discovered protocol (see README "How the RGB control was found"):
  - Wired, the board is VID 0x320F PID 0x5055 and exposes a VIA-ish raw-HID
    interface on usage_page 0xFF60 / usage 0x61 (the ONLY interface macOS lets
    us open — the RGB-matrix interface 0xFF1C is bundled with the keyboard
    collection and is blocked by macOS).
  - RGB is controlled with command 0x07 + a vendor sub-opcode, and every packet
    needs a trailing 0x5A 0xA5 magic. We only ever change the *effect* (0x81);
    we never send the save/commit command (0x09), so nothing is written to
    flash and everything reverts on power-cycle. This cannot brick the board.
  - Setting an arbitrary color (0x83) is NOT wired on this board, so states are
    distinguished by animation, not hue. The keyboard keeps its stored color.

Effect ids on this board (empirically): 0=off 1=static 2=fast 3=pulsing
  4=color-cycle 5=breathing 6=static.

Usage:  cidoo_rgb.py <state>       state in STATES below (default: ready)
        cidoo_rgb.py --notification   read a Claude Code Notification hook
                                      payload on stdin; pulse only when Claude
                                      needs a permission/tool decision,
                                      otherwise go static ("ready").
        cidoo_rgb.py --list
        cidoo_rgb.py --effect <id> [--brightness 0-255]
Exit code is always 0 for known states so it never breaks a Claude Code hook.
"""
import os
import sys
import time

VID, PID = 0x320F, 0x5055

BASE = os.path.expanduser("~/.config/cidoo-rgb")
# Remembers the effect we last pushed to the keyboard so an unchanged aggregate
# skips the write entirely (belt-and-suspenders against any firmware persist).
STATE_CACHE = os.path.join(BASE, ".last_state")
# One file per Claude session (keyed by the hook's session_id). The keyboard
# shows the *aggregate* across all live sessions, so one split finishing never
# yanks the light static while another split is still working. See _aggregate().
SESS_DIR = os.path.join(BASE, "sessions")
# A session file older than this (seconds) is treated as dead and ignored/reaped
# — covers a crashed session that never fired its Stop hook.
SESS_TTL = 6 * 60 * 60

# state -> effect id. Edit freely.
STATES = {
    "working": 3,   # pulsing    -> Claude is thinking/running
    "ready":   6,   # static     -> your turn
    "waiting": 5,   # breathing  -> Claude needs input / permission
    "off":     0,   # backlight off
}

# When several sessions are in different states, the most-attention-worthy one
# wins. "off" is never a session state; it's only ever set explicitly by hand.
PRIORITY = ["waiting", "working", "ready"]

def _find():
    import hid
    for d in hid.enumerate(VID, PID):
        if d.get("usage_page") == 0xFF60 and d.get("usage") == 0x61:
            return d["path"]
    return None

def _send(effect, brightness=None):
    """Send effect (and optional brightness). Silent no-op if unplugged."""
    try:
        import hid
    except Exception:
        return False
    path = _find()
    if not path:
        return False  # keyboard not on USB (e.g. Bluetooth mode) -> no-op
    h = hid.device()
    try:
        h.open_path(path)
    except Exception:
        return False
    try:
        def cmd(sub, *vals):
            p = [0x07, sub] + list(vals)
            p = p + [0] * (32 - len(p))
            p[30] = 0x5A
            p[31] = 0xA5          # mandatory trailer; NO save command ever sent
            h.write(bytes([0x00] + p))
        if brightness is not None:
            cmd(0x80, brightness & 0xFF)
        cmd(0x81, effect & 0xFF)
        return True
    finally:
        h.close()

def _read_payload():
    """Read the Claude Code hook payload (JSON on stdin), or {} if none.

    Manual CLI invocations have a tty on stdin (no payload) and must not block,
    so we only read when stdin is a pipe.
    """
    import json
    try:
        if sys.stdin.isatty():
            return {}
        return json.load(sys.stdin) or {}
    except Exception:
        return {}


def _state_from_notification(data):
    """Map a Claude Code Notification payload to a state.

    Notification messages are things like "Claude needs your permission to use
    Bash" (a decision is required -> pulse) vs "Claude is waiting for your
    input" (just your turn -> static). Anything we can't read falls back to
    'ready' so an idle notification never leaves it pulsing.
    """
    msg = str(data.get("message", "")).lower()
    # Log the raw message so the matcher can be tuned to real payloads.
    try:
        with open(os.path.join(BASE, "notify.log"), "a") as f:
            f.write(msg + "\n")
    except OSError:
        pass
    # Pulse ONLY for genuine permission/approval requests. Everything else
    # (including idle "waiting for your input") is just your turn -> static.
    # "needs your input" must NOT match here, so match on "permission" only.
    if "permission" in msg or "approve" in msg:
        return "waiting"
    return "ready"


def _record_session(session_id, state):
    """Persist this session's state, then return the aggregate across all live
    sessions. Reaps session files that have gone stale (crashed sessions)."""
    try:
        os.makedirs(SESS_DIR, exist_ok=True)
        safe = "".join(c for c in str(session_id) if c.isalnum() or c in "-_")
        with open(os.path.join(SESS_DIR, safe or "default"), "w") as f:
            f.write(state)
    except OSError:
        pass
    return _aggregate()


def _aggregate():
    """Collapse every live session's state into the one the keyboard shows."""
    now = time.time()
    live = set()
    try:
        for name in os.listdir(SESS_DIR):
            path = os.path.join(SESS_DIR, name)
            try:
                if now - os.path.getmtime(path) > SESS_TTL:
                    os.remove(path)  # stale -> crashed session, forget it
                    continue
                with open(path) as f:
                    live.add(f.read().strip())
            except OSError:
                pass
    except OSError:
        pass
    for state in PRIORITY:            # waiting > working > ready
        if state in live:
            return state
    return "ready"                    # no live sessions -> your turn

# When a session finishes we flash static for this long (seconds) before
# settling back to whatever the other live sessions are doing.
SETTLE_SECS = 5


def _apply(state, brightness=None, force=False):
    """Push `state` to the keyboard unless it's already showing (cache check),
    and remember it only if the write actually reached the keyboard."""
    if not force:
        try:
            with open(STATE_CACHE) as f:
                if f.read().strip() == state:
                    return
        except OSError:
            pass
    if _send(STATES[state], brightness):
        try:
            os.makedirs(os.path.dirname(STATE_CACHE), exist_ok=True)
            with open(STATE_CACHE, "w") as f:
                f.write(state)
        except OSError:
            pass


def _spawn_settle():
    """Detach a child that waits SETTLE_SECS then applies the current aggregate.
    Lets a finished tab flash static, then return to another tab's busy state."""
    try:
        import subprocess
        subprocess.Popen(
            [sys.executable, os.path.abspath(__file__), "--settle"],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
    except Exception:
        pass


def main(argv):
    if "--list" in argv:
        for k, v in STATES.items():
            print(f"{k:8s} -> effect {v}")
        return 0
    brightness = None
    if "--brightness" in argv:
        brightness = int(argv[argv.index("--brightness") + 1])
    if "--effect" in argv:
        _send(int(argv[argv.index("--effect") + 1]), brightness)
        return 0

    # Internal: the detached settle step — sleep, then show the live aggregate.
    if "--settle" in argv:
        time.sleep(SETTLE_SECS)
        _apply(_aggregate())
        return 0

    # Read the hook payload once (session_id lives here, and the Notification
    # message). Empty {} for manual CLI runs.
    payload = _read_payload()

    if "--notification" in argv:
        my_state = _state_from_notification(payload)
    else:
        my_state = next((a for a in argv[1:] if not a.startswith("-")), "ready")
    if my_state not in STATES:
        print(f"unknown state {my_state!r}; known: {', '.join(STATES)}", file=sys.stderr)
        return 2

    # Record THIS session's state. A manual CLI run (no session_id) just applies
    # its state directly. Per-session tracking is what makes the light survive
    # ghostty splits: one split going idle can't override another still working.
    session_id = payload.get("session_id")
    if not (session_id and my_state != "off"):
        _apply(my_state, brightness)
        return 0

    aggregate = _record_session(session_id, my_state)

    # A finish ("ready") flashes static immediately to acknowledge THIS tab,
    # then a detached settle returns to the other sessions' state after a beat.
    # Any still-busy state applies the aggregate right away (no blip).
    if my_state == "ready":
        _apply("ready", brightness, force=True)
        if aggregate != "ready":
            _spawn_settle()
    else:
        _apply(aggregate, brightness)
    return 0

if __name__ == "__main__":
    sys.exit(main(sys.argv))
