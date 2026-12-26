#!/usr/bin/env python3
"""Move an in-place plugin install to the folder name of its manifest id.

Omarchy registers a plugin by its manifest id, so after an in-place update that
changes the id the old folder and `shell.json` entry no longer match and the
widget stops loading. Omaplug runs this automatically when it notices a
mismatch; it can also be run by hand while the old folder is still present:

    python3 ~/.config/omarchy/plugins/omaplug/migrate-relist.py
    python3 .../migrate-relist.py --from <old-folder-id> --to <manifest-id>

It renames the plugin folder, rewrites the matching ids in shell.json (keeping
placement and widget settings), fixes the optional Omarchy menu action, and asks
the shell to reload. Reinstalling with `omarchy plugin remove <old-id>`
followed by `omarchy plugin add ... --enable` is the alternative.
"""
import fcntl
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

OLD_ID = "omaplug"
NEW_ID = "io.github.fross100.omaplug"
ID_PATTERN = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]{0,127}")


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


def replace_entry(entry, old_id: str, new_id: str):
    """Replace the plugin id in a layout entry, string id, or drawer child."""
    if isinstance(entry, str):
        return new_id if entry == old_id else entry
    if isinstance(entry, dict):
        # Copy instead of mutating: callers compare the migrated list to the
        # original to decide whether shell.json needs writing.
        result = dict(entry)
        if result.get("id") == old_id:
            result["id"] = new_id
        for key in ("widgets", "items"):
            children = result.get(key)
            if isinstance(children, list):
                result[key] = [replace_entry(child, old_id, new_id) for child in children]
        return result
    return entry


def migrate_config(config: dict, old_id: str = OLD_ID, new_id: str = NEW_ID) -> bool:
    changed = False
    bar = config.get("bar")
    if isinstance(bar, dict):
        if bar.get("id") == old_id:
            bar["id"] = new_id
            changed = True
        layout = bar.get("layout")
        if isinstance(layout, dict):
            for section, entries in list(layout.items()):
                if not isinstance(entries, list):
                    continue
                migrated = [replace_entry(entry, old_id, new_id) for entry in entries]
                if migrated != entries:
                    layout[section] = migrated
                    changed = True
        folder = bar.get("pluginFolder")
        if isinstance(folder, dict):
            for key in ("widgets", "items"):
                entries = folder.get(key)
                if not isinstance(entries, list):
                    continue
                migrated = [replace_entry(entry, old_id, new_id) for entry in entries]
                if migrated != entries:
                    folder[key] = migrated
                    changed = True
    for key in ("plugins", "disabledPlugins"):
        entries = config.get(key)
        if not isinstance(entries, list):
            continue
        migrated = [replace_entry(entry, old_id, new_id) for entry in entries]
        if migrated != entries:
            config[key] = migrated
            changed = True
    return changed


def migrate_menu(path: Path, old_id: str = OLD_ID, new_id: str = NEW_ID) -> bool:
    if not path.is_file():
        return False
    try:
        raw = read_text(path)
        mode = os.stat(path, follow_symlinks=False).st_mode & 0o7777
    except OSError:
        # A menu file owned by another tool is not worth blocking the migration.
        return False
    old_actions = (
        "omarchy-shell shell toggle " + old_id,
        "omarchy-shell " + old_id + " open",
    )
    new_action = "omarchy-shell shell toggle " + new_id
    migrated = raw
    for old in old_actions:
        migrated = migrated.replace(old, new_action)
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
    args = sys.argv[1:]
    if not args:
        old_id, new_id = OLD_ID, NEW_ID
    elif len(args) == 4 and args[0] == "--from" and args[2] == "--to":
        old_id, new_id = args[1], args[3]
    else:
        fail("usage: migrate-relist.py [--from <old-id> --to <new-id>]")
    for value in (old_id, new_id):
        if not ID_PATTERN.fullmatch(value) or ".." in value:
            fail("invalid plugin id: " + value)
    if old_id.startswith("omarchy.") or new_id.startswith("omarchy."):
        fail("omarchy.* plugin ids are reserved for first-party plugins")
    if old_id == new_id:
        fail("source and target plugin ids are the same")

    home = config_home()
    plugins = home / "omarchy/plugins"
    old_dir = plugins / old_id
    new_dir = plugins / new_id
    shell_config = home / "omarchy/shell.json"
    menu = Path.home() / ".config/omarchy/extensions/omarchy-menu.jsonc"

    if old_dir.is_symlink() or new_dir.is_symlink():
        fail("the plugin folder is a symlink; move or reinstall it manually")
    if old_dir.exists() and new_dir.exists():
        fail("both " + old_id + " and " + new_id + " folders exist; remove the old one first")
    target = new_dir if new_dir.is_dir() else old_dir if old_dir.is_dir() else None
    if target is None:
        fail("plugin is not installed under either folder name")

    try:
        manifest = json.loads(read_text(target / "manifest.json"))
    except (OSError, ValueError) as error:
        fail("cannot read " + str(target / "manifest.json") + ": " + str(error))
    if manifest.get("id") != new_id:
        fail("manifest id is not " + new_id + "; update the plugin first")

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
            config_changed = migrate_config(config, old_id, new_id)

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
        menu_changed = migrate_menu(menu, old_id, new_id)
    finally:
        os.close(lock)

    reload_shell()
    print("Migrated plugin " + old_id + " to " + new_id + ".")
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
