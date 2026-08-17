#!/bin/zsh
set -euo pipefail

app="$HOME/Applications/AmbientMonitor.app"
[[ -d "$app" ]] || "${0:A:h}/install.sh"
open "$app"

