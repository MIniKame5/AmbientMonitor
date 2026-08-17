#!/bin/zsh
set -euo pipefail

project_dir="${0:A:h:h}"
cd "$project_dir"

echo "AmbientMonitor development environment"
sw_vers
uname -m
command -v xcodebuild >/dev/null || { echo "Xcodeが必要です。App StoreでXcodeをインストールしてください。"; open "macappstore://itunes.apple.com/app/id497799835"; exit 1; }
xcode-select -p
xcodebuild -version
xcrun --version
swiftc --version
git --version
xcodebuild -project AmbientMonitor.xcodeproj -scheme AmbientMonitor -derivedDataPath "$project_dir/DerivedData" -showBuildSettings >/dev/null
echo "環境確認が完了しました。"
