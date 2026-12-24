#!/bin/bash

set -euo pipefail

CATALOG_URL=""
SKIP_UNCHANGED=0
for arg in "$@"; do
  case $arg in
    --skip-unchanged) SKIP_UNCHANGED=1 ;;
    *)
      if [[ -z $CATALOG_URL ]]; then CATALOG_URL=$arg; fi
      ;;
  esac
done
CATALOG_URL=${CATALOG_URL:-https://plugins.omarchy.org/catalog.json}

# The catalog is served gzipped (18 MB -> 2.4 MB), but curl's --max-filesize
# counts compressed bytes, so the decompressed payload is capped here too.
# The trimmed result is cached with its ETag: an unchanged catalog answers 304
# and the cached copy is printed instead of downloaded and trimmed again.
# Bump the v1 filename when the trimmed shape changes.
CACHE_DIR=${XDG_CACHE_HOME:-$HOME/.cache}/omaplug
CACHE_FILE=$CACHE_DIR/catalog.v1.json
ETAG_FILE=$CACHE_DIR/catalog.v1.etag
mkdir -p -- "$CACHE_DIR"

CATALOG_FILE=$(mktemp)
ETAG_NEW=$(mktemp -- "$CACHE_DIR/.etag.XXXXXX")
TRIM_FILE=$(mktemp -- "$CACHE_DIR/.catalog.XXXXXX")
trap 'rm -f -- "$CATALOG_FILE" "$ETAG_NEW" "$TRIM_FILE"' EXIT

CURL_ARGS=(-fsSL --compressed --max-time 60 --max-filesize 67108864
  --etag-save "$ETAG_NEW" --write-out '%{http_code}' -o "$CATALOG_FILE")
if [[ -s $ETAG_FILE ]]; then
  etag=$(head -c 512 "$ETAG_FILE" | tr -d '\r\n')
  # Never hand curl a saved ETag that could inject a header.
  if [[ $etag =~ ^[[:graph:]]+$ ]]; then
    CURL_ARGS+=(--etag-compare "$ETAG_FILE")
  fi
fi
status=$(curl "${CURL_ARGS[@]}" "$CATALOG_URL")

if [[ $status == 304 ]]; then
  [[ -s $CACHE_FILE ]] ||
    { printf 'catalog cache is missing for a 304\n' >&2; exit 1; }
  (( SKIP_UNCHANGED )) && exit 0
  cat -- "$CACHE_FILE"
  exit 0
fi
# file:// responses report no HTTP status but still carry a body for the tests.
[[ $status == 200 || $status == 000 ]] ||
  { printf 'unexpected catalog response: %s\n' "$status" >&2; exit 1; }
test "$(wc -c < "$CATALOG_FILE")" -le 67108864 ||
  { printf 'catalog exceeded the 67108864 byte cap\n' >&2; exit 63; }

jq -ce '
    def s($n): if type == "string" then .[0:$n] else . end;
    if (.plugins | type) != "array" then
      error("catalog.plugins is not an array")
    else
      {
        plugins: [
          .plugins[]
          | select((.id | type) == "string" and (.id | length) > 0)
          | ({
              id: (.id | s(128)),
              verificationStatus: (.verificationStatus | s(64)),
              verificationCommit: (.verificationCommit | s(64)),
              verificationSnapshotStatus: (.verificationSnapshotStatus | s(64)),
              verificationCoverage: (.verificationCoverage | s(64)),
              upstreamObservedCommit: (.upstreamObservedCommit | s(64)),
              repositoryRelease: (
                if (.repositoryRelease | type) == "object" then
                  {url: (.repositoryRelease.url | s(512))}
                else
                  null
                end
              )
            }
            + (if (.name | type) == "string" then {name: .name[0:128]} else {} end)
            + (if (.version | type) == "string" then {version: .version[0:64]} else {} end)
            + (if (.author | type) == "string" then {author: .author[0:128]} else {} end)
            + (if (.description | type) == "string" then {description: .description[0:2048]} else {} end)
            + (if (.icon | type) == "string" then {icon: .icon[0:64]} else {} end)
            + (if (.repositoryUrl | type) == "string" then {repositoryUrl: .repositoryUrl[0:512]} else {} end)
            + (if (.sourceUrl | type) == "string" then {sourceUrl: .sourceUrl[0:512]} else {} end)
            + (if (.source | type) == "string" then {source: .source[0:512]} else {} end)
            + (if (.installCommand | type) == "string" then {installCommand: .installCommand[0:512]} else {} end)
            + (if (.repository | type) == "string" then {repositoryUrl: .repository[0:512]} else {} end)
            + (if (.repository | type) == "object" and (.repository.url | type) == "string" then {repositoryUrl: .repository.url[0:512]} else {} end)
          )
        ]
      }
    end
  ' "$CATALOG_FILE" > "$TRIM_FILE"
mv -- "$TRIM_FILE" "$CACHE_FILE"

if [[ -s $ETAG_NEW ]]; then
  etag=$(head -c 512 "$ETAG_NEW" | tr -d '\r\n')
  if [[ $etag =~ ^[[:graph:]]+$ ]]; then
    printf '%s' "$etag" > "$ETAG_FILE"
  fi
fi

cat -- "$CACHE_FILE"
