#!/bin/bash
# Builds build/Reaper.app with SwiftPM, so a Mac with only the Command Line Tools can build it.
# --install replaces /Applications/Reaper.app with the build and opens it.
# A local build is ad-hoc signed and has no update feed, so it never replaces itself with a release.
set -euo pipefail
INSTALL=false
for argument in "$@"; do
  case "$argument" in
    --install) INSTALL=true ;;
    *) echo "Unknown option: $argument" >&2; exit 1 ;;
  esac
done
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
# KeyboardShortcuts declares SwiftUI #Preview blocks, whose macro plugin ships only with Xcode.
# Build an edited copy of the resolved version without them, in the ignored Packages/ directory.
swift package resolve --disable-keychain --disable-netrc
swift package unedit --force KeyboardShortcuts 2>/dev/null || true
swift package edit KeyboardShortcuts
perl -0pi -e 's/^#Preview \{.*?^\}\n//gms' Packages/KeyboardShortcuts/Sources/KeyboardShortcuts/*.swift
swift build -c release --disable-keychain --disable-netrc
APP="$ROOT/build/Reaper.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Frameworks" "$APP/Contents/Resources"
cp .build/release/Reaper "$APP/Contents/MacOS/Reaper"
ditto .build/release/Sparkle.framework "$APP/Contents/Frameworks/Sparkle.framework"
ditto .build/release/KeyboardShortcuts_KeyboardShortcuts.bundle "$APP/Contents/Resources/KeyboardShortcuts_KeyboardShortcuts.bundle"

ICONS="$ROOT/Reaper/Assets.xcassets/AppIcon.appiconset"
ICONSET="$ROOT/.build/AppIcon.iconset"
rm -rf "$ICONSET"; mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  cp "$ICONS/icon_${size}.png" "$ICONSET/icon_${size}x${size}.png"
  cp "$ICONS/icon_$((size * 2)).png" "$ICONSET/icon_${size}x${size}@2x.png"
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

PLIST="$APP/Contents/Info.plist"
cp Reaper/Info.plist "$PLIST"
for key in SUFeedURL SUPublicEDKey SUEnableAutomaticChecks SUScheduledCheckInterval; do
  /usr/libexec/PlistBuddy -c "Delete :$key" "$PLIST"
done
/usr/libexec/PlistBuddy \
  -c "Set :CFBundleDevelopmentRegion en" \
  -c "Set :CFBundleExecutable Reaper" \
  -c "Set :CFBundleIdentifier com.reaper.app" \
  -c "Set :CFBundleShortVersionString $(cat VERSION)" \
  -c "Set :CFBundleVersion $(date +%Y%m%d.%H%M%S)" \
  -c "Add :CFBundleIconFile string AppIcon" \
  -c "Add :LSMinimumSystemVersion string 14.0" \
  "$PLIST"
codesign --force --deep --sign - --entitlements Reaper/Reaper.entitlements "$APP"
echo "Built $APP"

if [[ "$INSTALL" == true ]]; then
  pkill -x Reaper && sleep 1 || true
  rm -rf /Applications/Reaper.app
  ditto "$APP" /Applications/Reaper.app
  open /Applications/Reaper.app
  echo "Installed /Applications/Reaper.app"
fi
