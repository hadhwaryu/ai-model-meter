#!/bin/bash
# Build a self-contained replacement without copying files from an installed app.
set -euo pipefail
cd "$(dirname "$0")/.."
if (( $# )); then
    echo "Use bash build.sh [output-directory] to build AI Model Meter.app" >&2
    exit 2
fi
exec bash build.sh
