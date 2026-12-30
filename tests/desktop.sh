#!/usr/bin/env bash
# shellcheck disable=SC1091
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

export HOME="$TMP/home"
export XDG_DATA_HOME="$TMP/data"
export XDG_CACHE_HOME="$TMP/cache"
export XDG_STATE_HOME="$TMP/state"
export APP_HOME="$XDG_DATA_HOME/line-linux-helper"
export CACHE_HOME="$XDG_CACHE_HOME/line-linux-helper"
export STATE_HOME="$XDG_STATE_HOME/line-linux-helper"
export PREFIX="$APP_HOME/prefix"
export DESKTOP_HOME="$XDG_DATA_HOME/applications"
export ICON_HOME="$XDG_DATA_HOME/icons"
export BIN_HOME="$HOME/.local/bin"
export RUNNERS_HOME="$APP_HOME/runners"
export TOOLS_HOME="$APP_HOME/tools"
export SIGNING_HOME="$APP_HOME/signing"
mkdir -p "$PREFIX/drive_c/users/test/AppData/Local/LINE/bin/current/assets" \
  "$DESKTOP_HOME/wine/Programs/LINE" "$DESKTOP_HOME/wine/Programs/Other"

# shellcheck source=../config/manifest.sh
source "$ROOT/config/manifest.sh"
# shellcheck source=../lib/common.sh
source "$ROOT/lib/common.sh"
# shellcheck source=../lib/desktop.sh
source "$ROOT/lib/desktop.sh"
# shellcheck source=../lib/runner.sh
source "$ROOT/lib/runner.sh"
touch "$PREFIX/system.reg"

cat > "$DESKTOP_HOME/wine/LINE.desktop" <<EOF
[Desktop Entry]
Name=LINE
Exec=env "WINEPREFIX=$PREFIX" wine "C:\\users\\test\\AppData\\Roaming\\Microsoft\\Windows\\Start Menu\\LINE.lnk"
EOF
cat > "$DESKTOP_HOME/wine/Programs/LINE/LINE.desktop" <<EOF
[Desktop Entry]
Name=LINE
Exec=env "WINEPREFIX=$PREFIX" wine "C:\\users\\test\\AppData\\Roaming\\Microsoft\\Windows\\Start Menu\\Programs\\LINE\\LINE.lnk"
EOF
cat > "$DESKTOP_HOME/wine/Programs/LINE/LINE Uninstall.desktop" <<EOF
[Desktop Entry]
Name=LINE Uninstall
Exec=env "WINEPREFIX=$PREFIX" wine "C:\\users\\test\\AppData\\Roaming\\Microsoft\\Windows\\Start Menu\\Programs\\LINE\\LINE Uninstall.lnk"
EOF
cat > "$DESKTOP_HOME/wine/Programs/LINE/OtherPrefix.desktop" <<EOF
[Desktop Entry]
Name=LINE from another prefix
Exec=env "WINEPREFIX=$TMP/other-prefix" wine "C:\\LINE.lnk"
EOF
cat > "$DESKTOP_HOME/wine/Programs/Other/Other.desktop" <<EOF
[Desktop Entry]
Name=Other Wine app
Exec=env "WINEPREFIX=$PREFIX" wine "C:\\Other.lnk"
EOF
cat > "$DESKTOP_HOME/line-desktop.desktop" <<'EOF'
[Desktop Entry]
Name=LINE Desktop Messaging
Exec=line-desktop
EOF

cleanup_legacy_wine_desktop_entries
[[ $LEGACY_WINE_ENTRIES_REMOVED == 3 ]]
[[ ! -e "$DESKTOP_HOME/wine/LINE.desktop" ]]
[[ ! -e "$DESKTOP_HOME/wine/Programs/LINE/LINE.desktop" ]]
[[ ! -e "$DESKTOP_HOME/wine/Programs/LINE/LINE Uninstall.desktop" ]]
[[ -e "$DESKTOP_HOME/wine/Programs/LINE/OtherPrefix.desktop" ]]
[[ -e "$DESKTOP_HOME/wine/Programs/Other/Other.desktop" ]]
[[ -e "$DESKTOP_HOME/line-desktop.desktop" ]]

# The helper installs exactly one identifiable, canonical entry.
install_desktop_entry
[[ -f "$DESKTOP_HOME/line-linux-helper.desktop" ]]
grep -Fq 'X-LineLinuxHelper-Managed=true' "$DESKTOP_HOME/line-linux-helper.desktop"
grep -Fq 'Exec=' "$DESKTOP_HOME/line-linux-helper.desktop"
[[ $(grep -lF 'X-LineLinuxHelper-Managed=true' "$DESKTOP_HOME"/*.desktop | wc -l) == 1 ]]

# Dry-run must report cleanup without deleting matching shortcuts.
cat > "$DESKTOP_HOME/wine/LINE.desktop" <<EOF
[Desktop Entry]
Name=LINE
Exec=env "WINEPREFIX=$PREFIX" wine "C:\\LINE.lnk"
EOF
DRY_RUN=1 cleanup_legacy_wine_desktop_entries
[[ -f "$DESKTOP_HOME/wine/LINE.desktop" ]]

# The public command must preview without deleting, then apply the same cleanup.
"$ROOT/bin/line-linux" desktop-cleanup --dry-run --prefix "$PREFIX"
[[ -f "$DESKTOP_HOME/wine/LINE.desktop" ]]
"$ROOT/bin/line-linux" desktop-cleanup --prefix "$PREFIX"
[[ ! -e "$DESKTOP_HOME/wine/LINE.desktop" ]]
[[ -f "$DESKTOP_HOME/line-linux-helper.desktop" ]]

# Keep unrelated Wine overrides while forcing winemenubuilder off.
WINEDLLOVERRIDES='dinput8=n,b;winemenubuilder.exe=n;foo=b'
disable_wine_menu_builder
[[ $WINEDLLOVERRIDES == 'winemenubuilder.exe=d;dinput8=n,b;foo=b' ]]

# Persist the policy with the Wine registry using an isolated fake runner.
MOCK_WINE_LOG="$TMP/wine.log"
export MOCK_WINE_LOG
mkdir -p "$RUNNERS_HOME/mock/bin"
cat > "$RUNNERS_HOME/mock/bin/wine" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$MOCK_WINE_LOG"
MOCK
chmod +x "$RUNNERS_HOME/mock/bin/wine"
export RUNNER_BIN="$RUNNERS_HOME/mock/bin"
# Existing persisted settings must skip Wine invocation (important when the
# prefix is currently owned by a different Wine build/server).
printf '[Software\\Wine\\DllOverrides]\n"winemenubuilder.exe"=""\n' > "$PREFIX/user.reg"
ensure_wine_menu_builder_registry
[[ ! -s $MOCK_WINE_LOG ]]

# A fresh prefix still gets the override through its selected Wine runner.
rm -f "$PREFIX/user.reg"
ensure_wine_menu_builder_registry
grep -Fq 'winemenubuilder.exe' "$MOCK_WINE_LOG"
grep -Fq 'DllOverrides' "$MOCK_WINE_LOG"
grep -Fq 'REG_SZ' "$MOCK_WINE_LOG"

echo 'Desktop launcher cleanup tests passed.'
