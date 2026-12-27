#!/usr/bin/env python3
"""One JSON line per plugin manifest: metadata, icon path, and git state."""
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import stat
import subprocess
import sys

MAX_ICON_BYTES = 262144
MAX_MANIFEST_BYTES = 1048576
MAX_DEPTH = 4
ICON_NAMES = ("icon.svg", "icon.png", "assets/icon.svg", "assets/icon.png")


def icon_file(manifest, declared):
    directory = manifest.parent
    try:
        root = Path(os.path.realpath(directory, strict=True))
    except OSError:
        return ""
    if declared:
        candidates = (declared,)
    elif manifest.name == "manifest.json":
        # Only a folder of its own: first-party *.manifest.json files share one.
        candidates = ICON_NAMES
    else:
        candidates = ()

    for candidate in candidates:
        if not isinstance(candidate, str) or not candidate:
            continue
        if (candidate.startswith("/") or ".." in candidate
                or any(ch in candidate for ch in "\n\r\t")):
            continue
        if Path(candidate).suffix.lower() not in (".svg", ".png"):
            continue
        try:
            path = Path(os.path.realpath(directory / candidate, strict=True))
            path.relative_to(root)
            info = path.stat()
        except (OSError, ValueError):
            continue
        if path == root or not stat.S_ISREG(info.st_mode):
            continue
        if not 0 < info.st_size <= MAX_ICON_BYTES:
            continue
        return str(path)
    return ""


def text(value, limit):
    return value[:limit] if isinstance(value, str) else None


GIT_SAFE = (
    "-c", "core.fsmonitor=false",
    "-c", "core.hooksPath=/dev/null",
    "-c", "protocol.ext.allow=never",
    "-c", "core.sshCommand=false",
    "-c", "credential.helper=",
)


def git(directory, *args):
    env = dict(os.environ)
    env.update({
        "GIT_CONFIG_NOSYSTEM": "1",
        "GIT_CONFIG_GLOBAL": os.devnull,
        "GIT_TERMINAL_PROMPT": "0",
        "GIT_OPTIONAL_LOCKS": "0",
    })
    try:
        result = subprocess.run(
            ["git", "--no-pager", *GIT_SAFE, "-C", str(directory), *args],
            capture_output=True, text=True, timeout=5, env=env,
        )
    except (OSError, subprocess.SubprocessError):
        return False, ""
    if result.returncode != 0:
        return False, ""
    return True, result.stdout.strip()


def repo_fields(directory, first_party, linked=False):
    if first_party or linked or (directory / ".git").is_symlink() or not (directory / ".git").is_dir():
        return "", "", False, False
    _, url = git(directory, "remote", "get-url", "origin")
    head_ok, commit = git(directory, "rev-parse", "HEAD")
    if not head_ok:
        commit = ""
    status_ok, changes = git(directory, "status", "--porcelain", "--untracked-files=normal")
    dirty = status_ok and bool(changes)
    return url, commit, dirty, status_ok


def collect(manifest, first_party, linked=False):
    try:
        info = manifest.stat()
        if not stat.S_ISREG(info.st_mode) or info.st_size > MAX_MANIFEST_BYTES:
            return None
        data = json.loads(manifest.read_text(encoding="utf-8"))
    except (OSError, UnicodeError, ValueError, RecursionError):
        return None
    if not isinstance(data, dict):
        return None

    icon = text(data.get("icon"), 4096) or ""
    based = data.get("basedOn")
    if isinstance(based, dict):
        based_on = {"author": text(based.get("author"), 128),
                    "url": text(based.get("url"), 512)}
    else:
        based_on = None
    kinds = data.get("kinds")
    if isinstance(kinds, list):
        kinds_out = [item[:64] for item in kinds if isinstance(item, str)][:16]
    else:
        kinds_out = None

    url, commit, dirty, status_ok = repo_fields(manifest.parent, first_party, linked)
    return {
        "id": text(data.get("id"), 128),
        "name": text(data.get("name"), 128),
        "version": text(data.get("version"), 64),
        "author": text(data.get("author"), 128),
        "description": text(data.get("description"), 2048),
        "kinds": kinds_out,
        "firstParty": first_party,
        "basedOn": based_on,
        "icon": text(data.get("icon"), 512),
        "iconFile": icon_file(manifest, icon),
        "repoKey": manifest.parent.name,
        "repoUrl": url,
        "commit": commit,
        "dirty": dirty,
        "statusOk": status_ok,
    }


def manifest_files(base, depth, ancestors, out, linked=False):
    try:
        entries = list(os.scandir(base))
    except OSError:
        return
    for entry in entries:
        child_depth = depth + 1
        if child_depth > MAX_DEPTH:
            continue
        try:
            if entry.is_dir(follow_symlinks=True):
                if entry.name == ".git" or child_depth >= MAX_DEPTH:
                    continue
                try:
                    resolved = os.path.realpath(entry.path, strict=True)
                    info = os.stat(resolved)
                except OSError:
                    continue
                key = (info.st_dev, info.st_ino)
                if key in ancestors:
                    continue
                manifest_files(entry.path, child_depth, ancestors | {key}, out,
                               linked or entry.is_symlink())
            elif entry.is_file(follow_symlinks=True) and (
                    entry.name == "manifest.json"
                    or entry.name.endswith(".manifest.json")):
                out.append((Path(entry.path), linked or entry.is_symlink()))
        except OSError:
            continue


def main():
    first_base = Path((sys.argv[1] if len(sys.argv) > 1 else "") + "/shell/plugins")
    third_base = Path.home() / ".config/omarchy/plugins"
    jobs = []
    for base, first_party in ((first_base, True), (third_base, False)):
        if not base.is_dir():
            continue
        files = []
        manifest_files(base, 0, frozenset(), files)
        jobs.extend((path, first_party, linked) for path, linked in files)

    with ThreadPoolExecutor(max_workers=4) as pool:
        results = pool.map(lambda job: collect(*job), jobs)
        for item in results:
            if item is not None:
                sys.stdout.write(json.dumps(item, ensure_ascii=False, separators=(",", ":")) + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
