#!/bin/zsh
set -euo pipefail

project_dir="${0:A:h:h}"
app="${1:-$project_dir/DerivedData-Distribution/Build/Products/Release/AmbientMonitor.app}"
output_dir="$project_dir/dist"
dmg="$output_dir/AmbientMonitor-1.0.0.dmg"

[[ -d "$app" ]] || { echo "App not found: $app" >&2; exit 1; }
staging_dir="$(mktemp -d /tmp/ambientmonitor-dmg.XXXXXX)"
trap 'rm -rf "$staging_dir"' EXIT
mkdir -p "$output_dir"
ditto "$app" "$staging_dir/AmbientMonitor.app"
ln -s /Applications "$staging_dir/Applications"
hdiutil create -quiet -volname AmbientMonitor -srcfolder "$staging_dir" -ov -format UDZO "$dmg"
echo "$dmg"
