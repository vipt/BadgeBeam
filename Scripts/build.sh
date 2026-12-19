#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
swift build -c release --product BadgeBeam
bin="$(swift build -c release --show-bin-path)"
out="${OUTPUT_DIR:-$PWD/build}"
mkdir -p "$out"
dest="$out/BadgeBeam.app"
stage="$(mktemp -d "$out/.badgebeam.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$stage/BadgeBeam.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/ja.lproj" "$stage/BadgeBeam.iconset"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/InfoPlist-ja.strings "$app/Contents/Resources/ja.lproj/InfoPlist.strings"
cp "$bin/BadgeBeam" "$app/Contents/MacOS/BadgeBeam"
strip -x "$app/Contents/MacOS/BadgeBeam"
xcrun swift Scripts/Icon.swift "$stage/BadgeBeam.iconset"
iconutil -c icns "$stage/BadgeBeam.iconset" -o "$app/Contents/Resources/BadgeBeam.icns"
/usr/bin/xattr -cr "$app"
codesign --force --sign "${SIGN_IDENTITY:--}" --options runtime --timestamp=none "$app"
codesign --verify --strict "$app"
if [[ -e "$dest" ]]; then
  if pgrep -x BadgeBeam >/dev/null; then
    echo 'Quit BadgeBeam before replacing the app.' >&2
    exit 1
  fi
  if [[ "$(plutil -extract CFBundleIdentifier raw "$dest"/Contents/Info.plist)" != "org.badgebeam.BadgeBeam" ]]; then
    echo 'Refusing to replace an unrelated app.' >&2
    exit 1
  fi
  mv "$dest" "$stage/previous.app"
fi
if ! mv "$app" "$dest"; then
  if [[ -d "$stage/previous.app" ]]; then mv "$stage/previous.app" "$dest"; fi
  exit 1
fi
echo "Built $dest"
