#!/bin/sh
# check.sh — runs exactly what CI runs: build, test, and regenerate fixtures.
#
# Usage:
#   scripts/check.sh          full check (build + test + regenerate fixtures)
#   scripts/check.sh --quick  quick mode (build + test, skip fixture regen)

set -eu

cd "$(dirname "$0")/.."

QUICK=0
for arg in "$@"; do
  case "$arg" in
    --quick) QUICK=1 ;;
  esac
done

echo "== swift build =="
swift build

echo "== swift test =="
python3 scripts/run-bounded.py "${TEST_TIMEOUT:-600}" swift test

if [ "$QUICK" -eq 0 ]; then
  echo "== regenerate fixtures =="
  # The fixtures are generated locally with pypng (CI doesn't install
  # packages); this step keeps the committed expected.json in sync with the
  # vendored PngSuite. It is a no-op when pypng is absent, so the check still
  # passes on a machine without it; CI checks the committed fixtures directly.
  if python3 -c "import png" 2>/dev/null; then
    python3 scripts/make-fixtures.py --check
  else
    echo "pypng not installed; skipping fixture regeneration (CI checks the committed fixtures)"
  fi
fi

echo "== check.sh: OK =="