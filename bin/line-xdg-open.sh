#!/usr/bin/env bash
# Ported from Premkub06/line-desktop-nix (MIT License).
set -euo pipefail

SELECT_MODE=0
if [ "$#" -lt 1 ]; then
  # explorer.exe without a path means "open the file manager". Use the
  # host user's home directory so xdg-open dispatches to Dolphin (or the
  # user's configured default), never Wine's explorer_real.exe.
  TARGET="${HOME:-}"
else
  TARGET="$1"
fi
case "$TARGET" in
  /select,|/SELECT,|/select|/SELECT)
    SELECT_MODE=1
    TARGET="${2:-}"
    ;;
  /select,*|/SELECT,*)
    SELECT_MODE=1
    TARGET="${TARGET#*,}"
    ;;
esac

# Strip surrounding double quotes and leading whitespace if Wine passed them literally
TARGET="${TARGET#"${TARGET%%[![:space:]]*}"}"
TARGET="${TARGET#\"}"
TARGET="${TARGET%\"}"
[ -n "$TARGET" ] || exit 0

# Find host xdg-open and dbus-send first so the host DE's MIME/session integration is used
find_host_bin() {
  local bin="$1" candidate override=""
  case "$bin" in
    xdg-open) override="${LINE_HOST_XDG_OPEN_BIN:-}" ;;
    dbus-send) override="${LINE_HOST_DBUS_SEND_BIN:-}" ;;
  esac
  if [[ -n $override && -x $override ]]; then
    printf '%s' "$override"
    return 0
  fi
  for candidate in "/usr/bin/$bin" "/run/current-system/sw/bin/$bin" "/usr/local/bin/$bin"; do
    if [[ -x $candidate ]]; then
      printf '%s' "$candidate"
      return 0
    fi
  done
  candidate=$(command -v "$bin" 2>/dev/null || true)
  [[ -n $candidate ]] || return 1
  printf '%s' "$candidate"
}

XDG_OPEN_BIN="$(find_host_bin xdg-open || true)"
DBUS_SEND_BIN="$(find_host_bin dbus-send || true)"

# Percent-encode a local path into a valid file:// URI for org.freedesktop.FileManager1
file_uri() {
  local LC_ALL=C str="$1" out="" i ch
  for (( i = 0; i < ${#str}; i++ )); do
    ch="${str:i:1}"
    case "$ch" in
      [a-zA-Z0-9.~_/-]) out+="$ch" ;;
      *) printf -v ch '%%%02X' "'$ch"; out+="$ch" ;;
    esac
  done
  printf 'file://%s' "$out"
}

# Resolve Windows path -> real Linux path while WINEPREFIX is still set
OPEN_TARGET=""
case "$TARGET" in
  http://*|https://*|mailto:*|file://*)
    OPEN_TARGET="$TARGET"
    ;;
  *)
    UNIX_PATH="$(winepath -u "$TARGET" 2>/dev/null || printf '%s' "$TARGET")"
    if [ -e "$UNIX_PATH" ]; then
      OPEN_TARGET="$(realpath -e "$UNIX_PATH" 2>/dev/null || printf '%s' "$UNIX_PATH")"
    else
      OPEN_TARGET="$UNIX_PATH"
    fi
    ;;
esac

# Build a clean host environment (all -u flags MUST precede VAR=VAL assignments for GNU env)
CLEAN_ENV=(
  -u FONTCONFIG_FILE
  -u WINEPREFIX
  -u WINEARCH
  -u WINEDEBUG
  -u WINE_D3D_CONFIG
  -u WINEDLLOVERRIDES
  -u LIBGL_DRIVERS_PATH
  -u GBM_BACKENDS_PATH
  -u LIBVA_DRIVERS_PATH
  -u __EGL_VENDOR_LIBRARY_FILENAMES
  -u VK_DRIVER_FILES
  -u VK_ICD_FILENAMES
)
if [ -z "${LINE_HOST_LD_LIBRARY_PATH:-}" ]; then
  CLEAN_ENV+=(-u LD_LIBRARY_PATH)
fi
if [ -n "${LINE_HOST_WAYLAND_DISPLAY:-}" ]; then
  CLEAN_ENV+=("WAYLAND_DISPLAY=$LINE_HOST_WAYLAND_DISPLAY")
fi
if [ -n "${LINE_HOST_XDG_SESSION_TYPE:-}" ]; then
  CLEAN_ENV+=("XDG_SESSION_TYPE=$LINE_HOST_XDG_SESSION_TYPE")
fi
if [ -n "${LINE_HOST_LD_LIBRARY_PATH:-}" ]; then
  CLEAN_ENV+=("LD_LIBRARY_PATH=$LINE_HOST_LD_LIBRARY_PATH")
fi

if [[ $SELECT_MODE -eq 1 && -e $OPEN_TARGET && -n $DBUS_SEND_BIN ]]; then
  URI="$(file_uri "$OPEN_TARGET")"
  if env "${CLEAN_ENV[@]}" "$DBUS_SEND_BIN" --session \
    --dest=org.freedesktop.FileManager1 --type=method_call \
    /org/freedesktop/FileManager1 org.freedesktop.FileManager1.ShowItems \
    "array:string:$URI" "string:" >/dev/null 2>&1; then
    exit 0
  fi
  OPEN_TARGET="$(dirname "$OPEN_TARGET")"
fi

if [[ -n $XDG_OPEN_BIN ]]; then
  nohup env "${CLEAN_ENV[@]}" "$XDG_OPEN_BIN" "$OPEN_TARGET" >/dev/null 2>&1 &
fi
