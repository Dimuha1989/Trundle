#!/bin/zsh
# Redraws Resources/AppIcon.icns from Sources/Trundle/Views/TortoiseIcon.swift.
# Only needed after changing the drawing.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
OUT="$ROOT/.build/icon"
mkdir -p "$OUT/AppIcon.iconset"
swiftc -o "$OUT/draw" scripts/icon/main.swift Sources/Trundle/Views/TortoiseIcon.swift
"$OUT/draw" "$OUT/AppIcon.iconset"
iconutil -c icns -o Resources/AppIcon.icns "$OUT/AppIcon.iconset"
echo "Wrote Resources/AppIcon.icns"
