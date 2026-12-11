#!/usr/bin/env bash
# shellcheck disable=SC1091,SC2034
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export APP_HOME="$TMP/app" CACHE_HOME="$TMP/cache" STATE_HOME="$TMP/state" PREFIX="$TMP/prefix"
mkdir -p "$APP_HOME" "$CACHE_HOME" "$PREFIX"
# shellcheck source=../config/manifest.sh
source "$ROOT/config/manifest.sh"
# shellcheck source=../lib/common.sh
source "$ROOT/lib/common.sh"
# shellcheck source=../lib/graphics.sh
source "$ROOT/lib/graphics.sh"
DRY_RUN=0

# Stale lock should recover and be released.
mkdir -p "$APP_HOME/.operation.lock"
printf '999999\n' > "$APP_HOME/.operation.lock/pid"
acquire_operation_lock
[[ -d "$APP_HOME/.operation.lock" ]]
release_operation_lock
[[ ! -e "$APP_HOME/.operation.lock" ]]

grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' <<<"$HELPER_VERSION"
[[ "$RUNNER_SHA256" =~ ^[0-9a-f]{64}$ ]]
[[ "$RUNTIME_FAMILY" == "wine-staging" ]]
[[ "$RUNNER_NAME" == *"staging-amd64-wow64" ]]
[[ "$RUNNER_VERSION" == "11.23" ]]
[[ "$DISPLAY_BACKEND_DEFAULT" == "xwayland" ]]
[[ "$GRAPHICS_BACKEND_DEFAULT" == "wined3d" ]]
[[ "$WINED3D_RENDERER_DEFAULT" == "gl" ]]
validate_runtime_config
[[ "$LINE_INSTALLER_URL" == https://desktop.line-scdn.net/* ]]

fail() { echo "$*" >&2; exit 1; }

# A stub Wine logs each command line and the fontconfig file it ran with, and
# keeps a UTF-8 copy of the last file given to reg import.
RUNNERS_HOME="$TMP/runners"
RUNNER_BIN="$RUNNERS_HOME/$RUNNER_NAME/bin"
mkdir -p "$RUNNER_BIN" "$PREFIX/drive_c/windows/temp" "$PREFIX/drive_c/windows/Fonts"
export WINE_LOG="$TMP/wine.log" WINE_FONTCONFIG_LOG="$TMP/wine-fontconfig.log" WINE_IMPORT="$TMP/import.reg"
cat > "$RUNNER_BIN/wine" <<'STUB'
#!/usr/bin/env bash
printf '%s|' "$@" >> "$WINE_LOG"
printf '\n' >> "$WINE_LOG"
printf '%s\n' "${FONTCONFIG_FILE:-}" >> "$WINE_FONTCONFIG_LOG"
if [[ $1 == reg && $2 == import ]]; then
  iconv -f UTF-16 -t UTF-8 "$PREFIX/drive_c/windows/temp/${3##*\\}" > "$WINE_IMPORT"
fi
STUB
chmod +x "$RUNNER_BIN/wine"

# The viewer prefers its bundled C++ runtime, and the viewer and call pop-up run without dcomp.
apply_line_app_overrides
grep -Fxq 'reg|add|HKCU\Software\Wine\AppDefaults\LineMediaPlayer.exe\DllOverrides|/v|msvcp140_2|/t|REG_SZ|/d|native,builtin|/f|' "$WINE_LOG"
grep -Fxq 'reg|add|HKCU\Software\Wine\AppDefaults\LineMediaPlayer.exe\DllOverrides|/v|dcomp|/t|REG_SZ|/d||/f|' "$WINE_LOG"
grep -Fxq 'reg|add|HKCU\Software\Wine\AppDefaults\LineCall.exe\DllOverrides|/v|dcomp|/t|REG_SZ|/d||/f|' "$WINE_LOG"

echo 'Logic tests passed.'
