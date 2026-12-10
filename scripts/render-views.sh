#!/usr/bin/env bash
# Draws each menu view with ImageRenderer at 2x, light and dark, into build/renders/, on flat
# stand-ins for the system's glass, menu material and window background, which a render cannot
# draw. The real menu panel is checked only in the manual smoke. The readme- renders are flat
# previews of the README's states: the pictures in docs/media come from the running app
# (scripts/capture-readme.sh), so this script never writes there. Then it runs the README check.
set -euo pipefail

# The real path: the app refuses an output path that names a link, and a checkout opened through
# one would give it one.
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$ROOT"

# The README check needs the CLI as well as the app, so a fresh clone builds both.
swift build --product AgentBalancerBar
swift build --product agent-balancer
BIN="$(swift build --product AgentBalancerBar --show-bin-path)/AgentBalancerBar"
CLI="$(swift build --product agent-balancer --show-bin-path)/agent-balancer"

mkdir -p build
"$BIN" --render "$ROOT/build/renders"
ls build/renders

scripts/check-readme.sh "$CLI"
