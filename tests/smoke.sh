#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$ROOT"

mapfile -t scripts < <(find . -type f -name '*.sh' -not -path './.git/*' | sort)
for script in "${scripts[@]}"; do
  bash -n "$script"
done

tests/no-bundled-binaries.sh
tests/logic.sh
tests/desktop.sh
tests/native-opener.sh
tests/quit.sh
tests/signing.sh

if command -v shellcheck >/dev/null 2>&1; then
  shellcheck -x install.sh uninstall.sh bootstrap.sh bin/line-linux lib/*.sh tests/*.sh
else
  echo 'INFO: shellcheck not installed; syntax/no-binary checks still passed.'
fi

grep -q 'HELPER_VERSION="0.8.1"' config/manifest.sh || { echo "Missing helper version" >&2; exit 1; }
[[ -f src/dwrite-colorfix.c && -f src/image-mapping.c && -f src/zone-identifier.c && -f src/ntdll-hook.c && -f src/twemoji-outline-patch.py ]] || { echo "Missing color emoji sources" >&2; exit 1; }
[[ ! -e assets/fonts ]] || { echo "Font files must not be stored in the repository" >&2; exit 1; }
[[ -f src/line-shadow-fix.c ]] || { echo "Missing shadow-fix source" >&2; exit 1; }
[[ -f src/explorer-xdg.c && -f src/file-dialog.c && -f src/portal-file-dialog.c ]] || { echo "Missing native desktop helper sources" >&2; exit 1; }
[[ -f flake.nix && -f default.nix && -f flake.lock && -f assets/fonts.conf ]] || { echo "Missing Nix flake packaging" >&2; exit 1; }
for patch in patches/wine-11.23-ptmaxposition.patch patches/wine-11.23-window-placement.patch patches/wine-11.23-kwin-drag.patch; do
  [[ -f "$patch" ]] || { echo "Missing Wine KWin patch: $patch" >&2; exit 1; }
  grep -Fq "./$patch" default.nix || { echo "Nix package does not apply $patch" >&2; exit 1; }
done
grep -Eq 'LINE_HELPER_RUNNER_DIR=.*winePatched' default.nix || { echo "Nix wrapper does not use the patched Wine runner" >&2; exit 1; }
[[ -f src/emoji-merge-patch.py && -f src/font-fallback-patch.py ]] || { echo "Missing emoji/font fallback patch scripts" >&2; exit 1; }
[[ -x bin/line-xdg-open.sh && -x bin/line-file-dialog.sh ]] || { echo "Missing native desktop helper scripts" >&2; exit 1; }
[[ "$(head -n 1 src/line-shadow-fix.c)" == "#define _GNU_SOURCE" ]] || { echo "Shadow-fix source is not plain C" >&2; exit 1; }
grep -Fq 'ROOT/assets' install.sh || { echo "Installer does not copy runtime assets" >&2; exit 1; }
grep -Fq 'ROOT/src' install.sh || { echo "Installer does not copy shadow-fix source" >&2; exit 1; }
grep -Fq 'Wayland session detected; using XWayland XCB backend' src/line-shadow-fix.c || { echo "Shadow fix lacks Wayland/XWayland detection" >&2; exit 1; }
grep -Fq 'Native Wayland surfaces are not accessible through XCB' src/line-shadow-fix.c || { echo "Shadow fix lacks native Wayland limitation notice" >&2; exit 1; }
if grep -Fq '"steam_proton"' src/line-shadow-fix.c; then echo "Shadow fix must not match the generic Proton WM_CLASS" >&2; exit 1; fi
grep -Fq '"linelauncher.exe"' src/line-shadow-fix.c || { echo "Shadow fix does not recognize Wine LINE launcher WM_CLASS" >&2; exit 1; }
grep -Fq '"line.exe"' src/line-shadow-fix.c || { echo "Shadow fix does not recognize Wine LINE WM_CLASS" >&2; exit 1; }
grep -Fq 'StartupWMClass=line.exe' lib/desktop.sh || { echo "Desktop StartupWMClass does not match Wine LINE" >&2; exit 1; }
grep -Fq -- '--key wmclass line.exe' lib/integration.sh || { echo "KWin rule does not match Wine LINE WM_CLASS" >&2; exit 1; }
grep -Fq 'sync_wine_dark_mode' lib/desktop.sh || { echo "Missing KDE colour-scheme sync helper" >&2; exit 1; }
grep -Fq 'sync_wine_dark_mode' lib/line_app.sh || { echo "Launch path does not sync the KDE colour scheme" >&2; exit 1; }
grep -Fq 'ensure_xauthority' lib/common.sh || { echo "Missing XAUTHORITY recovery helper" >&2; exit 1; }
grep -Fq 'ensure_xauthority' lib/line_app.sh || { echo "Launch path does not recover XAUTHORITY" >&2; exit 1; }
grep -Fq 'ensure_xauthority' lib/integration.sh || { echo "Shadow integration does not recover XAUTHORITY" >&2; exit 1; }
grep -Fq 'install_native_integration' bin/line-linux || { echo "Native desktop integration was not wired into install/update/repair" >&2; exit 1; }
grep -Fq 'detect_host_ime' lib/line_app.sh || { echo "Launch path does not detect the host IME" >&2; exit 1; }
grep -Fq 'LINE_FILE_DIALOG_BIN' lib/line_app.sh || { echo "Launch unit does not pass the native file dialog helper" >&2; exit 1; }
grep -Fq 'native_status' lib/doctor.sh || { echo "Doctor does not report native integration status" >&2; exit 1; }
grep -Fq 'configure_gl_wrapper' lib/line_app.sh || { echo "Launch path does not configure nixGL/Mesa fallback" >&2; exit 1; }
grep -Fq 'LINE_HELPER_RUNNER_DIR' lib/runner.sh || { echo "Runner override for Nix packaging is missing" >&2; exit 1; }
grep -Fq 'InputStyle' lib/fonts.sh || { echo "Font profile does not set Wine InputStyle=root" >&2; exit 1; }
grep -Fq 'FALLBACK_FAMILY' lib/fonts.sh || { echo "Missing symbol fallback font setup" >&2; exit 1; }
grep -Fq 'emoji-merge-patch.py' lib/emoji.sh || { echo "Missing newer-emoji merge step" >&2; exit 1; }
grep -Fq 'winecfg_line' bin/line-linux || { echo "Missing winecfg command" >&2; exit 1; }

grep -Fq -- '--no-launch' bin/line-linux || { echo "Missing --no-launch option" >&2; exit 1; }
# The desktop entry uses LINE's own icon, which exists only after install_line.
for fn in cmd_install cmd_update; do
  awk -v fn="$fn() {" '$0 == fn {on=1} on && /^  install_line$/ {seen=1} on && /install_desktop_entry/ {ok=seen} on && /^}/ {exit} END {exit !ok}' bin/line-linux \
    || { echo "$fn writes the desktop entry before LINE is installed" >&2; exit 1; }
done
grep -Fq 'line-linux quit' bin/line-linux || { echo "Missing scoped LINE quit command" >&2; exit 1; }
grep -Fq 'wineserver' bin/line-linux || { echo "Missing Wine shutdown fallback" >&2; exit 1; }
grep -Fq 'Actions=Quit;' lib/desktop.sh || { echo "Missing desktop Quit action" >&2; exit 1; }
grep -Fq "Exec=\$helper_bin quit" lib/desktop.sh || { echo "Desktop Quit action does not use helper" >&2; exit 1; }
grep -Fq 'Running post-install health check' bin/line-linux || { echo "Missing post-install health check" >&2; exit 1; }
grep -Fq 'release_operation_lock' bin/line-linux || { echo "Install launch path must release operation lock" >&2; exit 1; }

grep -Fq 'RUNTIME_FAMILY="wine-staging"' config/manifest.sh || { echo "Missing Wine Staging runtime" >&2; exit 1; }
grep -Fq 'RUNNER_VERSION="11.23"' config/manifest.sh || { echo "Missing pinned Wine version" >&2; exit 1; }
grep -Fq 'prefix-backup-' lib/runner.sh || { echo "Missing prefix migration backup" >&2; exit 1; }
grep -Fq "df -Pk \"\$CACHE_HOME\"" lib/runner.sh || { echo "Backup free-space check must target CACHE_HOME" >&2; exit 1; }
grep -Fq 'prefix_line_is_running' lib/runner.sh || { echo "Missing running-LINE migration guard" >&2; exit 1; }
grep -Fq 'Close LINE before migrating the Wine runtime' lib/runner.sh || { echo "Missing running-LINE guidance" >&2; exit 1; }
grep -Fq \"\$STATE_HOME/state.env\" bin/line-linux || { echo "Uninstall must remove helper state" >&2; exit 1; }
grep -Fq "rmdir" bin/line-linux || { echo "Uninstall must only remove an empty state directory" >&2; exit 1; }
grep -Fq "\"\$APP_HOME/state.env\"" bin/line-linux || { echo "Uninstall must remove state compatibility link" >&2; exit 1; }
grep -Fq 'original LINE prefix was restored' lib/runner.sh || { echo "Missing prefix rollback" >&2; exit 1; }
grep -Fq 'zlib-ng-compat' lib/distro.sh || { echo "CachyOS zlib-ng-compat handling was lost" >&2; exit 1; }
grep -Fq 'install_shadow_fix' bin/line-linux || { echo "Shadow integration was lost" >&2; exit 1; }
grep -Fq 'kwin_rule' bin/line-linux || { echo "KWin integration was lost" >&2; exit 1; }
grep -Fq 'graphics_doctor' lib/graphics.sh || { echo "Missing graphics diagnostics" >&2; exit 1; }

echo 'Smoke tests passed.'
