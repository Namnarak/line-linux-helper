#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/home" "$TMP/bin"
cat > "$TMP/xdg-open" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$LINE_TEST_OPEN_LOG"
MOCK
# Keep the host's Wine out of the test: it would set up a prefix in the temporary HOME and can hang.
# shellcheck disable=SC2016 # $2 belongs to the mock
printf '#!/bin/sh\nprintf "%%s\\n" "$2"\n' > "$TMP/bin/winepath"
chmod +x "$TMP/xdg-open" "$TMP/bin/winepath"
export HOME="$TMP/home"
export LINE_TEST_OPEN_LOG="$TMP/open.log"
export LINE_HOST_XDG_OPEN_BIN="$TMP/xdg-open"
export PATH="$TMP/bin:/usr/bin:/bin"

# No arguments represent Explorer's "open file manager" action.
"$ROOT/bin/line-xdg-open.sh" >/dev/null 2>&1
for _ in {1..30}; do [[ -s $LINE_TEST_OPEN_LOG ]] && break; sleep 0.05; done
[[ -s $LINE_TEST_OPEN_LOG ]]
[[ $(cat "$LINE_TEST_OPEN_LOG") == "$HOME" ]]

# A normal path is still forwarded unchanged to the host file manager.
: > "$LINE_TEST_OPEN_LOG"
mkdir -p "$HOME/Documents"
"$ROOT/bin/line-xdg-open.sh" "$HOME/Documents" >/dev/null 2>&1
for _ in {1..30}; do [[ -s $LINE_TEST_OPEN_LOG ]] && break; sleep 0.05; done
[[ $(cat "$LINE_TEST_OPEN_LOG") == "$HOME/Documents" ]]

echo 'Native file-manager opener tests passed.'
