#!/usr/bin/env python3
"""Move an in-place Omaplug install from the retired `omaplug` id to the
relisted `io.github.fross100.omaplug` id.

Omarchy registers a plugin by its manifest id, so after an in-place update the
old `shell.json` entry no longer matches and the widget stops loading. Run this
once after updating, while the old folder is still named `omaplug`:

    python3 ~/.config/omarchy/plugins/omaplug/migrate-relist.py

It renames the plugin folder, rewrites the matching ids in shell.json (keeping
placement and widget settings), fixes the optional Omarchy menu action, and asks
the shell to reload. Reinstalling with `omarchy plugin remove omaplug` followed
by `omarchy plugin add ... --enable` is the alternative and does not need this.
"""
import fcntl
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

OLD_ID = "omaplug"
NEW_ID = "io.github.fross100.omaplug"
MENU_OLD_ACTIONS = (
    "omarchy-shell shell toggle omaplug",
    "omarchy-shell omaplug open",
)
MENU_NEW_ACTION = "omarchy-shell shell toggle " + NEW_ID


def config_home() -> Path:
    return Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config")


def fail(message: str) -> None:
    print("migrate-relist: " + message, file=sys.stderr)
    raise SystemExit(1)


def read_text(path: Path) -> str:
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, "r", encoding="utf-8") as stream:
        return stream.read()


def write_text(path: Path, text: str, mode: int) -> None:
    fd, temporary = tempfile.mkstemp(prefix=".migrate-relist-", dir=path.parent)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as stream:
            stream.write(text)
            stream.flush()
            os.fsync(stream.fileno())
        os.chmod(temporary, mode)
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def replace_entry(entry):
    """Replace the plugin id in a layout entry, string id, or drawer child."""
    if isinstance(entry, str):
        return NEW_ID if entry == OLD_ID else entry
    if isinstance(entry, dict):
        # Copy instead of mutating: callers compare the migrated list to the
        # original to decide whether shell.json needs writing.
        result = dict(entry)
        if result.get("id") == OLD_ID:
            result["id"] = NEW_ID
        for key in ("widgets", "items"):
            children = result.get(key)
            if isinstance(children, list):
                result[key] = [replace_entry(child) for child in children]
        return result
    return entry


def migrate_config(config: dict) -> bool:
    changed = False
    bar = config.get("bar")
    if isinstance(bar, dict):
        if bar.get("id") == OLD_ID:
            bar["id"] = NEW_ID
            changed = True
        layout = bar.get("layout")
        if isinstance(layout, dict):
            for section, entries in list(layout.items()):
                if not isinstance(entries, list):
                    continue
                migrated = [replace_entry(entry) for entry in entries]
                if migrated != entries:
                    layout[section] = migrated
                    changed = True
        folder = bar.get("pluginFolder")
        if isinstance(folder, dict):
            for key in ("widgets", "items"):
                entries = folder.get(key)
                if not isinstance(entries, list):
                    continue
                migrated = [replace_entry(entry) for entry in entries]
                if migrated != entries:
                    folder[key] = migrated
                    changed = True
    for key in ("plugins", "disabledPlugins"):
        entries = config.get(key)
        if not isinstance(entries, list):
            continue
        migrated = [replace_entry(entry) for entry in entries]
        if migrated != entries:
            config[key] = migrated
            changed = True
    return changed


def migrate_menu(path: Path) -> bool:
    if not path.is_file():
        return False
    try:
        raw = read_text(path)
        mode = os.stat(path, follow_symlinks=False).st_mode & 0o7777
    except OSError:
        # A menu file owned by another tool is not worth blocking the migration.
        return False
    migrated = raw
    for old in MENU_OLD_ACTIONS:
        migrated = migrated.replace(old, MENU_NEW_ACTION)
    if migrated == raw:
        return False
    write_text(path, migrated, mode)
    return True


def reload_shell() -> None:
    for command in (["omarchy-shell", "shell", "reloadConfig"],
                    ["omarchy-shell", "shell", "rescanPlugins"]):
        try:
            subprocess.run(command, timeout=30, stdout=subprocess.DEVNULL,
                           stderr=subprocess.DEVNULL, check=False)
        except (OSError, subprocess.SubprocessError):
            pass


def main() -> None:
    home = config_home()
    plugins = home / "omarchy/plugins"
    old_dir = plugins / OLD_ID
    new_dir = plugins / NEW_ID
    shell_config = home / "omarchy/shell.json"
    menu = Path.home() / ".config/omarchy/extensions/omarchy-menu.jsonc"

    if old_dir.is_symlink() or new_dir.is_symlink():
        fail("the plugin folder is a symlink; move or reinstall it manually")
    if old_dir.exists() and new_dir.exists():
        fail("both " + OLD_ID + " and " + NEW_ID + " folders exist; remove the old one first")
    target = new_dir if new_dir.is_dir() else old_dir if old_dir.is_dir() else None
    if target is None:
        fail("Omaplug is not installed under either id")

    try:
        manifest = json.loads(read_text(target / "manifest.json"))
    except (OSError, ValueError) as error:
        fail("cannot read " + str(target / "manifest.json") + ": " + str(error))
    if manifest.get("id") != NEW_ID:
        fail("this copy still has the old id; update Omaplug to 1.7.8 or newer first")

    lock_path = home / "omarchy/.omaplug-migrate.lock"
    lock_path.parent.mkdir(parents=True, exist_ok=True)
    lock = os.open(lock_path, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    try:
        fcntl.flock(lock, fcntl.LOCK_EX)
        config_changed = False
        config = None
        if shell_config.is_file():
            try:
                config = json.loads(read_text(shell_config))
            except (OSError, ValueError) as error:
                fail("cannot read " + str(shell_config) + ": " + str(error))
            config_changed = migrate_config(config)

        moved = False
        if old_dir.is_dir() and not new_dir.exists():
            try:
                old_dir.rename(new_dir)
            except OSError as error:
                fail("cannot rename " + str(old_dir) + ": " + str(error))
            moved = True

        if config_changed:
            text = json.dumps(config, indent=2, ensure_ascii=False) + "\n"
            write_text(shell_config, text,
                       os.stat(shell_config, follow_symlinks=False).st_mode & 0o7777)
        menu_changed = migrate_menu(menu)
    finally:
        os.close(lock)

    reload_shell()
    print("Migrated Omaplug to " + NEW_ID + ".")
    if moved:
        print("  plugin folder: " + str(old_dir) + " -> " + str(new_dir))
    if config_changed:
        print("  shell.json: placement and settings kept")
    if menu_changed:
        print("  Omarchy menu entry: action updated")
    if not (moved or config_changed or menu_changed):
        print("  nothing to change")
    print("If the widget is still missing, run: omarchy-shell shell rescanPlugins")


if __name__ == "__main__":
    main()
