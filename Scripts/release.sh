#!/bin/bash
# Build and notarize the Apple silicon disk image. This does not publish to GitHub.
set -euo pipefail
cd "$(dirname "$0")/.."
version="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
base="BadgeBeam-$version-arm64"
out="$PWD/build/release"
staging="$PWD/build/notary/$base"
profile="${NOTARY_PROFILE:-BadgeBeam}"
image="$staging/$base.dmg"
scratch="$(mktemp -d /private/tmp/BadgeBeam-release.XXXXXXXX)"
mounted=""
cleanup() {
  if [[ -n "$mounted" ]]; then
    hdiutil detach "$mounted" -quiet || return
  fi
  rm -rf "$scratch"
}
trap cleanup EXIT
fail() { echo "$*" >&2; exit 1; }

verify_signed() {
  local file="$1" meta
  codesign --verify --strict --verbose=2 -R='anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists' "$file"
  meta="$(codesign -dvvv "$file" 2>&1)"
  grep -q '^Timestamp=' <<< "$meta" || fail "Missing secure timestamp"
  grep -q '^Authority=Developer ID Application:' <<< "$meta" || fail "Expected Developer ID Application"
}

check_image() {
  local app
  verify_signed "$1"
  hdiutil verify "$1" -quiet
  mkdir -p "$scratch/volume"
  hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$scratch/volume" "$1" -quiet
  mounted="$scratch/volume"
  app="$mounted/BadgeBeam.app"
  [[ "$(readlink "$mounted/Applications")" = /Applications ]] || fail "Invalid Applications link"
  [[ "$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" = "$version" ]] || fail "Wrong version"
  [[ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" = org.badgebeam.BadgeBeam ]] || fail "Wrong bundle"
  [[ "$(lipo -archs "$app/Contents/MacOS/BadgeBeam")" = arm64 ]] || fail "Expected only arm64"
  verify_signed "$app"
  [[ "$(codesign -dv --verbose=4 "$1" 2>&1 | grep '^TeamIdentifier=')" = "$(codesign -dv --verbose=4 "$app" 2>&1 | grep '^TeamIdentifier=')" ]] || fail "Signing teams differ"
  if [[ "$2" = release ]]; then
    spctl --assess --type execute --verbose=2 "$app"
  fi
  hdiutil detach "$mounted" -quiet
  mounted=""
}

package() {
  local tool="${DMGBUILD:-dmgbuild}" identity="${DEVELOPER_ID:-Developer ID Application}" app
  [[ "$(uname -m)" = arm64 ]] || fail "Run natively on Apple silicon"
  command -v "$tool" >/dev/null || fail "Install dmgbuild 1.6.5 in a virtual environment"
  [[ ! -e "$image" ]] || fail "An image is already staged for $version"
  export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
  swift test -c release
  OUTPUT_DIR="$scratch" SIGN_IDENTITY=- Scripts/build.sh
  app="$scratch/BadgeBeam.app"
  cp LICENSE "$app/Contents/Resources/LICENSE.txt"
  xattr -cr "$app"
  codesign --force --sign "$identity" --options runtime --timestamp "$app"
  verify_signed "$app"
  xcrun swift Scripts/DMGBackground.swift "$scratch"
  "$tool" -s Scripts/dmg-settings.py -Dapp="$app" -Dbackground="$scratch/Install.png" BadgeBeam "$scratch/$base.dmg"
  codesign --force --sign "$identity" --timestamp --identifier org.badgebeam.BadgeBeam.dmg "$scratch/$base.dmg"
  check_image "$scratch/$base.dmg" signed
  mkdir -p "$staging"
  cp "$scratch/$base.dmg" "$image"
  echo "Signed image staged. Notarization is still required."
}

submit() {
  [[ -s "$image" ]] || fail "Run package first"
  [[ ! -s "$staging/submission.json" ]] || fail "Already submitted. Use finish to check the existing submission."
  verify_signed "$image"
  xcrun notarytool submit "$image" --keychain-profile "$profile" --no-wait --output-format json > "$scratch/submission.json"
  plutil -extract id raw "$scratch/submission.json"
  mv "$scratch/submission.json" "$staging/submission.json"
}

finish() {
  local id status
  id="$(plutil -extract id raw "$staging/submission.json")"
  xcrun notarytool info "$id" --keychain-profile "$profile" --output-format json > "$staging/status.json"
  status="$(plutil -extract status raw "$staging/status.json")"
  echo "Apple notary status: $status"
  if [[ "$status" = "In Progress" ]]; then
    echo "Repeat finish later to check status. No new upload is needed."
    exit 2
  fi
  if [[ "$status" != Accepted ]]; then
    xcrun notarytool log "$id" --keychain-profile "$profile" "$staging/issues.json"
    fail "See $staging/issues.json"
  fi
  local ready="$scratch/$base.dmg"
  cp "$image" "$ready"
  xcrun stapler staple "$ready"
  xcrun stapler validate "$ready"
  check_image "$ready" release
  spctl --assess --type open --context context:primary-signature --verbose=2 "$ready"
  mkdir -p "$out"
  [[ ! -e "$out/$base.dmg" ]] || fail "A release with this version already exists"
  cp "$ready" "$out/$base.dmg"
  (cd "$out" && shasum -a 256 "$base.dmg" > "$base.dmg.sha256" && shasum -a 256 -c "$base.dmg.sha256")
  echo "Verified release: $out/$base.dmg"
}

case "${1:-}" in
  package) package ;;
  submit) submit ;;
  finish) finish ;;
  *) fail "Usage: $0 {package|submit|finish}" ;;
esac
