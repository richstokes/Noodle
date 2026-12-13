#!/bin/bash
# Builds Noodle.app in ./dist, quits any running copy and launches the new one.
# For a signed, notarized DMG on GitHub Releases use scripts/release.sh instead.
set -euo pipefail
cd "$(dirname "$0")"

# Quit the running copy (if any) before replacing the bundle.
if pkill -x Noodle; then
    while pgrep -x Noodle >/dev/null; do sleep 0.2; done
fi

scripts/make-app.sh 0.0.0-dev "$(git rev-list --count HEAD 2>/dev/null || echo 0)"
codesign --force --sign - dist/Noodle.app
open -n dist/Noodle.app
