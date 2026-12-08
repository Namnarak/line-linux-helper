#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export PREFIX="$TMP/prefix" CACHE_HOME="$TMP/cache" SIGNING_HOME="$TMP/signing"
mkdir -p "$PREFIX/drive_c/windows/system32" "$PREFIX/drive_c/windows/syswow64" "$CACHE_HOME" "$SIGNING_HOME"
source "$ROOT/config/manifest.sh"
source "$ROOT/lib/common.sh"
source "$ROOT/lib/signing.sh"
OSSLSIGNCODE="$TMP/osslsigncode"
cat > "$OSSLSIGNCODE" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
case "$1" in
  verify)
    file=''
    while (($#)); do
      if [[ $1 == -in ]]; then file=$2; break; fi
      shift
    done
    grep -q SIGNED "$file" && { printf '%s\n' 'Subject: CN=Microsoft Windows' 'Current message digest : abc' 'Calculated message digest : abc'; exit 0; }
    printf '%s\n' 'No signature found' >&2
    exit 1
    ;;
  sign)
    while (($#)); do
      if [[ $1 == -out ]]; then out=$2; fi
      if [[ $1 == -in ]]; then in=$2; fi
      shift
    done
    { cat "$in"; echo SIGNED; } > "$out"
    exit 0
    ;;
esac
MOCK
chmod +x "$OSSLSIGNCODE"
export OSSLSIGNCODE
printf 'unsigned\n' > "$PREFIX/drive_c/windows/syswow64/gdiplus.dll"
printf 'unsigned\n' > "$PREFIX/drive_c/windows/system32/crypt32.dll"
printf 'unsigned\n' > "$PREFIX/drive_c/windows/system32/winhttp.dll"
printf 'unsigned\n' > "$PREFIX/drive_c/windows/system32/version.dll"
printf 'unsigned\n' > "$PREFIX/drive_c/windows/system32/gdiplus.dll"
ensure_osslsigncode() { :; }
generate_compat_certificate() { :; }
log() { :; }
warn() { :; }
info() { :; }
DRY_RUN=0
SIGNING_PROFILE_VERSION=99
sign_wine_dlls
[[ -f "$(signing_marker_path)" ]]
for f in "$PREFIX"/drive_c/windows/system32/*.dll "$PREFIX"/drive_c/windows/syswow64/*.dll; do
  [[ ! -f $f ]] || has_compat_signature "$f"
done
printf 'Signing regression tests passed.\n'
