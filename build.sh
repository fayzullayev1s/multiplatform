#!/bin/bash
# Builds MultiPlatform.app into dist/.
#   ./build.sh            build only           -> dist/MultiPlatform.app
#   ./build.sh --install  build and install    -> /Applications/MultiPlatform.app
#   ./build.sh --dmg      build and package    -> dist/MultiPlatform-<version>.dmg
# MultiPlatform contains no Android code: it drives Google's emulator in ~/Library/Android/sdk.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
VERSION="$(tr -d '[:space:]' < "$HERE/VERSION")"
DIST="$HERE/dist"
APP="$DIST/MultiPlatform.app"

( cd "$HERE/App" && swift build -c release -j 2 )
BIN="$HERE/App/.build/release/MultiPlatform"

rm -rf "$APP"
# dist/ holds a build copy; keep it out of Spotlight/Launchpad so only
# /Applications/MultiPlatform.app shows up as the app.
mkdir -p "$DIST" && touch "$DIST/.metadata_never_index"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/MultiPlatform"
# Versions 1.0.0 ("Multiemu") and 1.1.0 ("MultiP-latform") update themselves only to an
# app with a file of their own name inside.
for old in Multiemu MultiP-latform; do ln -s MultiPlatform "$APP/Contents/MacOS/$old"; done
# The module that puts the phone's name on a running device's Dock icon.
clang -arch arm64 -mmacosx-version-min=14.0 -O2 -fobjc-arc -dynamiclib -framework AppKit \
  -install_name dockicon.dylib "$HERE/App/DockIcon/dockicon.m" -o "$APP/Contents/Resources/dockicon.dylib"
codesign --force -s - "$APP/Contents/Resources/dockicon.dylib" 2>/dev/null
# rootAVD (GPL-3.0, gitlab.com/newbit/rootAVD): used only for "Play Store + Root"
# devices. It runs from a working copy in Application Support, never from the bundle.
mkdir -p "$APP/Contents/Resources/rootAVD"
cp -R "$HERE/rootAVD-src/." "$APP/Contents/Resources/rootAVD/"
cat > "$APP/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>MultiPlatform</string>
  <key>CFBundleDisplayName</key><string>MultiPlatform</string>
  <key>CFBundleIdentifier</key><string>com.multiplatform.app</string>
  <key>CFBundleExecutable</key><string>MultiPlatform</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSArchitecturePriority</key><array><string>arm64</string></array>
  <key>NSHighResolutionCapable</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
</dict></plist>
PL
cp "$HERE/systems.json" "$APP/Contents/Resources/systems.json"
cp "$HERE/assets/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
codesign --force --deep -s - "$APP" >/dev/null
echo "Built: $APP ($VERSION)"

if [ "${1:-}" = "--install" ]; then
  # The previous copy goes to the Trash (recoverable), never rm.
  for old in "/Applications/MultiPlatform.app" "/Applications/MultiP-latform.app" "/Applications/Multiemu.app" "/Applications/Android.app"; do
    [ -d "$old" ] && osascript -e "tell application \"Finder\" to delete POSIX file \"$old\"" >/dev/null
  done
  ditto "$APP" "/Applications/MultiPlatform.app"
  echo "Installed: /Applications/MultiPlatform.app"
fi

if [ "${1:-}" = "--dmg" ]; then
  STAGE="$(mktemp -d)"
  ditto "$APP" "$STAGE/MultiPlatform.app"
  ln -s /Applications "$STAGE/Applications"
  # ...and they look for the app under that name; hidden from everyone else.
  for old in Multiemu MultiP-latform; do ln -s MultiPlatform.app "$STAGE/$old.app"; done
  DMG="$DIST/MultiPlatform-$VERSION.dmg"
  rm -f "$DMG"
  hdiutil create -volname "MultiPlatform $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$STAGE.rw.dmg" >/dev/null
  mkdir "$STAGE.mnt" && hdiutil attach -nobrowse -mountpoint "$STAGE.mnt" "$STAGE.rw.dmg" >/dev/null 2>&1
  chflags -h hidden "$STAGE.mnt/Multiemu.app" "$STAGE.mnt/MultiP-latform.app"    # hdiutil does not copy the flag itself
  hdiutil detach "$STAGE.mnt" >/dev/null 2>&1
  hdiutil convert "$STAGE.rw.dmg" -format UDZO -ov -o "$DMG" >/dev/null 2>&1
  rm -f "$STAGE.rw.dmg"; rmdir "$STAGE.mnt"
  rm -rf "$STAGE"
  echo "DMG: $DMG"
fi
