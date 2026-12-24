#!/usr/bin/env python3
"""Opt-in Hyprland Lua shortcuts, with live conflict checks and owned blocks."""
import contextlib
import fcntl
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import sys
import tempfile

MODIFIERS = {"SUPER": 64, "CTRL": 4, "ALT": 8, "SHIFT": 1}
SUBMAP_NAME = "omaplug-capture"
SUBMAP_BLOCK = (
    "-- omaplug-capture-start\n"
    'hl.define_submap("omaplug-capture", function()\n'
    '  hl.bind("SUPER + CTRL + ALT + SHIFT + BACKSPACE", hl.dsp.submap("reset"), '
    '{ description = "Omaplug: leave shortcut capture" })\n'
    "end)\n"
    "-- omaplug-capture-end\n"
)
SUBMAP_PATTERN = re.compile(
    r"-- omaplug-capture-start\n.*?-- omaplug-capture-end\n", re.S)
BLOCK_PATTERN = re.compile(
    r"\n-- omaplug-shortcut-start: ([A-Za-z0-9][A-Za-z0-9._-]*)\n"
    r".*?-- omaplug-shortcut-end: \1\n", re.S)


KEY_NAME = r"(?:[A-Z0-9]|F(?:[1-9]|1[0-2])|SLASH|SPACE|RETURN|TAB|ESCAPE|HOME|END|INSERT|DELETE|PAGEUP|PAGEDOWN|UP|DOWN|LEFT|RIGHT|PERIOD|COMMA|MINUS|EQUAL|BRACKETLEFT|BRACKETRIGHT|SEMICOLON|APOSTROPHE|GRAVE|BACKSLASH)"

# XKB keycodes (evdev + 8) for Hyprland's keycode bindings, on a US layout.
# shortcut: US layout only; keycode comparison needs a keymap lookup for others.
KEY_CODES = {
    "1": 10, "2": 11, "3": 12, "4": 13, "5": 14, "6": 15, "7": 16,
    "8": 17, "9": 18, "0": 19, "MINUS": 20, "EQUAL": 21, "TAB": 23,
    "Q": 24, "W": 25, "E": 26, "R": 27, "T": 28, "Y": 29, "U": 30,
    "I": 31, "O": 32, "P": 33, "BRACKETLEFT": 34, "BRACKETRIGHT": 35,
    "RETURN": 36, "A": 38, "S": 39, "D": 40, "F": 41, "G": 42, "H": 43,
    "J": 44, "K": 45, "L": 46, "SEMICOLON": 47, "APOSTROPHE": 48,
    "GRAVE": 49, "BACKSLASH": 51, "Z": 52, "X": 53, "C": 54, "V": 55,
    "B": 56, "N": 57, "M": 58, "COMMA": 59, "PERIOD": 60, "SLASH": 61,
    "SPACE": 65, "ESCAPE": 9, "F1": 67, "F2": 68, "F3": 69, "F4": 70,
    "F5": 71, "F6": 72, "F7": 73, "F8": 74, "F9": 75, "F10": 76,
    "F11": 95, "F12": 96, "HOME": 110, "UP": 111, "PAGEUP": 112,
    "LEFT": 113, "RIGHT": 114, "END": 115, "DOWN": 116, "PAGEDOWN": 117,
    "INSERT": 118, "DELETE": 119,
}
KEY_ALIASES = {
    ".": "PERIOD", ",": "COMMA", "/": "SLASH", "-": "MINUS", "=": "EQUAL",
    "[": "BRACKETLEFT", "]": "BRACKETRIGHT", ";": "SEMICOLON",
    "'": "APOSTROPHE", "`": "GRAVE", "\\": "BACKSLASH",
}


def combination(value):
    parts = [p.strip().upper().replace("CONTROL", "CTRL") for p in value.split("+")]
    parts = [KEY_ALIASES.get(p, p) for p in parts]
    keys = [p for p in parts if p not in MODIFIERS]
    mods = [p for p in parts if p in MODIFIERS]
    if (len(keys) != 1 or not mods or len(set(parts)) != len(parts)
            or not re.fullmatch(KEY_NAME, keys[0])):
        raise ValueError("Use a modifier + supported key.")
    ordered = [m for m in MODIFIERS if m in mods]
    return " + ".join(ordered + keys), sum(MODIFIERS[m] for m in ordered), keys[0]


