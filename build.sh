#!/bin/bash
# Builds MultiProid.app into dist/.
#   ./build.sh            build only           -> dist/app.noindex/MultiProid.app
#   ./build.sh --install  build and install    -> /Applications/MultiProid.app
#   ./build.sh --dmg      build and package    -> dist/MultiProid-<version>.dmg
# MultiProid contains no Android code: it drives Google's emulator in ~/Library/Android/sdk.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
VERSION="$(tr -d '[:space:]' < "$HERE/VERSION")"
DIST="$HERE/dist"
APP="$DIST/app.noindex/MultiProid.app"

( cd "$HERE/App" && swift build -c release -j 2 )
BIN="$HERE/App/.build/release/MultiProid"

rm -rf "$APP"
# Spotlight skips folders named *.noindex, so only /Applications/MultiProid.app
# shows up as the app. (A .metadata_never_index file works only for a whole disk.)
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/MultiProid"
# Versions 1.0.0 ("Multiemu"), 1.1.0 ("MultiP-latform") and 1.1.1 to 1.2.1 ("MultiPlatform") update themselves only to an
# app with a file of their own name inside.
for old in Multiemu MultiP-latform MultiPlatform; do ln -s MultiProid "$APP/Contents/MacOS/$old"; done
# The module that puts the phone's name on a running device's Dock icon.
clang -arch arm64 -mmacosx-version-min=14.0 -O2 -fobjc-arc -dynamiclib -framework AppKit \
  -install_name dockicon.dylib "$HERE/App/DockIcon/dockicon.m" -o "$APP/Contents/Resources/dockicon.dylib"
codesign --force -s - "$APP/Contents/Resources/dockicon.dylib" 2>/dev/null
# rootAVD (GPL-3.0, gitlab.com/newbit/rootAVD): used only for "Play Store + Root"
# devices. It runs from a working copy in Application Support, never from the bundle.
mkdir -p "$APP/Contents/Resources/rootAVD"
cp -R "$HERE/rootAVD-src/." "$APP/Contents/Resources/rootAVD/"
# debugfs (e2fsprogs, GPL-2.0; its libraries LGPL/BSD, libintl from gettext LGPL): fits makers'
# systems to the emulator. Taken from Homebrew with every library it loads, each pointed at the copy
# next to it, so people without Homebrew need nothing. A separate program the app runs, not linked in.
E2FS="$(brew --prefix e2fsprogs 2>/dev/null || echo /opt/homebrew/opt/e2fsprogs)"
[ -x "$E2FS/sbin/debugfs" ] || { echo "debugfs missing: brew install e2fsprogs" >&2; exit 1; }
DFS="$APP/Contents/Resources/e2fsprogs"
mkdir -p "$DFS"
cp "$E2FS/sbin/debugfs" "$DFS/debugfs"; chmod u+w "$DFS/debugfs"
todo=("$DFS/debugfs")
while [ ${#todo[@]} -gt 0 ]; do
  f="${todo[0]}"; todo=("${todo[@]:1}")
  for dep in $(otool -L "$f" | tail -n +2 | awk '{print $1}' | grep -E '^/(opt/homebrew|usr/local)/'); do
    name="$(basename "$dep")"
    if [ ! -e "$DFS/$name" ]; then
      cp "$(readlink -f "$dep")" "$DFS/$name"; chmod u+w "$DFS/$name"
      install_name_tool -id "@loader_path/$name" "$DFS/$name" 2>/dev/null
      todo+=("$DFS/$name")
    fi
    install_name_tool -change "$dep" "@loader_path/$name" "$f" 2>/dev/null
  done
done
for f in "$DFS"/*; do codesign --force -s - "$f" 2>/dev/null; done
cat > "$DFS/SOURCE.txt" <<TXT
debugfs and its libraries come from e2fsprogs $(basename "$(readlink -f "$E2FS")") (GPL-2.0, libraries LGPL-2.0/BSD)
and gettext's libintl (LGPL-2.1), unchanged, as built by Homebrew.
Sources: https://e2fsprogs.sourceforge.net  https://www.gnu.org/software/gettext/
TXT
cat > "$APP/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>MultiProid</string>
  <key>CFBundleDisplayName</key><string>MultiProid</string>
  <key>CFBundleIdentifier</key><string>com.multiproid.app</string>
  <key>CFBundleExecutable</key><string>MultiProid</string>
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
cp "$HERE/systems.json" "$HERE/makers.json" "$APP/Contents/Resources/"
cp "$HERE/assets/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
codesign --force --deep -s - "$APP" >/dev/null
# ...and the copy does not count as an app to open files or searches with.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$APP" 2>/dev/null || true
echo "Built: $APP ($VERSION)"

if [ "${1:-}" = "--install" ]; then
  # The previous copy goes to the Trash (recoverable), never rm.
  for old in "/Applications/MultiProid.app" "/Applications/MultiPlatform.app" "/Applications/MultiP-latform.app" "/Applications/Multiemu.app" "/Applications/Android.app"; do
    [ -d "$old" ] && osascript -e "tell application \"Finder\" to delete POSIX file \"$old\"" >/dev/null
  done
  ditto "$APP" "/Applications/MultiProid.app"
  echo "Installed: /Applications/MultiProid.app"
fi

if [ "${1:-}" = "--dmg" ]; then
  STAGE="$(mktemp -d)"
  ditto "$APP" "$STAGE/MultiProid.app"
  ln -s /Applications "$STAGE/Applications"
  # ...and they look for the app under that name; hidden from everyone else.
  for old in Multiemu MultiP-latform MultiPlatform; do ln -s MultiProid.app "$STAGE/$old.app"; done
  DMG="$DIST/MultiProid-$VERSION.dmg"
  rm -f "$DMG"
  hdiutil create -volname "MultiProid $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$STAGE.rw.dmg" >/dev/null
  mkdir "$STAGE.mnt" && hdiutil attach -nobrowse -mountpoint "$STAGE.mnt" "$STAGE.rw.dmg" >/dev/null 2>&1
  chflags -h hidden "$STAGE.mnt/Multiemu.app" "$STAGE.mnt/MultiP-latform.app" "$STAGE.mnt/MultiPlatform.app"    # hdiutil does not copy the flag itself
  hdiutil detach "$STAGE.mnt" >/dev/null 2>&1
  hdiutil convert "$STAGE.rw.dmg" -format UDZO -ov -o "$DMG" >/dev/null 2>&1
  rm -f "$STAGE.rw.dmg"; rmdir "$STAGE.mnt"
  rm -rf "$STAGE"
  echo "DMG: $DMG"
fi
