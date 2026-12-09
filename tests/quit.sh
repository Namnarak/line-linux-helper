#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home"
export APP_HOME="$TMP/app" CACHE_HOME="$TMP/cache" STATE_HOME="$TMP/state"
export RUNNERS_HOME="$TMP/runners" TOOLS_HOME="$TMP/tools" SIGNING_HOME="$TMP/signing"
export BIN_HOME="$TMP/bin" DESKTOP_HOME="$TMP/desktop" ICON_HOME="$TMP/icons"
export MOCK_LOG="$TMP/mock.log"
mkdir -p "$HOME" "$APP_HOME/prefix" "$RUNNERS_HOME/wine-11.23-staging-amd64-wow64/bin"
touch "$APP_HOME/prefix/system.reg"

runner="$RUNNERS_HOME/wine-11.23-staging-amd64-wow64/bin"
cat > "$runner/wineboot" <<'MOCK'
#!/usr/bin/env bash
printf 'wineboot:%s:%s\n' "$WINEPREFIX" "$*" >> "$MOCK_LOG"
exit "${MOCK_WINEBOOT_EXIT:-0}"
MOCK
cat > "$runner/wineserver" <<'MOCK'
#!/usr/bin/env bash
printf 'wineserver:%s:%s\n' "$WINEPREFIX" "$*" >> "$MOCK_LOG"
if [[ ${1:-} == -w ]]; then exit "${MOCK_WAIT_EXIT:-0}"; fi
exit 0
MOCK
chmod +x "$runner/wineboot" "$runner/wineserver"

"$ROOT/bin/line-linux" quit --prefix "$APP_HOME/prefix"
grep -Fq "wineboot:$APP_HOME/prefix:-e" "$MOCK_LOG"
grep -Fq "wineserver:$APP_HOME/prefix:-w" "$MOCK_LOG"
if grep -Fq "wineserver:$APP_HOME/prefix:-k" "$MOCK_LOG"; then
  echo 'Graceful shutdown unexpectedly used force fallback' >&2
  exit 1
fi

: > "$MOCK_LOG"
export MOCK_WINEBOOT_EXIT=1
"$ROOT/bin/line-linux" quit --prefix "$APP_HOME/prefix"
grep -Fq "wineboot:$APP_HOME/prefix:-e" "$MOCK_LOG"
grep -Fq "wineserver:$APP_HOME/prefix:-k" "$MOCK_LOG"
grep -Fq "wineserver:$APP_HOME/prefix:-w" "$MOCK_LOG"

echo 'Quit command tests passed.'
