#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$DIR/bin"

swiftc -O -swift-version 5 \
  "$DIR/Sources/Models.swift" \
  "$DIR/Sources/Capture.swift" \
  "$DIR/Sources/OCRAndAX.swift" \
  "$DIR/Sources/Input.swift" \
  "$DIR/Sources/Runner.swift" \
  "$DIR/Sources/JevClient.swift" \
  "$DIR/Sources/MCPServer.swift" \
  "$DIR/Sources/main.swift" \
  -o "$DIR/bin/turbo-mac-use" \
  -framework AppKit \
  -framework Vision \
  -framework ScreenCaptureKit \
  -framework CoreGraphics \
  -framework ApplicationServices \
  -framework ImageIO

chmod +x "$DIR/bin/turbo-mac-use"
echo "Built: $DIR/bin/turbo-mac-use"
