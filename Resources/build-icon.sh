#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="${1:-build/icon}"
icons="$root/AppIcon.iconset"
mkdir -p "$icons"
xcrun clang -fobjc-arc -O2 -Wall -Wextra -Werror Resources/RenderIcon.m -framework AppKit -o "$root/RenderIcon"
for n in 16 32 128 256 512; do
  "$root/RenderIcon" "$icons/icon_${n}x${n}.png" "$n"
  "$root/RenderIcon" "$icons/icon_${n}x${n}@2x.png" "$((2*n))"
done
iconutil -c icns -o Resources/AppIcon.icns "$icons"
cp "$icons/icon_512x512@2x.png" Resources/AppIcon.png
cp "$icons/icon_256x256.png" docs/assets/app-icon.png
for n in 16 32 48 128; do
  "$root/RenderIcon" "BrowserExtension/volo${n}.png" "$n"
done
