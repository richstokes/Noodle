#!/bin/bash
# Builds Noodle.app in ./dist, quits any running copy and launches the new one.
# For a signed, notarized DMG on GitHub Releases use scripts/release.sh instead.
set -euo pipefail
cd "$(dirname "$0")"

# Quit the running copy (if any) before replacing the bundle.
if pkill -x Noodle; then
    while pgrep -x Noodle >/dev/null; do sleep 0.2; done
fi

# Dev builds show the last release they were built on top of, e.g. 0.1.9-dev.
LAST=$(git describe --tags --abbrev=0 --match 'v*' 2>/dev/null || echo v0.0.0)
scripts/make-app.sh "${LAST#v}-dev" "$(git rev-list --count HEAD 2>/dev/null || echo 0)"
codesign --force --sign - dist/Noodle.app
open -n dist/Noodle.app
