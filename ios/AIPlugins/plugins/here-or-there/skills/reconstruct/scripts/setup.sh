#!/bin/sh
# Install wheels once, before selecting any private data. No network access during reconstruction.
set -eu
umask 077
dir=$(CDPATH='' cd "$(dirname "$0")" && pwd)
env="$HOME/Library/Application Support/Here or There/Engines/reconstruction-v1"
if ! test -x "$env/bin/python3"; then
  "${PYTHON:-python3.13}" -m venv "$env"
fi
"$env/bin/python3" -m pip install --disable-pip-version-check --only-binary=:all: -r "$dir/requirements.txt"
if [ "${1:-}" = "--blender" ]; then
  "$env/bin/python3" -m pip install --disable-pip-version-check --only-binary=:all: 'bpy==5.3.1'
fi
"$env/bin/python3" -I -B -c 'import numpy,scipy,cv2,shapely; print("Local reconstruction ready")'
