#!/bin/bash
# Gets the latest version from GitHub and prepares the Xcode project.
# Usage (in Terminal):  ~/Nameh-git/update.sh
set -e
cd "$(dirname "$0")"

echo "→ Downloading the latest version…"
git pull --ff-only

# Remember the signing team once, so it is not lost when the project is regenerated.
if [ ! -f Config/Local.xcconfig ]; then
  team=$(grep -m1 -oE 'DEVELOPMENT_TEAM = [A-Z0-9]{10}' Nameh.xcodeproj/project.pbxproj 2>/dev/null | awk '{print $3}')
  if [ -n "$team" ]; then
    echo "DEVELOPMENT_TEAM = $team" > Config/Local.xcconfig
    echo "→ Signing team $team saved."
  else
    echo "! No signing team found yet: choose it once in Xcode (Signing & Capabilities › Team), then run this script again."
  fi
fi

# Instant notifications need the Push Notifications entitlement (paid developer account).
if [ "$1" = "--enable-push" ]; then
  touch Config/Local.xcconfig
  grep -q NAMEH_ENTITLEMENTS Config/Local.xcconfig || echo "NAMEH_ENTITLEMENTS = Config/Nameh-Push.entitlements" >> Config/Local.xcconfig
  echo "→ Push notifications enabled."
fi

echo "→ Generating the Xcode project…"
xcodegen generate --quiet

open -a Xcode Nameh.xcodeproj
echo "✓ Done. In Xcode press ▶ (or ⌘R) to run the new version."
