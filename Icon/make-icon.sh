#!/bin/zsh
# Пересобирает Icon/AppIcon.icns из Icon/render.swift (вариант A3 «Терминал»).
set -euo pipefail
cd "${0:A:h}"
TMP=$(mktemp -d)
swiftc -O render.swift -o "$TMP/render"
SET="$TMP/AppIcon.iconset"; mkdir -p "$SET"
for s in 16 32 128 256 512; do
  "$TMP/render" A3 "$SET/icon_${s}x${s}.png" $s
  "$TMP/render" A3 "$SET/icon_${s}x${s}@2x.png" $((s * 2))
done
iconutil -c icns "$SET" -o AppIcon.icns
"$TMP/render" A3 icon.png 512
rm -rf "$TMP"
echo "Готово: Icon/AppIcon.icns"
