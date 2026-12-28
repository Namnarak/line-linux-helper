#!/usr/bin/env bash
# Ported from Premkub06/line-desktop-nix (MIT License).
set -euo pipefail

MODE="${1:-open}"
OUT_WIN="${2:-}"
TITLE="${3:-}"
WIN_FOLDER="${4:-}"
DEFAULT_NAME="${5:-}"
DEFAULT_EXT="${6:-}"
RAW_FILTERS="${7:-}"

[ -n "$OUT_WIN" ] || exit 1
OUT_UNIX="$(winepath -u "$OUT_WIN" 2>/dev/null | tr -d '\r' || printf '%s' "$OUT_WIN")"
DONE_UNIX="${OUT_UNIX}.done"
RUNNING_UNIX="${OUT_UNIX}.running"
: > "$OUT_UNIX"
: > "$RUNNING_UNIX"
trap 'rm -f "$RUNNING_UNIX" "${OUT_UNIX}.tmp"; : > "$DONE_UNIX"' EXIT INT TERM HUP

# Resolve initial Linux directory
START_DIR="$HOME"
if [ -n "$WIN_FOLDER" ]; then
  cand="$(winepath -u "$WIN_FOLDER" 2>/dev/null | tr -d '\r' || true)"
  if [ -n "$cand" ] && [ -d "$cand" ]; then
    START_DIR="$(realpath -e "$cand" 2>/dev/null || printf '%s' "$cand")"
  fi
elif [ -d "$HOME/Downloads" ]; then
  START_DIR="$HOME/Downloads"
fi

if [ -z "$TITLE" ]; then
  case "$MODE" in
    save) TITLE="Save File" ;;
    folder) TITLE="Select Folder" ;;
    *) TITLE="Open File" ;;
  esac
fi

