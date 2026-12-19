#!/bin/sh
# Generate the same app targets from a public checkout or a configured workstation.
set -eu
cd "$(dirname "$0")"
spec=project.yml
if [ -f project.local.yml ]; then
    spec=project.local.yml
fi
echo "Generating SpatialCapture from $spec"
exec xcodegen generate --spec "$spec" "$@"
