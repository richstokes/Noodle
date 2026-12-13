#!/bin/bash
# Points the Homebrew cask at a released version of Noodle.
#
# Usage: scripts/update-cask.sh 0.1.8 [path/to/Noodle.dmg]
#
# Writes Casks/noodle.rb in the tap repo (github.com/richstokes/homebrew-tap) and
# pushes it. Without a DMG path it downloads the release asset to get its checksum.
# release.sh calls this after publishing, so it normally never needs running by hand.
set -euo pipefail

VERSION=${1:?usage: update-cask.sh <version> [dmg]}
DMG=${2:-}
REPO=richstokes/Noodle
TAP=richstokes/homebrew-tap

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

if [[ -z "$DMG" ]]; then
    DMG="$WORK/Noodle.dmg"
    curl -fsSL -o "$DMG" "https://github.com/$REPO/releases/download/v$VERSION/Noodle.dmg"
fi
SHA=$(shasum -a 256 "$DMG" | cut -d' ' -f1)

gh repo clone "$TAP" "$WORK/tap" -- -q
mkdir -p "$WORK/tap/Casks"
cat > "$WORK/tap/Casks/noodle.rb" <<CASK
cask "noodle" do
  version "$VERSION"
  sha256 "$SHA"

  url "https://github.com/$REPO/releases/download/v#{version}/Noodle.dmg"
  name "Noodle"
  desc "Shows the key, tempo and scales for the song playing in Spotify or Apple Music"
  homepage "https://github.com/$REPO"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: :sonoma

  app "Noodle.app"

  zap trash: [
    "~/Library/Application Support/Noodle",
    "~/Library/Preferences/com.richstokes.noodle.plist",
  ]
end
CASK

cd "$WORK/tap"
git add Casks/noodle.rb
if git diff --cached --quiet; then
    echo "Cask already at $VERSION"
else
    git commit -q -m "noodle $VERSION"
    git push -q origin HEAD
    echo "Cask updated to $VERSION ($SHA)"
fi