def command(args):
    result = subprocess.run(args, capture_output=True, text=True, timeout=10)
    if result.returncode:
        raise ValueError(result.stderr.strip() or result.stdout.strip() or "Command failed: " + args[0])
    return result.stdout.strip()


def block(plugin, combo, replace=False, action="toggle"):
    return (f"\n-- omaplug-shortcut-start: {plugin}\n"
            + ("hl.unbind(" + json.dumps(combo) + ")\n" if replace else "")
            + "o.bind(" + ", ".join(json.dumps(s) for s in
              (combo, "Omaplug: " + plugin, "omarchy-shell shell " + action + " " + plugin)) + ")\n"
            + f"-- omaplug-shortcut-end: {plugin}\n")


def saved(raw, plugin):
    pattern = re.compile(r"\n-- omaplug-shortcut-start: " + re.escape(plugin)
                         + r"\n.*?-- omaplug-shortcut-end: " + re.escape(plugin) + r"\n", re.S)
    matches = pattern.findall(raw)
    if not matches:
        if "omaplug-shortcut-start: " + plugin + "\n" in raw:
            raise ValueError("The saved shortcut block was edited. Please review bindings.lua.")
        return "", raw
    if len(matches) != 1:
        raise ValueError("Multiple shortcut blocks found for this plugin.")
    match = re.search(r'o\.bind\("([^"\n]+)"', matches[0])
    # Older versions saved XKB key names with their original casing. Validate
    # the exact owned block without applying the current capture allowlist.
    if (not match or not re.fullmatch(
            r"(?:SUPER|CTRL|ALT|SHIFT)(?: \+ (?:SUPER|CTRL|ALT|SHIFT))* \+ (?:[A-Za-z0-9_]+|code:[0-9]+)", match[1])
            or matches[0] not in (block(plugin, match[1]), block(plugin, match[1], True),
                                  block(plugin, match[1], False, "summon"),
                                  block(plugin, match[1], True, "summon"))):
        raise ValueError("The saved shortcut was edited manually. Please review bindings.lua.")
    return match[1], pattern.sub("", raw)


def assigned(raw):
    result = {}
    for match in BLOCK_PATTERN.finditer(raw):
        plugin = match.group(1)
        if plugin in result:
            continue
        try:
            combo, _ = saved(raw, plugin)
        except ValueError:
            continue
        if combo:
            result[plugin] = combo
    return result


def list_shortcuts():
    path = Path.home() / ".config/hypr/bindings.lua"
    if not path.exists():
        raise ValueError("This shortcut editor currently requires Omarchy's Lua bindings.lua configuration.")
    raw, _ = read(path)
    return {"shortcuts": assigned(raw)}


def current_layout():
    try:
        data = json.loads(command(["hyprctl", "-j", "getoption", "input:kb_layout"]))
        return str(data.get("str", "")).strip().lower()
    except (OSError, ValueError, TypeError, subprocess.TimeoutExpired):
        return ""


