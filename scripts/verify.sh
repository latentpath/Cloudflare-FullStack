#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
scope="${1:-all}"
if [[ $# -gt 1 || ! "$scope" =~ ^(all|worker|flutter)$ ]]; then
  echo "Usage: bash scripts/verify.sh [all|worker|flutter]" >&2
  exit 2
fi

if [[ "$scope" == all || "$scope" == worker ]]; then
  echo '==> Worker: type checks and isolated integration tests'
  (
    cd "$root/worker"
    test -x node_modules/.bin/tsc || { echo 'Run npm ci in worker/ first.' >&2; exit 1; }
    ./node_modules/.bin/tsc --noEmit
    ./node_modules/.bin/tsc -p test/tsconfig.json --noEmit
    npm test -- --run
  )
fi

if [[ "$scope" == all || "$scope" == flutter ]]; then
  echo '==> Flutter: localization, format, analysis and tests'
  (
    cd "$root/apps/flutter"
    flutter gen-l10n
    python3 tool/check_translations.py
    dart format --output=none --set-exit-if-changed lib test
    flutter analyze
    flutter test
  )
fi

echo "==> Passed: $scope (device and deployed-service checks are not included)"
