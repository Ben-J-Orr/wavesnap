#!/bin/zsh
# Builds and runs the checks in Tests/main.swift against the app's own source files
# (everything except the window code).
set -euo pipefail

here="${0:A:h}"
src="$here/../Wavesnap"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

swiftc -O -swift-version 5 \
    -target "$(uname -m)-apple-macos14.0" \
    -o "$work/wavesnap-tests" \
    "$here"/*.swift \
    "$src/Balance.swift" "$src/Composer.swift" "$src/Look.swift" "$src/WaveRenderer.swift" "$src/WindowFit.swift" "$src/CanvasZoom.swift" \
    "$src/WindowSnap.swift" "$src/History.swift" "$src/Preferences.swift" "$src/Theme.swift" "$src/CaptureSound.swift" "$src/HotKey.swift" \
    "$src/Onboarding.swift" "$src/AppIcon.swift" -D ONBOARDING_CHECKS

"$work/wavesnap-tests" "$@"
