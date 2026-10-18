#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
swift build -c release --product FormatCapsule
bin_dir="$(swift build -c release --show-bin-path)"
app_path="$PWD/dist/格式胶囊.app"
mkdir -p "$app_path/Contents/MacOS" "$app_path/Contents/Resources"
cp "$bin_dir/FormatCapsule" "$app_path/Contents/MacOS/FormatCapsule"
cp Resources/Info.plist "$app_path/Contents/Info.plist"
swift scripts/make-icon.swift "$PWD/.build/AppIcon.png"
icon_dir="$PWD/.build/AppIcon.iconset"
mkdir -p "$icon_dir"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" .build/AppIcon.png --out "$icon_dir/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z "$double" "$double" .build/AppIcon.png --out "$icon_dir/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$icon_dir" -o "$app_path/Contents/Resources/AppIcon.icns"
codesign --force --sign - --identifier io.github.wyx123nb.FormatCapsule "$app_path"
codesign --verify --deep --strict "$app_path"
ditto -c -k --keepParent "$app_path" "$PWD/dist/FormatCapsule-macOS.zip"
echo "已构建：$app_path"
