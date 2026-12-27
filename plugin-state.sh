#!/bin/bash
# Classify every installed third-party plugin for the update UI.
#
# Output is tab-separated and streamed one record at a time:
#   CHECK          <id>
#   <state>        <id>    <origin-url>    <detail>
#
# Stable states are CURRENT, UPDATE, LOCAL_CHANGES, LOCAL, and ERROR.

set -uo pipefail

export GIT_TERMINAL_PROMPT=0
export GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-ssh -oBatchMode=yes}"

# Never let a plugin checkout's local Git config run commands (fsmonitor,
# hooks, external transports) while checking or updating it.
GIT_SAFE=(-c core.fsmonitor=false -c core.hooksPath=/dev/null
          -c protocol.ext.allow=never -c core.sshCommand=false
          -c credential.helper=)

PLUGINS_DIR="${1:-$HOME/.config/omarchy/plugins}"

emit_state() {
  local state="$1"
  local id="$2"
  local url="${3:-}"
  local detail="${4:-}"
  # Directory names are filesystem input: never let a tab/newline forge columns.
  id=${id//$'\t'/ }
  id=${id//$'\r'/ }
  id=${id//$'\n'/ }
  # 5: incoming remote commit (UPDATE/CURRENT), 6: the local HEAD inspected
  # in this same pass so the panel never pairs it with stale metadata.
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$state" "$id" "$url" "$detail" "${5:-}" "${6:-}"
}

origin_url() {
  local dir="$1"
  local url
  url=$(git "${GIT_SAFE[@]}" -C "$dir" remote get-url origin 2>/dev/null) || return 1
  url=${url//$'\t'/ }
  url=${url//$'\r'/ }
  url=${url//$'\n'/ }
  printf '%s' "$url"
}

[[ -d $PLUGINS_DIR ]] || exit 0

for dir in "$PLUGINS_DIR"/*; do
  [[ -d $dir && -f $dir/manifest.json ]] || continue

  id="${dir##*/}"
  clean_id=${id//$'\t'/ }
  clean_id=${clean_id//$'\r'/ }
  clean_id=${clean_id//$'\n'/ }
  printf 'CHECK\t%s\n' "$clean_id"

  # Omarchy uses symlinks for development plugins. Even when the target is a
  # Git repository, updating it here would mutate its source workspace.
  if [[ -L $dir ]]; then
    url=""
    resolved=$(realpath -e -- "$dir" 2>/dev/null || true)
    top=$(git "${GIT_SAFE[@]}" -C "$dir" rev-parse --show-toplevel 2>/dev/null || true)
    if [[ -n $resolved && $resolved == "$top" ]]; then
      url=$(origin_url "$dir")
    fi
    emit_state LOCAL "$id" "$url" symlink
    continue
  fi

  # Match the public Omarchy updater: only a checkout with its own .git
  # directory is managed. Plain folders and linked worktrees stay local.
  if [[ ! -d $dir/.git ]]; then
    emit_state LOCAL "$id" "" not-git-managed
    continue
  fi

  url=$(origin_url "$dir")
  if [[ -z $url ]]; then
    emit_state LOCAL "$id" "" no-origin
    continue
  fi

  if ! head=$(git "${GIT_SAFE[@]}" -C "$dir" rev-parse --verify HEAD 2>/dev/null); then
    emit_state LOCAL "$id" "$url" no-commits
    continue
  fi

  if ! git "${GIT_SAFE[@]}" -C "$dir" symbolic-ref --quiet HEAD >/dev/null 2>&1; then
    emit_state LOCAL_CHANGES "$id" "$url" detached "" "$head"
    continue
  fi

  if ! changes=$(git "${GIT_SAFE[@]}" -C "$dir" status --porcelain --untracked-files=normal 2>/dev/null); then
    emit_state ERROR "$id" "$url" inspect-failed "" "$head"
    continue
  elif [[ -n $changes ]]; then
    emit_state LOCAL_CHANGES "$id" "$url" modified "" "$head"
    continue
  fi

  if ! timeout 15 git "${GIT_SAFE[@]}" -C "$dir" fetch --quiet origin HEAD 2>/dev/null; then
    emit_state ERROR "$id" "$url" fetch-failed "" "$head"
    continue
  fi

  remote=$(git "${GIT_SAFE[@]}" -C "$dir" rev-parse --verify FETCH_HEAD 2>/dev/null || true)
  if [[ -z $remote ]]; then
    emit_state ERROR "$id" "$url" invalid-fetch-head "" "$head"
  elif [[ $head == "$remote" ]]; then
    emit_state CURRENT "$id" "$url" equal "$remote" "$head"
  elif git "${GIT_SAFE[@]}" -C "$dir" merge-base --is-ancestor "$head" "$remote" 2>/dev/null; then
    emit_state UPDATE "$id" "$url" behind "$remote" "$head"
  elif git "${GIT_SAFE[@]}" -C "$dir" merge-base --is-ancestor "$remote" "$head" 2>/dev/null; then
    emit_state LOCAL_CHANGES "$id" "$url" ahead "" "$head"
  else
    emit_state LOCAL_CHANGES "$id" "$url" diverged "" "$head"
  fi
done
