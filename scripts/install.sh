#!/bin/zsh
set -euo pipefail

project_dir="${0:A:h:h}"
source_app="$project_dir/DerivedData/Build/Products/Release/AmbientMonitor.app"
destination_dir="$HOME/Applications"
destination_app="$destination_dir/AmbientMonitor.app"

[[ -d "$source_app" ]] || "$project_dir/scripts/build.sh"
mkdir -p "$destination_dir"
ditto "$source_app" "$destination_app"
codesign --verify --deep --strict --verbose=2 "$destination_app"
plutil -lint "$destination_app/Contents/Info.plist"
[[ "$(defaults read "$destination_app/Contents/Info" NSMicrophoneUsageDescription)" == "周囲の音をイヤホンへ低遅延で伝えるためにマイクを使用します。" ]]
echo "$destination_app"

