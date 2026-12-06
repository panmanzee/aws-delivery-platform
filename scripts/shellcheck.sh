#!/usr/bin/env bash
# Lint every script with ShellCheck and require `set -euo pipefail` in each one.
set -euo pipefail
cd "$(dirname "$0")/.."
for f in scripts/*.sh; do
  grep -q '^set -euo pipefail' "$f" || { echo "$f: missing 'set -euo pipefail'" >&2; exit 1; }
done
if command -v shellcheck >/dev/null; then
  shellcheck scripts/*.sh
else
  docker run --rm -v "$PWD:/mnt" -w /mnt koalaman/shellcheck:v0.10.0 scripts/*.sh
fi
echo "shellcheck: ok"
