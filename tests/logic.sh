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
# shellcheck source=../lib/fonts.sh
source "$ROOT/lib/fonts.sh"
# shellcheck source=../lib/line_app.sh
source "$ROOT/lib/line_app.sh"
# shellcheck source=../lib/native.sh
source "$ROOT/lib/native.sh"
DRY_RUN=0

# A wineserver left over from another Wine build must be stopped before launch:
# the same version string can speak a different server protocol.
mkdir -p "$TMP/old" "$TMP/new"
# Copies of bash, not sleep: a multicall coreutils refuses to run under another name.
cp "$BASH" "$TMP/old/wineserver"
cp "$BASH" "$TMP/new/wineserver"
mkfifo "$TMP/block"
# shellcheck disable=SC2016 # expanded by the copied bash
block='read -r -t 30 <>"$0"'
WINEPREFIX="$PREFIX" "$TMP/old/wineserver" -c "$block" "$TMP/block" & stale=$!
WINEPREFIX="$PREFIX" "$TMP/new/wineserver" -c "$block" "$TMP/block" & current=$!
WINEPREFIX="$TMP/other-prefix" "$TMP/old/wineserver" -c "$block" "$TMP/block" & foreign=$!
sleep 0.2
RUNNER_BIN="$TMP/new" stop_stale_wineserver
if kill -0 "$stale" 2>/dev/null; then echo "Stale wineserver survived" >&2; exit 1; fi
kill -0 "$current" || { echo "Current wineserver was stopped" >&2; exit 1; }
kill -0 "$foreign" || { echo "Another prefix's wineserver was stopped" >&2; exit 1; }
kill "$current" "$foreign"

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
[[ "$LINE_SEED_TH_URL" == https://seed.line.me/* ]]
[[ "$LINE_SEED_TH_SHA256" =~ ^[0-9a-f]{64}$ ]]

fail() { echo "$*" >&2; exit 1; }

# XAUTHORITY recovery: keep a readable value, else ask the user manager, then
# XDG_RUNTIME_DIR/xauth_*, then ~/.Xauthority. Without DISPLAY, change nothing.
(
  DISPLAY=:0 HOME="$TMP/xauth-home" XDG_RUNTIME_DIR="$TMP/xauth-run"
  mkdir -p "$HOME" "$XDG_RUNTIME_DIR"
  printf 'cookie\n' > "$TMP/xauth-current"
  printf 'cookie\n' > "$XDG_RUNTIME_DIR/xauth_runtime"
  printf 'cookie\n' > "$HOME/.Xauthority"
  # shellcheck disable=SC2329 # called by ensure_xauthority
  systemctl() { printf 'DISPLAY=:0\nXAUTHORITY=%s\n' "$XAUTH_STUB_VALUE"; }
  RUNNER_BIN="$TMP/xauth-runner/bin"

  XAUTHORITY="$TMP/xauth-current"
  export XAUTHORITY
  ensure_xauthority
  [[ "$XAUTHORITY" == "$TMP/xauth-current" ]]

  unset XAUTHORITY
  export XAUTH_STUB_VALUE="$TMP/xauth-current"
  ensure_xauthority
  [[ "$XAUTHORITY" == "$TMP/xauth-current" ]]

  unset XAUTHORITY
  export XAUTH_STUB_VALUE="$TMP/xauth-missing"
  ensure_xauthority
  [[ "$XAUTHORITY" == "$XDG_RUNTIME_DIR/xauth_runtime" ]]

  rm "$XDG_RUNTIME_DIR/xauth_runtime"
  unset XAUTHORITY
  ensure_xauthority
  [[ "$XAUTHORITY" == "$HOME/.Xauthority" ]]

  # Wine commands and the detached launch unit inherit the recovered cookie.
  printf 'cookie\n' > "$XDG_RUNTIME_DIR/xauth_runtime"
  unset XAUTHORITY WAYLAND_DISPLAY FONTCONFIG_FILE
  # shellcheck disable=SC2329 # called by wine_env
  export_line_fontconfig() { :; }
  wine_env
  [[ "$XAUTHORITY" == "$XDG_RUNTIME_DIR/xauth_runtime" ]]
  unset XAUTHORITY
  prepare_graphics_env
  [[ "$XAUTHORITY" == "$XDG_RUNTIME_DIR/xauth_runtime" ]]
  [[ "$XDG_SESSION_TYPE" == x11 ]]

  unset DISPLAY XAUTHORITY
  ensure_xauthority
  [[ -z ${XAUTHORITY:-} ]]
)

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
[[ ${WINE_FAIL_IMPORT:-0} == 1 && $1 == reg && $2 == import ]] && exit 1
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

# Only registry values whose data matches are deleted, under their own key, CRLF or not.
cat > "$TMP/fonts.reg" <<'REG'
Windows Registry Editor Version 5.00

[HKEY_LOCAL_MACHINE\Software\Microsoft\Windows NT\CurrentVersion\Fonts]
"Arial (TrueType)"="arial.ttf"
"Noto Sans (TrueType)"="Z:\\usr\\share\\fonts\\NotoSans.ttf"
"Say \"hi\" (TrueType)"="z:\\tmp\\hi.ttf"

[HKEY_LOCAL_MACHINE\Software\Microsoft\Windows\CurrentVersion\Fonts]
"Tahoma (TrueType)"="tahoma.ttf"
REG
deletions=$(registry_deletions '^"[Zz]:' < "$TMP/fonts.reg")
[[ "$deletions" == $'\n[HKEY_LOCAL_MACHINE\\Software\\Microsoft\\Windows NT\\CurrentVersion\\Fonts]\n"Noto Sans (TrueType)"=-\n"Say \\"hi\\" (TrueType)"=-' ]]
[[ "$(sed 's/$/\r/' "$TMP/fonts.reg" | registry_deletions '^"[Zz]:')" == "$deletions" ]]
[[ -z "$(registry_deletions '^"sourcehansans\.ttc"$' < "$TMP/fonts.reg")" ]]

# LINE's font set lists only the directories of its fallback families, escaped
# for XML, and falls back to every host font without Noto Sans Thai.
mkdir -p "$TMP/bin"
cat > "$TMP/bin/fc-list" <<'STUB'
#!/usr/bin/env bash
fonts=('Noto Sans|/fonts/noto/NotoSans.ttf' 'Noto Sans CJK JP|/fonts/cjk & <co>/NotoSansCJK.ttc'
  'Liberation Sans|/fonts/liberation/LiberationSans.ttf' 'Noto Serif|/fonts/noto-serif/NotoSerif.ttf'
  'DejaVu Sans|/fonts/dejavu/DejaVuSans.ttf')
[[ -n ${FONT_STUB_NO_THAI:-} ]] || fonts+=('Noto Sans Thai|/fonts/noto/NotoSansThai.ttf')
for font in "${fonts[@]}"; do
  family=${font%%|*}
  if [[ ${1:-} == :family=* ]]; then
    [[ $family == "${1#:family=}" ]] && printf '%s\n' "$family"
  else
    printf '%s\t%s\n' "$family" "${font#*|}"
  fi
done
exit 0
STUB
chmod +x "$TMP/bin/fc-list"
conf=$(line_fontconfig_path)
printf '<fontconfig><include>/etc/fonts/fonts.conf</include></fontconfig>\n' > "$conf"
PATH="$TMP/bin:$PATH" ensure_line_fontconfig
grep -Fq '<dir>/fonts/noto</dir>' "$conf"
grep -Fq '<dir>/fonts/cjk &amp; &lt;co&gt;</dir>' "$conf"
grep -Fq '<dir>/fonts/liberation</dir>' "$conf"
grep -Fq '<string>Noto Color Emoji</string>' "$conf"
if grep -Eq 'dejavu|noto-serif|<include>' "$conf"; then fail 'LINE font set includes unrelated fonts'; fi
before=$(cat "$conf")
PATH="/nonexistent:$PATH" ensure_line_fontconfig
[[ "$(cat "$conf")" == "$before" ]]
if [[ -r /etc/fonts/fonts.conf ]]; then
  FONT_STUB_NO_THAI=1 PATH="$TMP/bin:$PATH" ensure_line_fontconfig rewrite
  grep -Fq '<include>/etc/fonts/fonts.conf</include>' "$conf"
  if grep -Fq '<dir>' "$conf"; then fail 'LINE font set was reduced without Noto Sans Thai'; fi
fi
PATH="$TMP/bin:$PATH" ensure_line_fontconfig rewrite
DRY_RUN=0 LINE_FONTCONFIG_FILE='' PATH="$TMP/bin:$PATH" export_line_fontconfig
[[ "$FONTCONFIG_FILE" == "$conf" ]]

# Status checks start Wine too, and must not show it the host's whole font set.
unset FONTCONFIG_FILE
: > "$WINE_FONTCONFIG_LOG"
touch "$PREFIX/system.reg" "$PREFIX/.line-linux-font-profile-$FONT_PROFILE_VERSION" "$(graphics_marker_path)"
font_profile_status || true
graphics_profile_status || true
[[ -s "$WINE_FONTCONFIG_LOG" ]]
if grep -vFxq "$conf" "$WINE_FONTCONFIG_LOG"; then fail 'A status check ran Wine without LINE fontconfig'; fi

# With host Noto Sans CJK, Source Han Sans is removed and every Windows CJK name
# Winetricks used points at the Noto region, non-ASCII names included.
touch "$PREFIX/drive_c/windows/Fonts/sourcehansans.ttc"
use_host_cjk_fonts
[[ ! -e "$PREFIX/drive_c/windows/Fonts/sourcehansans.ttc" ]]
grep -Fxq '[HKEY_CURRENT_USER\Software\Wine\Fonts\Replacements]' "$WINE_IMPORT"
grep -Fxq '"Microsoft YaHei UI"="Noto Sans CJK SC"' "$WINE_IMPORT"
grep -Fxq '"PMingLiU"="Noto Sans CJK TC"' "$WINE_IMPORT"
grep -Fxq '"メイリオ"="Noto Sans CJK JP"' "$WINE_IMPORT"
grep -Fxq '"맑은 고딕"="Noto Sans CJK KR"' "$WINE_IMPORT"
[[ "$(grep -c '="Noto Sans CJK' "$WINE_IMPORT")" == "${#LINE_CJK_ALIASES[@]}" ]]
[[ -z "$(find "$PREFIX/drive_c/windows/temp" -name 'line-linux-reg.*')" ]]

# The font profile sets smoothing and replacements, never the UI scale.
profile=$(font_profile_reg 'LINE Seed Sans TH' 'LINE Seed Sans TH' 'Noto Sans' 'Liberation Sans')
grep -Fxq '"FontSmoothingGamma"=dword:00000578' <<<"$profile"
grep -Fxq '"Segoe UI"="LINE Seed Sans TH"' <<<"$profile"
grep -Fxq '"Leelawadee UI Semilight"="LINE Seed Sans TH"' <<<"$profile"
grep -Fxq '"Arial"="Liberation Sans"' <<<"$profile"
grep -Fxq '"InputStyle"="root"' <<<"$profile"
grep -Fxq '"Segoe UI Symbol"="LINE Symbols Fallback"' <<<"$profile"
grep -Fxq '"Javanese Text"="LINE Symbols Fallback"' <<<"$profile"
grep -Fxq '"Microsoft Himalaya"="LINE Symbols Fallback"' <<<"$profile"
if grep -q LogPixels <<<"$profile"; then fail 'Font profile resets the UI scale'; fi

# The UI font comes from --ui-font, then the prefix's saved choice, then Noto.
UI_FONT=''
[[ "$(line_ui_font)" == noto ]]
printf 'line-seed \r\n' > "$PREFIX/.line-linux-ui-font"
[[ "$(line_ui_font)" == line-seed ]]
[[ "$(UI_FONT=noto line_ui_font)" == noto ]]
printf 'comic\n' > "$PREFIX/.line-linux-ui-font"
[[ "$(line_ui_font 2>/dev/null)" == noto ]]
is_ui_font line-seed
if is_ui_font comic; then fail 'Unknown UI font accepted'; fi

# A LINE Seed archive that does not match the pinned hash installs nothing.
cat > "$TMP/bin/curl" <<'STUB'
#!/usr/bin/env bash
while (($#)); do
  if [[ $1 == -o ]]; then shift; printf 'not the LINE Seed archive' > "$1"; fi
  shift
done
STUB
chmod +x "$TMP/bin/curl"
printf 'stale\n' > "$CACHE_HOME/LINE_Seed_Sans_TH.zip"
if PATH="$TMP/bin:$PATH" install_line_seed_fonts 2>/dev/null; then fail 'Unverified LINE Seed archive accepted'; fi
[[ -z "$(find "$PREFIX/drive_c/windows/Fonts" -name 'LINESeedSansTH_*')" ]]

# Color emoji.
# shellcheck source=../lib/emoji.sh
source "$ROOT/lib/emoji.sh"
ROOT_DIR="$TMP/root"
mkdir -p "$ROOT_DIR/src"
(cd "$ROOT" && cp "${DWRITE_SHIM_SOURCES[@]}" src/twemoji-outline-patch.py src/emoji-merge-patch.py src/font-fallback-patch.py "$ROOT_DIR/src/")
sys32="$PREFIX/drive_c/windows/system32"
fonts="$PREFIX/drive_c/windows/Fonts"
mkdir -p "$sys32" "$RUNNERS_HOME/$RUNNER_NAME/lib/wine/x86_64-windows" "$RUNNERS_HOME/wine-next/lib/wine/x86_64-windows"
printf 'wine dwrite 1' > "$RUNNERS_HOME/$RUNNER_NAME/lib/wine/x86_64-windows/dwrite.dll"
printf 'wine dwrite 2' > "$RUNNERS_HOME/wine-next/lib/wine/x86_64-windows/dwrite.dll"
mkdir -p "$RUNNERS_HOME/wine-next/bin"
cp "$RUNNER_BIN/wine" "$RUNNERS_HOME/wine-next/bin/wine"
printf 'shim %s 1' "$DWRITE_SHIM_MARKER" > "$TMP/shim.dll"
printf 'patched font' > "$TMP/font.ttf"

# Runs install_emoji with the font and the shim available or not.
emoji_run() {
  local have=$1
  (
    # shellcheck disable=SC2329 # called by install_emoji
    prepare_emoji_font() { [[ $have == *font* ]] && printf '%s' "$TMP/font.ttf"; }
    # shellcheck disable=SC2329 # called by install_emoji
    build_dwrite_shim() { [[ $have == *shim* ]] && printf '%s' "$TMP/shim.dll"; }
    install_emoji
  ) >/dev/null 2>&1
}

# Without the font or without the shim nothing changes, so emoji are never half
# installed. The text file older releases installed as NotoEmoji-Regular.ttf goes.
for have in font shim; do
  printf 'wine dwrite 0' > "$sys32/dwrite.dll"
  printf 'base64 text' > "$fonts/NotoEmoji-Regular.ttf"
  : > "$WINE_LOG"
  emoji_run "$have"
  [[ "$(cat "$sys32/dwrite.dll")" == 'wine dwrite 0' && ! -e "$sys32/dwrite_real.dll" ]] || fail "Emoji installed with only the $have"
  [[ ! -e "$fonts/NotoEmoji-Regular.ttf" && ! -e "$fonts/$EMOJI_FONT" && ! -s "$WINE_LOG" ]]
  if emoji_status; then fail 'Emoji reported as installed'; fi
done

# With both, the shim forwards to the runner's own dwrite.dll and only LINE's processes load it.
emoji_run font,shim
[[ "$(cat "$sys32/dwrite_real.dll")" == 'wine dwrite 1' ]]
cmp -s "$TMP/shim.dll" "$sys32/dwrite.dll"
cmp -s "$TMP/font.ttf" "$fonts/$EMOJI_FONT"
grep -Fxq '"Segoe UI Emoji"="Twemoji Mozilla"' "$WINE_IMPORT"
grep -Fxq '"Twemoji Mozilla (TrueType)"="Twemoji.Mozilla.ttf"' "$WINE_IMPORT"
for app in LINE.exe LineMediaPlayer.exe LineCall.exe; do
  grep -Fxq "[HKEY_CURRENT_USER\\Software\\Wine\\AppDefaults\\$app\\DllOverrides]" "$WINE_IMPORT"
done
[[ $(grep -c '^"dwrite"="native,builtin"$' "$WINE_IMPORT") == 3 ]]
emoji_status

# A second run changes nothing, also after signing rewrote both DLLs.
printf ' signed' >> "$sys32/dwrite_real.dll"
printf ' signed' >> "$sys32/dwrite.dll"
emoji_run font,shim
[[ "$(cat "$sys32/dwrite_real.dll")" == 'wine dwrite 1 signed' ]]
[[ "$(cat "$sys32/dwrite.dll")" == "shim $DWRITE_SHIM_MARKER 1 signed" ]]
emoji_status

# A changed shim source reaches the prefix.
printf '// changed\n' >> "$ROOT_DIR/src/dwrite-colorfix.c"
if emoji_status; then fail 'Old shim reported as current'; fi
printf 'shim %s 2' "$DWRITE_SHIM_MARKER" > "$TMP/shim.dll"
emoji_run font,shim
cmp -s "$TMP/shim.dll" "$sys32/dwrite.dll"
emoji_status

# So does a change to the second source.
printf '// changed\n' >> "$ROOT_DIR/src/image-mapping.c"
if emoji_status; then fail 'Shim with an old image-mapping.c reported as current'; fi
emoji_run font,shim
emoji_status

# After a runner change dwrite_real.dll comes from the new runner even when
# nothing can be built, and doctor reports emoji as missing until they are rebuilt.
(
  RUNNER_NAME=wine-next
  emoji_run ''
  [[ "$(cat "$sys32/dwrite_real.dll")" == 'wine dwrite 2' ]]
  [[ $(find "$PREFIX" -maxdepth 1 -name '.line-linux-dwrite-real-*' | wc -l) == 1 ]]
  if emoji_status; then fail 'Emoji reported as installed for the new runner'; fi
  emoji_run font,shim
  emoji_status
)

# A failed registry import leaves emoji reported as missing.
printf '// changed again\n' >> "$ROOT_DIR/src/dwrite-colorfix.c"
(
  export WINE_FAIL_IMPORT=1
  emoji_run font,shim
)
if emoji_status; then fail 'Emoji reported as installed without registry entries'; fi

# The cached DLL follows the content of the sources, not their dates: an archive
# can hold new sources with old dates. The path has an & because bash can expand it.
(
  mkdir -p "$TMP/a & b"
  cp -R "$ROOT_DIR/src" "$TMP/a & b/"
  ROOT_DIR="$TMP/a & b"
  # shellcheck disable=SC2329 # called by build_dwrite_shim
  windows_cc() {
    while [[ $1 != -o ]]; do shift; done
    printf 'build\n' >> "$TMP/builds"
    cat "${@:3}" > "$2"
  }
  built_from_sources() { cmp -s "$(build_dwrite_shim)" <(cd "$ROOT_DIR" && cat "${DWRITE_SHIM_SOURCES[@]}"); }
  printf 'old build' > "$CACHE_HOME/dwrite-colorfix.dll"
  built_from_sources || fail 'The shim was not built from all sources'
  built_from_sources
  [[ $(wc -l < "$TMP/builds") == 1 ]] || fail 'An unchanged shim was built again'
  printf '// new\n' >> "$ROOT_DIR/src/image-mapping.c"
  touch -d '2001-01-01' "$ROOT_DIR"/src/*
  built_from_sources || fail 'A cached shim was used for changed sources with old dates'
  [[ $(find "$CACHE_HOME" -name 'dwrite-*.dll' | wc -l) == 1 ]] || fail 'Old shim builds were left in the cache'
  mkdir "$TMP/relative-cache" "$TMP/full-cache"
  (cd "$TMP" && CACHE_HOME=relative-cache built_from_sources) || fail 'The shim was not built in a relative cache'
  (
    # shellcheck disable=SC2329 # called by build_dwrite_shim
    mv() { return 1; }
    ! CACHE_HOME="$TMP/full-cache" build_dwrite_shim >/dev/null 2>&1
  ) || fail 'A shim that never reached the cache was reported as built'
  rm "$ROOT_DIR/src/image-mapping.c"
  if build_dwrite_shim >/dev/null 2>&1; then fail 'The shim was built without one of its sources'; fi
  if emoji_stamp_path >/dev/null 2>&1; then fail 'A stamp was made without one of the sources'; fi
)

# Downloads that do not match their pinned hash are not used.
printf 'stale\n' > "$CACHE_HOME/Twemoji.Mozilla-$TWEMOJI_VERSION.ttf"
if PATH="$TMP/bin:$PATH" prepare_emoji_font >/dev/null 2>&1; then fail 'Unverified Twemoji accepted'; fi
[[ ! -e "$CACHE_HOME/Twemoji.Mozilla-$TWEMOJI_VERSION-outlined.ttf" ]]
if PATH="$TMP/bin:$PATH" fetch_verified 'a wheel' "$ZIGLANG_WHEEL_URL" "$ZIGLANG_WHEEL_SHA256" "$TMP/zig.whl" 2>/dev/null; then
  fail 'Unverified wheel accepted'
fi
[[ "$TWEMOJI_URL" == "https://github.com/mozilla/twemoji-colr/releases/download/v$TWEMOJI_VERSION/Twemoji.Mozilla.ttf" ]]
[[ "$FONTTOOLS_WHEEL_URL" == https://files.pythonhosted.org/*/fonttools-*-py3-none-any.whl ]]
[[ "$ZIGLANG_WHEEL_URL" == https://files.pythonhosted.org/*/ziglang-*x86_64*.whl ]]
for sha in "$TWEMOJI_SHA256" "$FONTTOOLS_WHEEL_SHA256" "$ZIGLANG_WHEEL_SHA256"; do
  [[ "$sha" =~ ^[0-9a-f]{64}$ ]]
done

# The file dialog bridge passes the portal's selection back as a Windows path.
(
  fd_home="$TMP/fd-home"
  mkdir -p "$fd_home/Downloads" "$TMP/fd-bin"
  cat > "$TMP/fd-bin/winepath" <<'STUB'
#!/usr/bin/env bash
if [[ $1 == -u ]]; then printf '%s\n' "$2"; else printf 'Z:%s\n' "$2"; fi
STUB
  cat > "$TMP/fd-portal" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$FD_SELECTED"
STUB
  chmod +x "$TMP/fd-bin/winepath" "$TMP/fd-portal"
  HOME="$fd_home" PATH="$TMP/fd-bin:$PATH" LINE_PORTAL_FILE_DIALOG="$TMP/fd-portal" \
    FD_SELECTED="$fd_home/Downloads/chosen file.txt" \
    "$ROOT/bin/line-file-dialog.sh" open "$TMP/fd-out" "Open" "" "" "" ""
  [[ "$(cat "$TMP/fd-out")" == "Z:$fd_home/Downloads/chosen file.txt" ]]
)

# The host IME is detected when the desktop session did not export XMODIFIERS.
(
  export LINE_PROC_ROOT="$TMP/fake-proc"
  mkdir -p "$LINE_PROC_ROOT/1234"
  printf 'fcitx5\n' > "$LINE_PROC_ROOT/1234/comm"
  unset XMODIFIERS GTK_IM_MODULE QT_IM_MODULE SDL_IM_MODULE
  detect_host_ime
  [[ "$XMODIFIERS" == '@im=fcitx' ]]
  # shellcheck disable=SC2153 # set by detect_host_ime
  [[ "$GTK_IM_MODULE" == fcitx && "$QT_IM_MODULE" == fcitx && "$SDL_IM_MODULE" == fcitx ]]
  export XMODIFIERS='@im=ibus' QT_IM_MODULE=ibus
  detect_host_ime
  [[ "$XMODIFIERS" == '@im=ibus' && "$QT_IM_MODULE" == ibus ]]
)

# Native integration installs the shims, portal helper and registry handlers.
(
  export APP_HOME="$TMP/native-app" CACHE_HOME="$TMP/native-cache" PREFIX="$TMP/native-prefix"
  export RUNNERS_HOME="$TMP/native-runners"
  RUNNER_NAME="wine-11.23-staging-amd64-wow64"
  ROOT_DIR="$ROOT"
  mkdir -p "$APP_HOME" "$CACHE_HOME" "$PREFIX/drive_c/windows/system32" "$TMP/native-build" \
    "$RUNNERS_HOME/$RUNNER_NAME/lib/wine/x86_64-windows"
  printf 'builtin-explorer' > "$RUNNERS_HOME/$RUNNER_NAME/lib/wine/x86_64-windows/explorer.exe"
  printf 'portal-helper' > "$TMP/native-build/portal"
  printf 'explorer-shim line-linux-helper-explorer-shim' > "$TMP/native-build/explorer.exe"
  printf 'filedlg-shim line-linux-helper-filedlg-shim' > "$TMP/native-build/line_filedlg.dll"
  # shellcheck disable=SC2329 # called by install_native_integration
  build_portal_file_dialog() { printf '%s' "$TMP/native-build/portal"; }
  # shellcheck disable=SC2329 # called by install_native_integration
  build_explorer_shim() { printf '%s' "$TMP/native-build/explorer.exe"; }
  # shellcheck disable=SC2329 # called by install_native_integration
  build_file_dialog_shim() { printf '%s' "$TMP/native-build/line_filedlg.dll"; }
  # shellcheck disable=SC2329 # called by wine_env
  export_line_fontconfig() { :; }
  # shellcheck disable=SC2329 # called by install_native_integration
  import_registry() { cat > "$TMP/native-import.reg"; }
  install_native_integration
  cmp -s "$TMP/native-build/portal" "$APP_HOME/line-portal-file-dialog"
  cmp -s "$TMP/native-build/explorer.exe" "$PREFIX/drive_c/windows/system32/explorer.exe"
  cmp -s "$TMP/native-build/explorer.exe" "$PREFIX/drive_c/windows/explorer.exe"
  [[ "$(cat "$PREFIX/drive_c/windows/system32/explorer_real.exe")" == builtin-explorer ]]
  cmp -s "$TMP/native-build/line_filedlg.dll" "$PREFIX/drive_c/windows/system32/line_filedlg.dll"
  grep -Fq 'DllOverrides]' "$TMP/native-import.reg"
  grep -Fq '"explorer.exe"="native,builtin"' "$TMP/native-import.reg"
  grep -Fq "C:\\\\windows\\\\system32\\\\start.exe /unix" "$TMP/native-import.reg"
  grep -Fq "$ROOT/bin/line-xdg-open.sh" "$TMP/native-import.reg"
  [[ "$(grep -c 'InprocServer32' "$TMP/native-import.reg")" == 4 ]]
  grep -Fq 'DC1C5A9C-E88A-4DDE-A5A1-60F82A20AEF7' "$TMP/native-import.reg"
  grep -Fq 'C0B4E2F3-BA21-4773-8DBA-335EC946EB8B' "$TMP/native-import.reg"
  native_status
  # A second run refreshes registry entries without overwriting a signed DLL.
  printf ' signed' >> "$PREFIX/drive_c/windows/system32/line_filedlg.dll"
  install_native_integration
  [[ "$(cat "$PREFIX/drive_c/windows/system32/line_filedlg.dll")" == 'filedlg-shim line-linux-helper-filedlg-shim signed' ]]
  native_status
)

# Native Wine Wayland mode clears DISPLAY and keeps WAYLAND_DISPLAY.
(
  DISPLAY=:0 WAYLAND_DISPLAY=wayland-test XDG_SESSION_TYPE=wayland DISPLAY_BACKEND=wayland
  prepare_graphics_env
  [[ "$XDG_SESSION_TYPE" == wayland && -z ${DISPLAY:-} && "$WAYLAND_DISPLAY" == wayland-test ]]
)

# GL wrapper detection and the Nix Mesa/libglvnd fallback.
if [[ ! -e /etc/NIXOS && ! -d /run/opengl-driver/lib/dri ]]; then
  (
    mkdir -p "$TMP/gl-bin" "$TMP/nix-mesa/lib/dri" "$TMP/nix-mesa/lib/gbm" \
      "$TMP/nix-mesa/share/glvnd/egl_vendor.d" "$TMP/nix-mesa/share/vulkan/icd.d" \
      "$TMP/nix-libglvnd/lib"
    printf '{}' > "$TMP/nix-mesa/share/glvnd/egl_vendor.d/50_mesa.json"
    printf '{}' > "$TMP/nix-mesa/share/vulkan/icd.d/test.json"
    cat > "$TMP/gl-bin/nixglhost" <<'STUB'
#!/usr/bin/env bash
exec "$@"
STUB
    chmod +x "$TMP/gl-bin/nixglhost"

    LINE_HELPER_NO_NIXGL=1 configure_gl_wrapper
    [[ ${#GL_WRAPPER[@]} == 0 && ${#GL_ENV[@]} == 0 ]]

    PATH="$TMP/gl-bin:$PATH" configure_gl_wrapper
    [[ ${GL_WRAPPER[0]:-} == nixglhost && ${#GL_ENV[@]} == 0 ]]

    saved_path=$PATH
    PATH="/nonexistent" LINE_HELPER_NIX_MESA="$TMP/nix-mesa" LINE_HELPER_NIX_LIBGLVND="$TMP/nix-libglvnd" configure_gl_wrapper
    PATH=$saved_path
    [[ ${#GL_WRAPPER[@]} == 0 && ${#GL_ENV[@]} == 6 ]]
    printf '%s\n' "${GL_ENV[@]}" > "$TMP/gl-env"
    grep -Fq "LIBGL_DRIVERS_PATH=$TMP/nix-mesa/lib/dri" "$TMP/gl-env"
    grep -Fq "GBM_BACKENDS_PATH=$TMP/nix-mesa/lib/gbm" "$TMP/gl-env"
    grep -Fq "__EGL_VENDOR_LIBRARY_FILENAMES=$TMP/nix-mesa/share/glvnd/egl_vendor.d/50_mesa.json" "$TMP/gl-env"
    grep -Fq "LD_LIBRARY_PATH=$TMP/nix-mesa/lib:$TMP/nix-libglvnd/lib" "$TMP/gl-env"
    grep -Fq "VK_DRIVER_FILES=$TMP/nix-mesa/share/vulkan/icd.d/test.json" "$TMP/gl-env"
  )
fi

# Prebuilt Nix artifacts override runtime compilation.
(
  printf 'dwrite' > "$TMP/prebuilt-dwrite.dll"
  printf 'explorer' > "$TMP/prebuilt-explorer.exe"
  printf 'filedlg' > "$TMP/prebuilt-filedlg.dll"
  printf 'font' > "$TMP/prebuilt-font.ttf"
  printf 'fallback' > "$TMP/prebuilt-fallback.ttf"
  printf '#!/usr/bin/env bash\n' > "$TMP/prebuilt-portal"
  chmod +x "$TMP/prebuilt-portal"
  APP_HOME="$TMP/prebuilt-app" CACHE_HOME="$TMP/prebuilt-cache" STATE_HOME="$TMP/prebuilt-state" PREFIX="$TMP/prebuilt-prefix" ROOT="$ROOT" \
    LINE_HELPER_DWRITE_SHIM="$TMP/prebuilt-dwrite.dll" LINE_HELPER_EXPLORER_SHIM="$TMP/prebuilt-explorer.exe" \
    LINE_HELPER_FILE_DIALOG_SHIM="$TMP/prebuilt-filedlg.dll" LINE_HELPER_PORTAL_FILE_DIALOG="$TMP/prebuilt-portal" \
    LINE_HELPER_EMOJI_FONT="$TMP/prebuilt-font.ttf" LINE_HELPER_FALLBACK_FONT="$TMP/prebuilt-fallback.ttf" bash -c '
      set -euo pipefail
      cd "$ROOT"
      source config/manifest.sh
      source lib/common.sh
      source lib/emoji.sh
      source lib/fonts.sh
      source lib/native.sh
      [[ "$(build_dwrite_shim)" == "$LINE_HELPER_DWRITE_SHIM" ]]
      [[ "$(prepare_emoji_font)" == "$LINE_HELPER_EMOJI_FONT" ]]
      [[ "$(prepare_fallback_font)" == "$LINE_HELPER_FALLBACK_FONT" ]]
      [[ "$(build_explorer_shim)" == "$LINE_HELPER_EXPLORER_SHIM" ]]
      [[ "$(build_file_dialog_shim)" == "$LINE_HELPER_FILE_DIALOG_SHIM" ]]
      [[ "$(build_portal_file_dialog)" == "$LINE_HELPER_PORTAL_FILE_DIALOG" ]]
    '
)

# A different Wine build refreshes and re-signs the prefix once; the same build does not.
(
  # shellcheck source=/dev/null
  source "$ROOT/lib/runner.sh"
  PREFIX="$TMP/refresh-prefix" RUNNER_BIN="$TMP/refresh-bin"
  mkdir -p "$PREFIX" "$RUNNER_BIN"
  printf '#!/bin/sh\n' | tee "$RUNNER_BIN/wine" "$RUNNER_BIN/wineserver" >/dev/null
  # shellcheck disable=SC2016 # expanded by the stub
  printf '#!/bin/sh\necho "$*" >> "$0.args"\n' > "$RUNNER_BIN/wineboot"
  chmod +x "$RUNNER_BIN"/*
  signed="$TMP/refresh-count"
  # shellcheck disable=SC2329 # called by refresh_prefix_for_new_build
  ensure_osslsigncode() { :; }
  # shellcheck disable=SC2329
  signing_is_current() { :; }
  # shellcheck disable=SC2329
  acquire_operation_lock() { :; }
  # shellcheck disable=SC2329
  install_emoji() { :; }
  # shellcheck disable=SC2329
  install_native_integration() { :; }
  # shellcheck disable=SC2329
  sign_wine_dlls() { echo >> "$signed"; }
  refresh_prefix_for_new_build >/dev/null
  refresh_prefix_for_new_build >/dev/null
  [[ $(wc -l < "$signed") == 1 ]] || { echo "Unchanged Wine build was refreshed again" >&2; exit 1; }
  echo old-build > "$PREFIX/.line-linux-wine-build"
  refresh_prefix_for_new_build >/dev/null
  [[ $(wc -l < "$signed") == 2 ]] || { echo "New Wine build was not re-signed" >&2; exit 1; }
  grep -qx -- '-i -u' "$RUNNER_BIN/wineboot.args" || { echo "Refresh would run autostart entries" >&2; exit 1; }
)

echo 'Logic tests passed.'
