#!/bin/bash

set -euo pipefail

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
PANEL="$ROOT/Panel.qml"
HELPER="$ROOT/marketplace-catalog.sh"
TMP=$(mktemp -d)
trap 'rm -rf -- "$TMP"' EXIT
export XDG_CACHE_HOME="$TMP/cache"

grep -Fq 'Qt.resolvedUrl("marketplace-catalog.sh")' "$PANEL"
grep -Fq 'marketplaceProcess.command = [root.marketplaceHelperPath]' "$PANEL"
grep -Fq 'if (exitCode !== 0)' "$PANEL"
grep -Fq '!Array.isArray(catalog.plugins)' "$PANEL"
grep -Fq -- '--max-filesize 67108864' "$HELPER"
grep -Fq -- '--etag-compare' "$HELPER"
grep -Fq -- '--etag-save' "$HELPER"
grep -Fq -- '--skip-unchanged' "$HELPER"

if grep -Fq 'head -c 4194304' "$PANEL"; then
  printf 'FAIL: marketplace fetch must reject oversized catalogs, not truncate them\n' >&2
  exit 1
fi

FIXTURE="$TMP/catalog.json"
jq -n '{
  ignored: ("x" * 4500000),
  plugins: [
    {
      id: "fixture",
      verificationStatus: "verified",
      verificationCommit: "abc",
      upstreamObservedCommit: "def",
      repositoryRelease: {url: "https://example.invalid/release"},
      extra: ("y" * 10000)
    }
  ]
}' > "$FIXTURE"

test "$(wc -c < "$FIXTURE")" -gt 4194304
SUMMARY=$("$HELPER" "file://$FIXTURE")
jq -e '.plugins | length == 1' <<< "$SUMMARY" >/dev/null
jq -e '.plugins[0] == {
  id: "fixture",
  verificationStatus: "verified",
  verificationCommit: "abc",
  verificationSnapshotStatus: null,
  verificationCoverage: null,
  upstreamObservedCommit: "def",
  repositoryRelease: {url: "https://example.invalid/release"}
}' <<< "$SUMMARY" >/dev/null
test "$(wc -c <<< "$SUMMARY")" -lt 4096

# Long remote fields must be truncated at the producer, not carried into the panel.
HOSTILE="$TMP/hostile.json"
jq -n '{plugins: [{
  id: ("i" * 5000),
  verificationStatus: ("v" * 5000),
  verificationCommit: ("c" * 5000),
  repositoryRelease: {url: ("https://github.com/o/r/" + ("x" * 5000))}
}]}' > "$HOSTILE"
jq -e '.plugins[0]
  | (.id | length) == 128 and (.verificationStatus | length) == 64
  and (.verificationCommit | length) == 64
  and (.repositoryRelease.url | length) == 512' \
  <<< "$("$HELPER" "file://$HOSTILE")" >/dev/null

# curl's cap counts compressed bytes, so the helper also rejects an oversized
# decompressed payload (simulated here with a lowered cap).
LOWCAP="$TMP/lowcap.sh"
sed -e 's/--max-filesize 67108864/--max-filesize 1000000000/' \
  -e 's/-le 67108864/-le 1000/' "$HELPER" > "$LOWCAP"
set +e
bash "$LOWCAP" "file://$FIXTURE" >/dev/null 2>&1
rc=$?
set -e
test "$rc" -eq 63

# An unchanged catalog must answer 304 and print the cached copy, not download
# and trim the body again.
STUB_DIR="$TMP/stub"
mkdir -p "$STUB_DIR"
cat > "$STUB_DIR/curl" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >> "$CURL_LOG"
out="" save="" conditional=0
while (( $# > 0 )); do
  case $1 in
    -o) out=$2; shift 2 ;;
    --etag-save) save=$2; shift 2 ;;
    --etag-compare) conditional=1; shift 2 ;;
    --write-out|--max-time|--max-filesize) shift 2 ;;
    *) shift ;;
  esac
done
if (( conditional )); then
  : > "$out"
  printf 304
else
  cp "$CATALOG_BODY" "$out"
  [[ -n $save ]] && printf '"fixture-etag"' > "$save"
  printf 200
fi
STUB
chmod +x "$STUB_DIR/curl"

export CATALOG_BODY="$FIXTURE" CURL_LOG="$TMP/curl.log"
CACHE2="$TMP/cache2"
first=$(XDG_CACHE_HOME="$CACHE2" PATH="$STUB_DIR:$PATH" bash "$HELPER" https://example.invalid/catalog.json)
second=$(XDG_CACHE_HOME="$CACHE2" PATH="$STUB_DIR:$PATH" bash "$HELPER" https://example.invalid/catalog.json)
test "$first" = "$second"
jq -e '.plugins | length == 1' <<< "$second" >/dev/null
jq -e '.plugins | length == 1' "$CACHE2/omaplug/catalog.v1.json" >/dev/null
test "$(wc -l < "$CURL_LOG")" -eq 2
test "$(grep -Fc -- '--etag-compare' "$CURL_LOG")" -eq 1

# The panel's unchanged fast path: a 304 with a cached copy prints nothing and
# succeeds, so the already-loaded catalog map can be kept without re-parsing.
unchanged=$(XDG_CACHE_HOME="$CACHE2" PATH="$STUB_DIR:$PATH" bash "$HELPER" \
  https://example.invalid/catalog.json --skip-unchanged)
test -z "$unchanged"
test "$(wc -l < "$CURL_LOG")" -eq 3

# A 304 without a cache to serve must fail instead of printing nothing.
rm -f "$CACHE2/omaplug/catalog.v1.json"
set +e
XDG_CACHE_HOME="$CACHE2" PATH="$STUB_DIR:$PATH" bash "$HELPER" https://example.invalid/catalog.json >/dev/null 2>&1
rc=$?
set -e
test "$rc" -ne 0

printf 'catalog-fetch-test: ok\n'
