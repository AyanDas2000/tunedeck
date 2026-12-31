#!/bin/zsh
# Builds build.noindex/Tunedeck.app; "./build.sh install" also puts it in Applications,
# "./build.sh release" also makes a DMG and a zip in dist/. Needs Rust and Xcode's Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"
export PATH="$HOME/.cargo/bin:$PATH" MACOSX_DEPLOYMENT_TARGET=14.4
APP=build.noindex/Tunedeck.app # Spotlight skips .noindex folders, so the app drawer shows one Tunedeck
mkdir -p "$APP/Contents/MacOS"
# Keeps your home folder path out of the app.
export RUSTFLAGS="--remap-path-prefix=$HOME=~"
cargo build --release --quiet --manifest-path core/Cargo.toml
swiftc -O -parse-as-library -swift-version 5 -target arm64-apple-macos14.4 \
  -import-objc-header mac/core.h mac/*.swift core/target/release/libtunedeck_core.a \
  -framework IOBluetooth -framework CoreAudio -o "$APP/Contents/MacOS/Tunedeck"
strip -S "$APP/Contents/MacOS/Tunedeck" # debug notes hold the build folder's path
mkdir -p "$APP/Contents/Resources"
rm -f "$APP/Contents/Resources/"*.icns
cp mac/icon/AppIcon.icns "$APP/Contents/Resources/Tunedeck.icns" # a new name with a new drawing, or macOS keeps showing the old one
cp mac/Info.plist "$APP/Contents/Info.plist"
# A stable identity keeps macOS's permissions across rebuilds; ad-hoc signing makes every build look like a new app.
IDENTITY="${SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]] && security find-identity -p codesigning 2>/dev/null | grep -q '"TrackEdge Signing"'; then IDENTITY="TrackEdge Signing"; fi
codesign --force --sign "${IDENTITY:--}" "$APP"
echo "Built $APP (signed: ${IDENTITY:-ad-hoc})"
if [[ "${1:-}" == release ]]; then
  VERSION="$(plutil -extract CFBundleShortVersionString raw mac/Info.plist)" STAGE=build.noindex/dmg
  mkdir -p dist
  ditto -c -k --keepParent "$APP" "dist/Tunedeck-$VERSION.zip"
  rm -rf "$STAGE" && mkdir -p "$STAGE"
  ditto "$APP" "$STAGE/Tunedeck.app" && ln -s /Applications "$STAGE/Applications"
  hdiutil create -volname "Tunedeck $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "dist/Tunedeck-$VERSION.dmg" >/dev/null
  rm -rf "$STAGE"
  cp "dist/Tunedeck-$VERSION.dmg" dist/Tunedeck.dmg; cp "dist/Tunedeck-$VERSION.zip" dist/Tunedeck.zip # names that never change
  echo "Packed dist/Tunedeck-$VERSION"
fi
if [[ "${1:-}" == install ]]; then
  TO=/Applications/Tunedeck.app
  if [[ -e "$TO" && "$(defaults read "$TO/Contents/Info" CFBundleIdentifier)" != io.github.ayandas2000.tunedeck ]]; then
    echo "$TO is a different app; left alone" >&2; exit 1
  fi
  mkdir -p "$TO" && rsync -a --delete "$APP/" "$TO/"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$TO"
  echo "Installed $TO"
fi
