#!/bin/zsh
set -euo pipefail

dmg="${1:-}"
profile="${AM_NOTARY_PROFILE:-}"

[[ -f "$dmg" ]] || { echo "Usage: AM_NOTARY_PROFILE=profile $0 /path/to/AmbientMonitor.dmg" >&2; exit 1; }
[[ -n "$profile" ]] || { echo "AM_NOTARY_PROFILE must name a notarytool keychain profile." >&2; exit 1; }
xcrun notarytool submit "$dmg" --keychain-profile "$profile" --wait
xcrun stapler staple "$dmg"
xcrun stapler validate "$dmg"
spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"
