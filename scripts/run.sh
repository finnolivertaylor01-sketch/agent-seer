#!/bin/bash
# Rebuilds the app, quits any running copy, and launches it.
set -euo pipefail
cd "$(dirname "$0")/.."
APP="$(scripts/bundle.sh "${1:-debug}" | tail -1)"
pkill -x AgentSeer 2>/dev/null || true
open "$APP"
