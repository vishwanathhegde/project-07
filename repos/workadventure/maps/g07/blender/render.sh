#!/usr/bin/env bash
# Render the G07 corporate-office room with Blender, headless and offline.
#
#   bash render.sh                      # -> out/g07_corporate.png
#   bash render.sh --blend              # also save out/g07_corporate.blend
#   BLENDER=/path/to/blender bash render.sh
#
# Needs Blender 4.x on PATH (or $BLENDER). No network access is used.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
blender="${BLENDER:-blender}"
command -v "$blender" >/dev/null || {
    echo "Blender not found. Install Blender 4.x or set BLENDER=/path/to/blender." >&2
    exit 1
}
exec "$blender" -b -noaudio -P "$here/build_room.py" -- "$@"
