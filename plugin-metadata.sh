#!/bin/bash
# Print one JSON line per plugin manifest, for the installed-plugins list.
#
#   plugin-metadata.sh <OMARCHY_PATH>
#
# First-party manifests are read from $OMARCHY_PATH/shell/plugins and
# third-party ones from ~/.config/omarchy/plugins. Each line carries the
# manifest's own fields (capped like the marketplace catalog), `iconFile` (a
# verified icon path inside the plugin folder), and the plugin's git remote,
# commit and dirty state. The work is done by plugin-metadata.py so scanning
# many plugins does not fork a shell pipeline per file.

set -uo pipefail
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
exec python3 "$SCRIPT_DIR/plugin-metadata.py" "$@"
