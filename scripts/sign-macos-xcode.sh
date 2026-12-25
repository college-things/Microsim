#!/bin/bash
# Signs and notarizes the macOS build through an Apple account signed in to Xcode, for a team whose
# Developer ID certificate Xcode manages. Published builds since 0.9.1 were made this way.
#
#   scripts/sign-macos-xcode.sh Microsim-macOS-unsigned.zip 0.9.3
#
# Everything is written to a new folder, Microsim-<version>-macos, beside the zip. PREPARE_ONLY=1 stops
# before anything is signed or sent to Apple; run the script again without it to continue.
# TEAM_ID picks the team, and the result is refused unless it is signed for that team.
set -euo pipefail

usage="usage: sign-macos-xcode.sh <unsigned app zip> <version>"
zip="${1:?$usage}"
version="${2:?$usage}"
team="${TEAM_ID:-VSUKBA84LT}"
work="$(cd "$(dirname "$zip")" && pwd)/Microsim-$version-macos"
archive="$work/Microsim-$version.xcarchive"
app="$archive/Products/Applications/Microsim.app"
fail() { echo "$1" >&2; exit 1; }
check() {
  local signature
  codesign --verify --strict --deep "$1"
  signature="$(codesign -dvv "$1" 2>&1)"
  grep -q "^TeamIdentifier=$team\$" <<<"$signature" || fail "$1 is not signed for team $team."
  xcrun stapler validate "$1"
  spctl --assess --type execute --verbose=2 "$1"
}

digest="$(shasum -a 256 "$zip" | cut -d ' ' -f 1)"
if [ -e "$archive/Info.plist" ] && [ "$(cat "$work/source.sha256" 2>/dev/null)" != "$digest" ]; then
  fail "$work was made from a different zip. Move it away and run this again."
fi
if [ ! -e "$archive/Info.plist" ]; then
  [ ! -e "$archive" ] || fail "$archive is incomplete. Move it away and run this again."
  mkdir -p "$archive/Products/Applications"
  ditto -x -k "$zip" "$archive/Products/Applications"
  [ -d "$app" ] || fail "The zip does not contain Microsim.app."
  xattr -cr "$app"
  # Xcode needs a signed input. This ad-hoc signature is replaced by the team's.
  codesign --force --options runtime --sign - "$app"
  codesign --verify --strict --deep "$app"
  plist="$app/Contents/Info.plist"
  found="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")"
  [ "$found" = "$version" ] || fail "The app is version $found, not $version."
  archs=" $(lipo -archs "$app/Contents/MacOS/microsim") "
  [[ "$archs" == *" arm64 "* && "$archs" == *" x86_64 "* ]] || fail "The app is not universal:$archs"
  identifier="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")"
  plutil -create xml1 "$work/options.plist"
  plutil -insert method -string developer-id "$work/options.plist"
  plutil -insert destination -string upload "$work/options.plist"
  plutil -insert teamID -string "$team" "$work/options.plist"
  plutil -insert signingStyle -string automatic "$work/options.plist"
  plutil -insert manageAppVersionAndBuildNumber -bool false "$work/options.plist"
  echo "$digest" > "$work/source.sha256"
  # Written last, so its presence means the archive is complete.
  info="$work/archive-info.plist"
  plutil -create xml1 "$info"
  plutil -insert ArchiveVersion -integer 2 "$info"
  plutil -insert CreationDate -date "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$info"
  plutil -insert Name -string "Microsim $version" "$info"
  plutil -insert SchemeName -string Microsim "$info"
  plutil -insert ApplicationProperties -dictionary "$info"
  plutil -insert ApplicationProperties.ApplicationPath -string Applications/Microsim.app "$info"
  plutil -insert ApplicationProperties.Architectures -json '["arm64","x86_64"]' "$info"
  plutil -insert ApplicationProperties.CFBundleIdentifier -string "$identifier" "$info"
  plutil -insert ApplicationProperties.CFBundleShortVersionString -string "$version" "$info"
  plutil -insert ApplicationProperties.CFBundleVersion -string "$version" "$info"
  plutil -insert ApplicationProperties.SigningIdentity -string - "$info"
  mv "$info" "$archive/Info.plist"
fi
echo "Archive ready: $archive (team $team)"
if [ "${PREPARE_ONLY:-0}" = "1" ]; then exit 0; fi

if [ ! -d "$work/notarized/Microsim.app" ]; then
  xcodebuild -exportArchive -allowProvisioningUpdates -archivePath "$archive" -exportOptionsPlist "$work/options.plist" -exportPath "$work/upload"
  echo "Sent to Apple. Waiting for the notarized app."
  for attempt in $(seq 1 40); do
    if xcodebuild -exportNotarizedApp -archivePath "$archive" -exportPath "$work/notarized"; then break; fi
    [ "$attempt" -lt 40 ] || fail "Apple has not finished. Run 'xcodebuild -exportNotarizedApp -archivePath \"$archive\" -exportPath \"$work/notarized\"' later, then this script again."
    sleep 30
  done
fi
check "$work/notarized/Microsim.app"

dmg="$work/Microsim_${version}_universal.dmg"
appzip="$work/Microsim_${version}_universal.zip"
[ ! -e "$dmg" ] && [ ! -e "$appzip" ] || fail "Packages already exist in $work. Move them away first."
stage="$(mktemp -d "$work/dmg.XXXXXX")"
ditto "$work/notarized/Microsim.app" "$stage/Microsim.app"
ln -s /Applications "$stage/Applications"
hdiutil create -volname "Microsim $version" -srcfolder "$stage" -format UDZO "$dmg" >/dev/null
ditto -c -k --keepParent "$work/notarized/Microsim.app" "$appzip"
mount="$(mktemp -d "$work/mount.XXXXXX")"
hdiutil attach -readonly -nobrowse -mountpoint "$mount" "$dmg" >/dev/null
trap 'hdiutil detach "$mount" >/dev/null 2>&1 || true' EXIT
check "$mount/Microsim.app"
(cd "$work" && shasum -a 256 "$(basename "$dmg")" "$(basename "$appzip")")
echo "Done: $dmg"
