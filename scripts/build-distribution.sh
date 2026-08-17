#!/bin/zsh
set -euo pipefail

project_dir="${0:A:h:h}"
derived_data="$project_dir/DerivedData-Distribution"
signing_identity="${AM_SIGNING_IDENTITY:-}"

if [[ "$signing_identity" != Developer\ ID\ Application:* ]]; then
  echo "AM_SIGNING_IDENTITY must name a Developer ID Application certificate." >&2
  exit 1
fi

cd "$project_dir"
xcodebuild -project AmbientMonitor.xcodeproj -scheme AmbientMonitor -configuration Release \
  -derivedDataPath "$derived_data" ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
  CODE_SIGN_IDENTITY="$signing_identity" CODE_SIGN_STYLE=Manual \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO OTHER_CODE_SIGN_FLAGS="--timestamp" build

app="$derived_data/Build/Products/Release/AmbientMonitor.app"
codesign --verify --deep --strict --verbose=2 "$app"
codesign -d --entitlements :- "$app" 2>&1 | grep -q 'com.apple.security.device.audio-input'
if codesign -d --entitlements :- "$app" 2>&1 | grep -q 'com.apple.security.get-task-allow'; then
  echo "Distribution build unexpectedly contains get-task-allow." >&2
  exit 1
fi
lipo "$app/Contents/MacOS/AmbientMonitor" -verify_arch arm64 x86_64
echo "$app"