def conflict(bindings, combo, plugin, own_combo="", layout="us"):
    _, mask, key = combination(combo)
    own_ignored = False
    for binding in bindings:
        # Conservatively consider submaps too. A future submap must not steal this shortcut.
        if int(binding.get("modmask", 0)) & ~2 != mask:  # Caps Lock is not a chosen modifier.
            continue
        if binding.get("mouse"):
            continue
        bound_key = str(binding.get("key", "")).upper()
        code = 0
        try:
            code = int(binding.get("keycode", 0) or 0)
        except (TypeError, ValueError):
            code = 0
        if not code and bound_key.startswith("CODE:"):
            try:
                code = int(bound_key[5:])
            except ValueError:
                code = 0
        expected_code = KEY_CODES.get(key)
        uncertain = bool(binding.get("submap"))
        matched = bound_key == key
        if not matched and binding.get("catch_all"):
            matched = True
            uncertain = True
        elif not matched and code:
            if expected_code is None or layout != "us":
                matched = True
                uncertain = True
            elif code == expected_code:
                matched = True
        elif not matched and bound_key.startswith("CODE:"):
            matched = True
            uncertain = True
        if not matched:
            continue
        own_match = bound_key == key or (bool(code) and code == expected_code)
        if (not own_ignored and combo == own_combo and own_match
                and binding.get("description") == "Omaplug: " + plugin):
            own_ignored = True
            continue
        action = binding.get("description") or binding.get("arg") or binding.get("dispatcher") or "another action"
        if uncertain or binding.get("catch_all") or binding.get("submap"):
            return "Cannot confirm availability for this binding (" + action + "). Choose another combination."
        return "Already assigned to " + action + ". Select Replace to use this shortcut."
    return ""


