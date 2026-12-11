#!/usr/bin/env bash
# Configure Wine DPI for the isolated line-linux-helper prefix.
set -euo pipefail

DATA_DIR="${LINE_HELPER_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/line-linux-helper}"
PREFIX="${LINE_WINEPREFIX:-$DATA_DIR/prefix}"
KEY='HKCU\Control Panel\Desktop'

usage() {
    cat <<'HELP'
Usage: fix-scale.sh [FACTOR|PERCENT|--status|--reset]
  fix-scale.sh          Set 125% (default)
  fix-scale.sh 1.25     Set 125% (120 DPI)
  fix-scale.sh 150%     Set 150% (144 DPI)
  fix-scale.sh --status Show current DPI and scale
  fix-scale.sh --reset  Restore 100% (96 DPI)

Close LINE completely, including the system tray, before changing DPI.
Optional environment overrides: LINE_HELPER_DATA_DIR, LINE_WINEPREFIX,
LINE_WINE_BIN (path to the helper's Wine executable).
HELP
}
die() { printf 'Error: %s\n' "$*" >&2; exit 1; }
[[ $# -le 1 ]] || { usage >&2; exit 2; }
arg=${1:-1.25}
case "$arg" in
    -h|--help) usage; exit 0 ;;
    --status) ;;
    --reset) dpi=96 ;;
    *)
        [[ "$arg" =~ ^[0-9]+([.][0-9]+)?%?$ ]] || { usage >&2; exit 2; }
        dpi=$(LC_ALL=C awk -v x="$arg" 'BEGIN {
            if (x ~ /%$/) { sub(/%$/, "", x); x /= 100 }
            if (x < 0.75 || x > 3) exit 1;
            printf "%d", int(96*x+0.5)
        }') || die 'Scale must be between 0.75 and 3 (75% to 300%).'
        ;;
esac
[[ $EUID -ne 0 ]] || die 'Run as your desktop user, not root.'
[[ -f "$PREFIX/system.reg" && -f "$PREFIX/user.reg" ]] || die "Wine prefix not found: $PREFIX"
WINE=${LINE_WINE_BIN:-}
if [[ -z "$WINE" ]]; then
    candidates=()
    while IFS= read -r -d '' candidate; do
        [[ -f "$candidate" && -x "$candidate" ]] && candidates+=("$candidate")
    done < <(find "$DATA_DIR" -path "$PREFIX" -prune -o -path '*/bin/wine' -print0)
    case ${#candidates[@]} in
        0) die 'Helper Wine executable not found. Set LINE_WINE_BIN explicitly.' ;;
        1) WINE=${candidates[0]} ;;
        *) printf 'Multiple Wine runners found:\n' >&2; printf '  %s\n' "${candidates[@]}" >&2; die 'Set LINE_WINE_BIN to the active helper runner.' ;;
    esac
fi
[[ -f "$WINE" && -x "$WINE" ]] || die "Invalid Wine executable: $WINE"
# Wine records every font a start loads in the prefix, so use LINE's reduced font set.
fontconfig=${LINE_FONTCONFIG_FILE:-$DATA_DIR/fontconfig-no-noto-color-emoji.conf}
if [[ -r "$fontconfig" ]]; then
    export FONTCONFIG_FILE="$fontconfig"
elif [[ -n ${LINE_FONTCONFIG_FILE:-} ]]; then
    die "LINE_FONTCONFIG_FILE is not readable: $LINE_FONTCONFIG_FILE"
fi
wine_reg() { WINEPREFIX="$PREFIX" WINEDEBUG=-all "$WINE" reg "$@"; }
show_scale() {
    LC_ALL=C awk -v dpi="$1" 'BEGIN {printf "DPI: %d | Scale: %.2f%% (%.4gx)\n", dpi, dpi/96*100, dpi/96}'
}
if [[ "$arg" == --status ]]; then
    result=$(wine_reg query "$KEY" /v LogPixels) || die 'Cannot query LogPixels (missing value or registry error).'
    raw=$(printf '%s\n' "$result" | tr -d '\r' | awk '$1=="LogPixels" && $2=="REG_DWORD" {print $3; exit}')
    [[ "$raw" =~ ^0[xX][0-9a-fA-F]+$ ]] || die 'Unexpected LogPixels registry output.'
    show_scale "$((raw))"
    exit 0
fi
printf 'Prefix: %s\n' "$PREFIX"
wine_reg add "$KEY" /v LogPixels /t REG_DWORD /d "$dpi" /f
show_scale "$dpi"
printf 'Done. Restart LINE completely to apply the change.\n'
