#!/bin/bash
# Print one JSON line per plugin manifest, for the installed-plugins list.
#
#   plugin-metadata.sh <OMARCHY_PATH>
#
# First-party manifests are read from $OMARCHY_PATH/shell/plugins and
# third-party ones from ~/.config/omarchy/plugins. Each line carries the
# manifest's own fields plus `iconFile`: the absolute path of the plugin's own
# icon image, or "" when it has none that can be used.
#
# An icon image is the manifest's `icon` when that names an .svg or .png
# inside the plugin folder, or else the first of icon.svg, icon.png,
# assets/icon.svg and assets/icon.png in a folder of its own. It must resolve
# (symlinks included) to a regular file inside that folder and be at most
# MAX_ICON_BYTES, so a manifest cannot point the panel at a file elsewhere or
# make it decode something large. An `icon` that is not a path is left for the
# panel to read as a glyph.

set -uo pipefail

MAX_ICON_BYTES=262144
first_party_base="${1:-}/shell/plugins"

icon_file() {
  local manifest=$1 declared=$2 dir root candidate path size
  local -a candidates=()
  dir=${manifest%/*}
  root=$(realpath -e -- "$dir" 2>/dev/null) || return 0

  if [[ -n $declared ]]; then
    candidates=("$declared")
  elif [[ ${manifest##*/} == manifest.json ]]; then
    # Only a folder of its own: first-party *.manifest.json files share one.
    candidates=(icon.svg icon.png assets/icon.svg assets/icon.png)
  fi

  for candidate in "${candidates[@]}"; do
    case $candidate in
      /* | *..* | *$'\n'* | *$'\r'* | *$'\t'*) continue ;;
    esac
    case ${candidate,,} in
      *.svg | *.png) ;;
      *) continue ;;
    esac
    path=$(realpath -e -- "$dir/$candidate" 2>/dev/null) || continue
    [[ $path == "$root"/* && -f $path ]] || continue
    size=$(stat -c %s -- "$path" 2>/dev/null) || continue
    ((size > 0 && size <= MAX_ICON_BYTES)) || continue
    printf '%s' "$path"
    return 0
  done
}

for base in "$first_party_base" "$HOME/.config/omarchy/plugins"; do
  [[ -d $base ]] || continue
  firstParty=false
  [[ $base == "$first_party_base" ]] && firstParty=true
  find -L "$base" -maxdepth 4 -type f '(' -name manifest.json -o -name '*.manifest.json' ')' -print0 |
    while IFS= read -r -d '' file; do
      declared=$(jq -r 'if (.icon | type) == "string" then .icon else "" end' "$file" 2>/dev/null) || declared=""
      jq -c --argjson firstParty "$firstParty" --arg iconFile "$(icon_file "$file" "$declared")" \
        '{id,name,version,author,description,kinds,firstParty:$firstParty,basedOn:(.basedOn // null),icon:(if (.icon | type) == "string" then .icon else null end),iconFile:$iconFile}' \
        "$file"
    done
done
