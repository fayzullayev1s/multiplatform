#!/bin/bash
# Builds MultiP-latform.app into dist/.
#   ./build.sh            build only           -> dist/MultiP-latform.app
#   ./build.sh --install  build and install    -> /Applications/MultiP-latform.app
#   ./build.sh --dmg      build and package    -> dist/MultiP-latform-<version>.dmg
# MultiP-latform contains no Android code: it drives Google's emulator in ~/Library/Android/sdk.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
VERSION="$(tr -d '[:space:]' < "$HERE/VERSION")"
DIST="$HERE/dist"
APP="$DIST/MultiP-latform.app"

( cd "$HERE/App" && swift build -c release -j 2 )
BIN="$HERE/App/.build/release/MultiP-latform"

rm -rf "$APP"
# dist/ holds a build copy; keep it out of Spotlight/Launchpad so only
# /Applications/MultiP-latform.app shows up as the app.
mkdir -p "$DIST" && touch "$DIST/.metadata_never_index"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/MultiP-latform"
# Version 1.0.0 (then "Multiemu") updates itself only to an app with this file inside.
ln -s MultiP-latform "$APP/Contents/MacOS/Multiemu"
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
  <key>CFBundleName</key><string>MultiP-latform</string>
  <key>CFBundleDisplayName</key><string>MultiP-latform</string>
  <key>CFBundleIdentifier</key><string>com.multiplatform.app</string>
  <key>CFBundleExecutable</key><string>MultiP-latform</string>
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
  for old in "/Applications/MultiP-latform.app" "/Applications/Multiemu.app" "/Applications/Android.app"; do
    [ -d "$old" ] && osascript -e "tell application \"Finder\" to delete POSIX file \"$old\"" >/dev/null
  done
  ditto "$APP" "/Applications/MultiP-latform.app"
  echo "Installed: /Applications/MultiP-latform.app"
fi

if [ "${1:-}" = "--dmg" ]; then
  STAGE="$(mktemp -d)"
  ditto "$APP" "$STAGE/MultiP-latform.app"
  ln -s /Applications "$STAGE/Applications"
  # ...and looks for it under the old name; hidden from everyone else.
  ln -s MultiP-latform.app "$STAGE/Multiemu.app"
  DMG="$DIST/MultiP-latform-$VERSION.dmg"
  rm -f "$DMG"
  hdiutil create -volname "MultiP-latform $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$STAGE.rw.dmg" >/dev/null
  mkdir "$STAGE.mnt" && hdiutil attach -nobrowse -mountpoint "$STAGE.mnt" "$STAGE.rw.dmg" >/dev/null 2>&1
  chflags -h hidden "$STAGE.mnt/Multiemu.app"    # hdiutil does not copy the flag itself
  hdiutil detach "$STAGE.mnt" >/dev/null 2>&1
  hdiutil convert "$STAGE.rw.dmg" -format UDZO -ov -o "$DMG" >/dev/null 2>&1
  rm -f "$STAGE.rw.dmg"; rmdir "$STAGE.mnt"
  rm -rf "$STAGE"
  echo "DMG: $DMG"
fi
