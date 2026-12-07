#!/usr/bin/env bash
# Renders every Style to PNG (plus a contact sheet) without touching your setup.
#
#   scripts/snapshot.sh                       # presets, 3 screen sizes → build/snapshots
#   scripts/snapshot.sh --from-user           # your real layouts (read-only copy)
#   scripts/snapshot.sh --styles minimal --sizes 1728x1117 --picker
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -q
.build/debug/CleanSpace --snapshot --out build/snapshots "$@"
