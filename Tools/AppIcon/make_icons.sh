#!/bin/sh
# 重新產生 App 圖示:把 Tools/AppIcon/source.png 放進圓角方形 → 縮成 macOS 需要的 10 個尺寸放進 Assets。在專案根目錄執行:sh Tools/AppIcon/make_icons.sh
set -e
TMP=$(mktemp -d)
swiftc Tools/AppIcon/main.swift -o "$TMP/appicon"
"$TMP/appicon" Tools/AppIcon/source.png "$TMP/icon_1024.png"
D=ShareSafe/Assets.xcassets/AppIcon.appiconset
for size in 16 32 128 256 512; do
  sips -z $size $size "$TMP/icon_1024.png" --out "$D/icon_${size}x${size}.png" >/dev/null
  sips -z $((size*2)) $((size*2)) "$TMP/icon_1024.png" --out "$D/icon_${size}x${size}@2x.png" >/dev/null
done
rm -rf "$TMP"
echo "已更新 $D"
