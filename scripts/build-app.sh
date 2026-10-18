#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
build_options=(-c release --product FormatCapsule)
archive_name="FormatCapsule-macOS.zip"
case "${1:-}" in
  "") ;;
  --universal)
    build_options+=(--arch arm64 --arch x86_64)
    version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)
    archive_name="FormatCapsule-v${version}-macOS-universal.zip"
    ;;
  *) echo "用法：$0 [--universal]" >&2; exit 2 ;;
esac
swift build "${build_options[@]}"
bin_dir="$(swift build "${build_options[@]}" --show-bin-path)"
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
ditto -c -k --keepParent "$app_path" "$PWD/dist/$archive_name"
(cd dist && shasum -a 256 "$archive_name" > SHA256SUMS.txt)
echo "已构建：$app_path"
echo "安装包：$PWD/dist/$archive_name"
