#!/bin/zsh
# AppIcon.svg → App/Assets.xcassets/AppIcon.appiconset (macOS 16~512pt, 1x·2x)
# 사용: Design/AppIcon/make-appiconset.sh   (저장소 루트에서)
set -euo pipefail
ROOT=${0:A:h:h:h}
SRC=$ROOT/Design/AppIcon/AppIcon.svg
OUT=$ROOT/App/Assets.xcassets/AppIcon.appiconset
TOOL=$(mktemp -d)/render-icon
swiftc -O "$ROOT/Design/AppIcon/render-icon.swift" -o "$TOOL" 2>/dev/null
mkdir -p "$OUT"
for pt in 16 32 128 256 512; do
  "$TOOL" "$SRC" "$OUT/icon_${pt}x${pt}.png" $pt >/dev/null
  "$TOOL" "$SRC" "$OUT/icon_${pt}x${pt}@2x.png" $((pt * 2)) >/dev/null
done
cat > "$OUT/Contents.json" <<'JSON'
{
  "images" : [
    { "filename" : "icon_16x16.png", "idiom" : "mac", "scale" : "1x", "size" : "16x16" },
    { "filename" : "icon_16x16@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "16x16" },
    { "filename" : "icon_32x32.png", "idiom" : "mac", "scale" : "1x", "size" : "32x32" },
    { "filename" : "icon_32x32@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "32x32" },
    { "filename" : "icon_128x128.png", "idiom" : "mac", "scale" : "1x", "size" : "128x128" },
    { "filename" : "icon_128x128@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "128x128" },
    { "filename" : "icon_256x256.png", "idiom" : "mac", "scale" : "1x", "size" : "256x256" },
    { "filename" : "icon_256x256@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "256x256" },
    { "filename" : "icon_512x512.png", "idiom" : "mac", "scale" : "1x", "size" : "512x512" },
    { "filename" : "icon_512x512@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "512x512" }
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}
JSON
echo "AppIcon.appiconset: $(ls "$OUT" | grep -c png)개 PNG"
