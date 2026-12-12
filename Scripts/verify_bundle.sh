#!/bin/bash
set -euo pipefail
if (( $# > 1 )) || [[ $# == 1 && "$1" != --distribution ]]; then
  echo "usage: $0 [--distribution]" >&2
  exit 64
fi
bin=Build/SnapX-universal.app/Contents/MacOS/SnapX
slices=$(lipo -archs "$bin")
[[ "$slices" == "arm64 x86_64" || "$slices" == "x86_64 arm64" ]]
codesign --verify --deep --strict Build/SnapX-universal.app
for arch in arm64 x86_64; do
  f=Build/Symbols/$arch/SnapX.dSYM
  id="$(xcrun dwarfdump --uuid "$bin" | awk -v key="($arch)" '$3 == key {print $2}')"
  [[ -n "$id" ]]
  xcrun dwarfdump --uuid "$f" | grep -F "$id"
  if [[ -d "Build/SnapX-$arch.app" ]]; then
    xcrun dwarfdump --uuid "Build/SnapX-$arch.app/Contents/MacOS/SnapX" | grep -F "$id"
    codesign --verify --deep --strict "Build/SnapX-$arch.app"
  fi
done
cmp Packaging/SnapX-Info.plist Build/SnapX-universal.app/Contents/Info.plist
target=$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Packaging/SnapX-Info.plist)
xcrun vtool -show-build "$bin" | awk -v target="$target" '$1=="minos" {count++; if ($2!=target) failed=1} END {exit (count!=2 || failed)}'
echo "Universal bundle: arm64 + x86_64, minimum macOS $target, matching symbols and valid local signature"

# A locally launchable build is not approval for distribution. Check all app
# variants before attempting any external notarization ticket validation.
if [[ "$#" == 1 ]]; then
  for arch in universal arm64 x86_64; do
    app="Build/SnapX-$arch.app"
    [[ -d "$app" ]] || { echo "HOLD: missing $arch bundle" >&2; exit 66; }
    cmp Packaging/SnapX-Info.plist "$app/Contents/Info.plist"
    signature=$(codesign -d --verbose=4 "$app" 2>&1)
    if ! grep -q '^Authority=Developer ID Application:' <<< "$signature"; then
      echo "HOLD: $arch requires a Developer ID Application signature" >&2
      exit 78
    fi
    if ! grep -Eq 'flags=.*runtime' <<< "$signature"; then
      echo "HOLD: $arch requires hardened runtime" >&2
      exit 78
    fi
  done
  for arch in universal arm64 x86_64; do
    app="Build/SnapX-$arch.app"
    xcrun stapler validate "$app"
    spctl --assess --type execute "$app"
  done
  echo "Distribution app checks passed; verify the final archives separately."
fi
