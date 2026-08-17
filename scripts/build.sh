#!/bin/zsh
set -euo pipefail

project_dir="${0:A:h:h}"
derived_data="$project_dir/DerivedData"
cd "$project_dir"

xcodebuild \
  -project AmbientMonitor.xcodeproj \
  -scheme AmbientMonitor \
  -configuration Release \
  -derivedDataPath "$derived_data" \
  CODE_SIGN_IDENTITY=- \
  CODE_SIGNING_REQUIRED=YES \
  build

test -d "$derived_data/Build/Products/Release/AmbientMonitor.app"
echo "$derived_data/Build/Products/Release/AmbientMonitor.app"