def read(path):
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, encoding="utf-8") as stream:
        info = os.fstat(stream.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_size > 1024 * 1024:
            raise ValueError("Expected a user-owned regular bindings.lua file under 1 MiB.")
        return stream.read(), stat.S_IMODE(info.st_mode)


def write(path, raw, mode):
    fd, temporary = tempfile.mkstemp(prefix=".omaplug-shortcut-", dir=path.parent)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as stream:
            os.fchmod(stream.fileno(), mode)
            stream.write(raw)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def bindings_path():
    path = Path.home() / ".config/hypr/bindings.lua"
    if not path.exists():
        raise ValueError("This shortcut editor currently requires Omarchy's Lua bindings.lua configuration.")
    return path


@contextlib.contextmanager
def shortcut_lock(path):
    lock = os.open(path.parent / ".omaplug-shortcuts.lock", os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    with os.fdopen(lock, "w") as stream:
        info = os.fstat(stream.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid():
            raise ValueError("Unsafe shortcut lock file.")
        fcntl.flock(stream, fcntl.LOCK_EX | fcntl.LOCK_NB)
        yield


def reload_config():
    try:
        before = command(["hyprctl", "submap"]).strip()
    except (ValueError, subprocess.TimeoutExpired):
        before = ""
    command(["hyprctl", "reload"])
    if before == SUBMAP_NAME:
        command(["hyprctl", "dispatch", 'hl.dsp.submap("omaplug-capture")'])


def ensure_capture_submap(path):
    raw, mode = read(path)
    blocks = SUBMAP_PATTERN.findall(raw)
    if len(blocks) == 1 and blocks[0] == SUBMAP_BLOCK:
        return False, raw, mode
    cleaned = SUBMAP_PATTERN.sub("", raw).rstrip("\n")
    updated = (cleaned + "\n\n" if cleaned else "") + SUBMAP_BLOCK
    write(path, updated, mode)
    return True, raw, mode


def capture_start():
    path = bindings_path()
    with shortcut_lock(path):
        changed, raw, mode = ensure_capture_submap(path)
        if changed:
            try:
                command(["hyprctl", "reload"])
                errors = command(["hyprctl", "configerrors"])
                if errors:
                    raise ValueError(errors)
            except (OSError, ValueError, subprocess.TimeoutExpired) as error:
                write(path, raw, mode)
                command(["hyprctl", "reload"])
                raise ValueError("Could not prepare shortcut capture. " + str(error))
    command(["hyprctl", "dispatch", 'hl.dsp.submap("omaplug-capture")'])
    if command(["hyprctl", "submap"]).strip() != SUBMAP_NAME:
        raise ValueError("Could not start shortcut capture.")
    return {"message": "Shortcut capture ready."}


def capture_stop():
    try:
        current = command(["hyprctl", "submap"]).strip()
    except (ValueError, subprocess.TimeoutExpired):
        return {"message": "Shortcut capture stopped."}
    if current == SUBMAP_NAME:
        command(["hyprctl", "dispatch", 'hl.dsp.submap("reset")'])
    return {"message": "Shortcut capture stopped."}


def run(action, plugin, value=""):
    if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", plugin) or ".." in plugin:
        raise ValueError("Invalid plugin ID.")
    path = Path.home() / ".config/hypr/bindings.lua"
    if not path.exists():
        raise ValueError("This shortcut editor currently requires Omarchy's Lua bindings.lua configuration.")
    if action == "test":
        if command(["omarchy-shell", "shell", "summon", plugin]) != "ok":
            raise ValueError("This plugin has no available popup. Keep it enabled and on the bar, or choose another plugin.")
        return {"message": "Plugin opened. Return to Omaplug to save your shortcut."}
    raw, mode = read(path)
    own, _ = saved(raw, plugin)
    if action == "status":
        return {"shortcut": own, "message": "Saved shortcut: " + own if own else "No shortcut assigned."}
    combo = combination(value)[0] if action in ("check", "save", "replace") else ""
    if action in ("save", "replace"):
        plugins = json.loads(command(["omarchy-shell", "shell", "listPlugins"]))
        if not any(p.get("id") == plugin and p.get("enabled") is True for p in plugins):
            raise ValueError("Enable the plugin before saving a launch shortcut.")
    if action in ("check", "save", "replace"):
        bindings = json.loads(command(["hyprctl", "-j", "binds"]))
        if not isinstance(bindings, list):
            raise ValueError("Could not read current keyboard bindings.")
        layout = current_layout()
        message = conflict(bindings, combo, plugin, own, layout)
        if message.startswith("Cannot confirm"):
            raise ValueError(message)
        if message and action != "replace":
            return {"shortcut": own, "pendingShortcut": combo, "message": message}
        if action == "check":
            return {"shortcut": combo, "message": "Available: " + combo}
    if action not in ("save", "replace", "remove"):
        raise ValueError("Unknown shortcut operation.")
    with shortcut_lock(path):
        raw, mode = read(path)
        own, base = saved(raw, plugin)
        if combo:
            message = conflict(json.loads(command(["hyprctl", "-j", "binds"])), combo, plugin, own, layout)
            if message.startswith("Cannot confirm"):
                raise ValueError(message)
            if message and action != "replace":
                return {"shortcut": own, "pendingShortcut": combo, "message": message}
        if command(["hyprctl", "configerrors"]):
            raise ValueError("Fix the existing Hyprland configuration errors before saving shortcuts.")
        replacing = action == "replace" or (combo == own and block(plugin, own, True) in raw)
        updated = base + block(plugin, combo, replacing) if combo else base
        if updated == raw:
            return {"shortcut": combo, "message": "Shortcut unchanged."}
        if read(path)[0] != raw:
            raise ValueError("Bindings changed while saving. Please try again.")
        write(path, updated, mode)
        try:
            reload_config()
            errors = command(["hyprctl", "configerrors"])
            if errors:
                raise ValueError(errors)
        except (ValueError, subprocess.TimeoutExpired) as error:
            if read(path)[0] == updated:
                write(path, raw, mode)
                reload_config()
                remaining = command(["hyprctl", "configerrors"])
                raise ValueError("Shortcut was not saved; previous bindings restored. " + str(error)
                                 + (" Remaining configuration errors: " + remaining if remaining else ""))
            raise ValueError("Bindings changed externally; please review bindings.lua. " + str(error))
    return {"shortcut": combo, "message": "Shortcut saved." if combo else "Shortcut removed."}


if __name__ == "__main__":
    try:
        args = sys.argv[1:]
        if args == ["list"]:
            print(json.dumps(list_shortcuts()))
        elif args == ["capture-start"]:
            print(json.dumps(capture_start()))
        elif args == ["capture-stop"]:
            print(json.dumps(capture_stop()))
        else:
            if len(sys.argv) not in (3, 4):
                raise ValueError("Expected operation, plugin ID, and optional shortcut.")
            print(json.dumps(run(*sys.argv[1:])))
    except (OSError, ValueError, subprocess.TimeoutExpired) as error:
        print(json.dumps({"error": str(error)}))
        sys.exit(1)
