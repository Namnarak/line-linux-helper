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

grep -q 'HELPER_VERSION="0.3.2"' config/manifest.sh || { echo "Missing helper version" >&2; exit 1; }
[[ -f assets/fonts/NotoEmoji-Regular.ttf ]] || { echo "Missing Noto Emoji font asset" >&2; exit 1; }
[[ -f src/line-shadow-fix.c ]] || { echo "Missing shadow-fix source" >&2; exit 1; }
[[ "$(head -n 1 src/line-shadow-fix.c)" == "#define _GNU_SOURCE" ]] || { echo "Shadow-fix source is not plain C" >&2; exit 1; }
grep -Fq 'ROOT/assets' install.sh || { echo "Installer does not copy runtime assets" >&2; exit 1; }
grep -Fq 'ROOT/src' install.sh || { echo "Installer does not copy shadow-fix source" >&2; exit 1; }
grep -Fq 'Wayland session detected; using XWayland XCB backend' src/line-shadow-fix.c || { echo "Shadow fix lacks Wayland/XWayland detection" >&2; exit 1; }
grep -Fq 'Native Wayland surfaces are not accessible through XCB' src/line-shadow-fix.c || { echo "Shadow fix lacks native Wayland limitation notice" >&2; exit 1; }

grep -Fq -- '--no-launch' bin/line-linux || { echo "Missing --no-launch option" >&2; exit 1; }
grep -Fq 'Running post-install health check' bin/line-linux || { echo "Missing post-install health check" >&2; exit 1; }
grep -Fq 'release_operation_lock' bin/line-linux || { echo "Install launch path must release operation lock" >&2; exit 1; }

echo 'Smoke tests passed.'
