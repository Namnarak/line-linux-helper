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

if command -v shellcheck >/dev/null 2>&1; then
  shellcheck -x install.sh uninstall.sh bootstrap.sh bin/line-linux lib/*.sh tests/*.sh
else
  echo 'INFO: shellcheck not installed; syntax/no-binary checks still passed.'
fi

echo 'Smoke tests passed.'

grep -q 'HELPER_VERSION="0.3.1"' config/manifest.sh || { echo "Missing helper version" >&2; exit 1; }
[[ -f assets/fonts/NotoEmoji-Regular.ttf ]] || { echo "Missing Noto Emoji font asset" >&2; exit 1; }
[[ -f src/line-shadow-fix.c ]] || { echo "Missing shadow-fix source" >&2; exit 1; }
grep -q '^#define _GNU_SOURCE
grep -Fq 'ROOT/assets' install.sh || { echo "Installer does not copy runtime assets" >&2; exit 1; }
grep -Fq 'ROOT/src' install.sh || { echo "Installer does not copy shadow-fix source" >&2; exit 1; }
 src/line-shadow-fix.c || { echo "Shadow-fix source is not plain C" >&2; exit 1; }
grep -Fq 'ROOT/assets' install.sh || { echo "Installer does not copy runtime assets" >&2; exit 1; }
grep -Fq 'ROOT/src' install.sh || { echo "Installer does not copy shadow-fix source" >&2; exit 1; }
