#!/bin/bash
# Detached update runner for omaplug.
#
# The Omarchy shell hot-reloads plugins whenever a checkout changes. Running
# updates from a tracked QML Process therefore destroys the process owner after
# the first merge. Quickshell launches this helper detached, and it records
# progress outside the watched plugin directory so a reloaded panel can
# reconnect.
#
# Usage: update-helper.sh <status-file> <job-id> <plugin-id[@commit]> [...]
#
# A plugin-id@commit pins the update to the commit the panel checked. The
# helper installs exactly that commit rather than a re-fetched upstream HEAD,
# and fails closed if it cannot be fetched or is not a fast-forward.

set -uo pipefail
umask 077

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
if [[ ${1:-} != --run ]]; then
  exec python3 "$SCRIPT_DIR/runtime-state.py" update "$@"
fi
shift
JOB_ID="${1:-}"
[[ $JOB_ID =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || exit 2
shift
(( $# > 0 )) || exit 2

PLUGINS_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/omarchy/plugins"

# Never let a plugin checkout's local Git config run commands (fsmonitor,
# hooks, external transports) while checking or updating it.
GIT_SAFE=(-c core.fsmonitor=false -c core.hooksPath=/dev/null
          -c protocol.ext.allow=never -c core.sshCommand=false
          -c credential.helper=)

write_status() {
  printf '%s\n' "$1"
}

one_line() {
  local text="$1"
  local last
  last=$(printf '%s\n' "$text" | awk 'NF { line=$0 } END { print line }')
  last=${last//$'\t'/ }
  last=${last//$'\r'/ }
  printf '%.300s' "$last"
}

valid_plugin_id() {
  [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$ && $1 != *..* ]]
}

preflight_error() {
  local id="$1"
  local dir="$PLUGINS_DIR/$id"
  local changes

  if [[ -L $dir ]]; then
    printf 'plugin became a symlink after the update check'
  elif [[ ! -d $dir/.git ]]; then
    printf 'plugin is no longer a direct git checkout'
  elif ! git "${GIT_SAFE[@]}" -C "$dir" rev-parse --verify HEAD >/dev/null 2>&1; then
    printf 'plugin has no commit to update'
  elif ! git "${GIT_SAFE[@]}" -C "$dir" symbolic-ref --quiet HEAD >/dev/null 2>&1; then
    printf 'plugin is on a detached HEAD'
  elif ! changes=$(git "${GIT_SAFE[@]}" -C "$dir" status --porcelain --untracked-files=normal 2>/dev/null); then
    printf 'could not inspect plugin changes'
  elif [[ -n $changes ]]; then
    printf 'plugin gained local changes after the update check'
  else
    return 1
  fi
}

write_status $'version\t1'
write_status $'job\t'"$JOB_ID"
write_status $'pid\t'"$$"
write_status $'started\t'"$(date +%s)"
write_status $'total\t'"$#"

updated=0
failed=0
pinned_updated=0

for spec in "$@"; do
  id="${spec%%@*}"
  expected=""
  [[ $spec == *@* ]] && expected="${spec#*@}"
  if ! valid_plugin_id "$id" \
        || { [[ -n $expected ]] && ! [[ $expected =~ ^[0-9a-f]{40}$ ]]; }; then
    write_status $'failed\t'"$(one_line "$id")"$'\tinvalid plugin id'
    failed=$((failed + 1))
    continue
  fi

  if safety_error=$(preflight_error "$id"); then
    write_status $'failed\t'"$id"$'\t'"$safety_error"
    failed=$((failed + 1))
    continue
  fi

  write_status $'start\t'"$id"
  dir="$PLUGINS_DIR/$id"

  if [[ -n $expected ]]; then
    # Never let the native updater re-fetch origin HEAD: fetch and fast-forward
    # to the exact checked commit, so an upstream change in the check/apply
    # window can never be checked out. Fail closed if it is unavailable.
    if ! timeout -k 2 60 git "${GIT_SAFE[@]}" -C "$dir" fetch --quiet --no-tags origin "$expected"; then
      write_status $'failed\t'"$id"$'\tcould not fetch the checked commit'
      failed=$((failed + 1))
      continue
    fi
    if ! git "${GIT_SAFE[@]}" -C "$dir" merge-base --is-ancestor HEAD "$expected"; then
      write_status $'failed\t'"$id"$'\tchecked commit is not a fast-forward'
      failed=$((failed + 1))
      continue
    fi
    # Validate a complete checkout of the checked commit before the live
    # checkout changes, so the shell cannot load a candidate that then fails
    # validation. A worktree has the same files a merge would produce.
    candidate=$(mktemp -d) || {
      write_status $'failed\t'"$id"$'\tcannot create a validation directory'
      failed=$((failed + 1))
      continue
    }
    rmdir -- "$candidate" || {
      write_status $'failed\t'"$id"$'\tcannot prepare a validation directory'
      failed=$((failed + 1))
      continue
    }
    if ! git "${GIT_SAFE[@]}" -C "$dir" worktree add --quiet --detach "$candidate" "$expected" >/dev/null 2>&1; then
      rm -rf -- "$candidate"
      write_status $'failed\t'"$id"$'\tcannot stage the checked commit'
      failed=$((failed + 1))
      continue
    fi
    if ! out=$(timeout -k 2 60 omarchy plugin validate "$candidate" 2>&1 | { head -c 8000; cat >/dev/null; }; exit "${PIPESTATUS[0]}"); then
      detail=$(one_line "$out")
      git "${GIT_SAFE[@]}" -C "$dir" worktree remove --force "$candidate" >/dev/null 2>&1 || {
        rm -rf -- "$candidate"
        git "${GIT_SAFE[@]}" -C "$dir" worktree prune >/dev/null 2>&1 || true
      }
      write_status $'failed\t'"$id"$'\tchecked commit failed validation before install: '"$detail"
      failed=$((failed + 1))
      continue
    fi
    git "${GIT_SAFE[@]}" -C "$dir" worktree remove --force "$candidate" >/dev/null 2>&1 || {
      rm -rf -- "$candidate"
      git "${GIT_SAFE[@]}" -C "$dir" worktree prune >/dev/null 2>&1 || true
    }
    if ! git "${GIT_SAFE[@]}" -C "$dir" merge --ff-only "$expected" >/dev/null 2>&1; then
      write_status $'failed\t'"$id"$'\tcannot fast-forward to the checked commit'
      failed=$((failed + 1))
      continue
    fi
    write_status $'ok\t'"$id"$'\tUpdated '"$id"
    updated=$((updated + 1))
    pinned_updated=1
    continue
  fi

  out=$(timeout -k 2 120 omarchy plugin update "$id" --yes 2>&1 | { head -c 8000; cat >/dev/null; }; exit "${PIPESTATUS[0]}")
  rc=$?
  detail=$(one_line "$out")

  if (( rc == 0 )); then
    write_status $'ok\t'"$id"$'\t'"$detail"
    updated=$((updated + 1))
  else
    write_status $'failed\t'"$id"$'\t'"$detail"
    failed=$((failed + 1))
  fi
done

# The native updater rescans after updating; pinned updates bypass it, so ask
# the running shell to pick up the new plugin code exactly as it normally does.
if (( pinned_updated )); then
  timeout -k 2 30 omarchy-shell shell rescanPlugins >/dev/null 2>&1 || true
fi

write_status $'finished\t'"$(date +%s)"
write_status $'done\t'"$updated"$'\t'"$failed"
(( failed == 0 ))