find_host_bin() {
  local bin="$1" candidate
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

# Clean host environment so KDE/GNOME dialogs run natively on Wayland/host theme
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

# Build kdialog and zenity filter specs from newline-delimited "Name|*.jpg;*.png"
KDIALOG_FILTER=""
ZENITY_FILTERS=()
if [ -n "$RAW_FILTERS" ]; then
  while IFS='|' read -r fname fspec; do
    [ -n "$fspec" ] || continue
    fname="${fname:-Files}"
    # Strip trailing "(...)" from Windows filter name to avoid double parens
    clean_name="${fname%% (*}"
    globs="${fspec//;/ }"
    globs="${globs//\*.\*/\*}"
    if [ -n "$KDIALOG_FILTER" ]; then
      KDIALOG_FILTER+=";;"
    fi
    KDIALOG_FILTER+="${clean_name} (${globs})"
    ZENITY_FILTERS+=("--file-filter=${clean_name} | ${globs}")
  done <<< "$RAW_FILTERS"
fi

SAVE_TARGET="$START_DIR"
if [ -n "$DEFAULT_NAME" ]; then
  SAVE_TARGET="${START_DIR%/}/${DEFAULT_NAME}"
fi

SELECTED=""
PORTAL_OK=0
PORTAL_BIN="${LINE_PORTAL_FILE_DIALOG:-}"
if [[ -z $PORTAL_BIN ]]; then
  SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
  PORTAL_BIN="$(dirname "$SCRIPT_DIR")/../line-portal-file-dialog"
fi
if [[ -x $PORTAL_BIN ]] && SELECTED="$(env "${CLEAN_ENV[@]}" "$PORTAL_BIN" "$MODE" "$TITLE" "$START_DIR" "$DEFAULT_NAME" "$RAW_FILTERS" 2>/dev/null)"; then
  PORTAL_OK=1
fi

if [ "$PORTAL_OK" -eq 0 ]; then
  USE_KDIALOG=0
  case "${XDG_CURRENT_DESKTOP:-}" in
    *KDE*|*kde*|*Plasma*|*plasma*) USE_KDIALOG=1 ;;
  esac
  KDIALOG_BIN="$(find_host_bin kdialog || true)"
  ZENITY_BIN="$(find_host_bin zenity || true)"

  if [[ $USE_KDIALOG -eq 1 && -n $KDIALOG_BIN ]]; then
    case "$MODE" in
      open)
        if [ -n "$KDIALOG_FILTER" ]; then
          SELECTED="$(env "${CLEAN_ENV[@]}" "$KDIALOG_BIN" --title "$TITLE" --getopenfilename "$START_DIR" "$KDIALOG_FILTER" 2>/dev/null || true)"
        else
          SELECTED="$(env "${CLEAN_ENV[@]}" "$KDIALOG_BIN" --title "$TITLE" --getopenfilename "$START_DIR" 2>/dev/null || true)"
        fi
        ;;
      open-multi)
        if [ -n "$KDIALOG_FILTER" ]; then
          SELECTED="$(env "${CLEAN_ENV[@]}" "$KDIALOG_BIN" --title "$TITLE" --multiple --separate-output --getopenfilename "$START_DIR" "$KDIALOG_FILTER" 2>/dev/null || true)"
        else
          SELECTED="$(env "${CLEAN_ENV[@]}" "$KDIALOG_BIN" --title "$TITLE" --multiple --separate-output --getopenfilename "$START_DIR" 2>/dev/null || true)"
        fi
        ;;
      folder)
        SELECTED="$(env "${CLEAN_ENV[@]}" "$KDIALOG_BIN" --title "$TITLE" --getexistingdirectory "$START_DIR" 2>/dev/null || true)"
        ;;
      save)
        if [ -n "$KDIALOG_FILTER" ]; then
          SELECTED="$(env "${CLEAN_ENV[@]}" "$KDIALOG_BIN" --title "$TITLE" --getsavefilename "$SAVE_TARGET" "$KDIALOG_FILTER" 2>/dev/null || true)"
        else
          SELECTED="$(env "${CLEAN_ENV[@]}" "$KDIALOG_BIN" --title "$TITLE" --getsavefilename "$SAVE_TARGET" 2>/dev/null || true)"
        fi
        ;;
    esac
  elif [[ -n $ZENITY_BIN ]]; then
    case "$MODE" in
      open)
        SELECTED="$(env "${CLEAN_ENV[@]}" "$ZENITY_BIN" --file-selection --title="$TITLE" --filename="${START_DIR%/}/" "${ZENITY_FILTERS[@]}" 2>/dev/null || true)"
        ;;
      open-multi)
        SELECTED="$(env "${CLEAN_ENV[@]}" "$ZENITY_BIN" --file-selection --multiple --separator=$'\n' --title="$TITLE" --filename="${START_DIR%/}/" "${ZENITY_FILTERS[@]}" 2>/dev/null || true)"
        ;;
      folder)
        SELECTED="$(env "${CLEAN_ENV[@]}" "$ZENITY_BIN" --file-selection --directory --title="$TITLE" --filename="${START_DIR%/}/" 2>/dev/null || true)"
        ;;
      save)
        SELECTED="$(env "${CLEAN_ENV[@]}" "$ZENITY_BIN" --file-selection --save --confirm-overwrite --title="$TITLE" --filename="$SAVE_TARGET" "${ZENITY_FILTERS[@]}" 2>/dev/null || true)"
        ;;
    esac
  fi
fi

[ -n "$SELECTED" ] || exit 0

TMP_OUT="${OUT_UNIX}.tmp"
: > "$TMP_OUT"
while IFS= read -r unix_path; do
  [ -n "$unix_path" ] || continue
  if [ "$MODE" = "save" ] && [ -n "$DEFAULT_EXT" ]; then
    base="$(basename "$unix_path")"
    if [[ "$base" != *.* ]]; then
      unix_path="${unix_path}.${DEFAULT_EXT#.}"
    fi
  fi
  win_path="$(winepath -w "$unix_path" 2>/dev/null | tr -d '\r' || true)"
  if [ -n "$win_path" ]; then
    printf '%s\n' "$win_path" >> "$TMP_OUT"
  fi
done <<< "$SELECTED"
mv -f "$TMP_OUT" "$OUT_UNIX"
