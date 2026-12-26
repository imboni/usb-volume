#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
build_root="${1:-build}"
mkdir -p "$build_root/Volo.app/Contents/MacOS" "$build_root/Volo.app/Contents/Resources"
xcrun clang -std=c11 -O2 -Wall -Wextra -Werror -mmacosx-version-min=14.2 \
  -c Sources/VolumeDSP.c -o "$build_root/VolumeDSP.o"
xcrun clang -fobjc-arc -O2 -Wall -Wextra -Wno-unused-parameter -mmacosx-version-min=14.2 \
  Sources/main.m Sources/AudioController.m Sources/SystemVolume.m Sources/MediaKeys.m Sources/InputController.m Sources/SettingsController.m Sources/PickerButton.m Sources/MixerControls.m Sources/Glass.m Sources/StatusServer.m Sources/Localization.m "$build_root/VolumeDSP.o" \
  -framework AppKit -framework QuartzCore -framework CoreAudio -framework Foundation -framework ApplicationServices -framework CoreGraphics -framework ServiceManagement \
  -o "$build_root/Volo.app/Contents/MacOS/Volo"
cp Info.plist "$build_root/Volo.app/Contents/Info.plist"
if [[ -f Resources/AppIcon.icns ]]; then
  cp Resources/AppIcon.icns "$build_root/Volo.app/Contents/Resources/AppIcon.icns"
fi
bash localize-resources.sh "$build_root/Volo.app/Contents/Resources"
# Bundle the unpacked companion extension and its installation guide.
rm -rf "$build_root/Volo.app/Contents/Resources/BrowserExtension"
mkdir -p "$build_root/Volo.app/Contents/Resources/BrowserExtension"
for resource in BrowserExtension/*.js BrowserExtension/*.html BrowserExtension/*.css BrowserExtension/volo*.png BrowserExtension/manifest.json BrowserExtension/README.md; do
  cp "$resource" "$build_root/Volo.app/Contents/Resources/BrowserExtension/"
done
for messages in BrowserExtension/_locales/*/messages.json; do
  destination="$build_root/Volo.app/Contents/Resources/$messages"
  mkdir -p "$(dirname "$destination")"
  cp "$messages" "$destination"
done
cp LICENSE "$build_root/Volo.app/Contents/Resources/BrowserExtension/LICENSE"
cp LICENSE "$build_root/Volo.app/Contents/Resources/LICENSE"
codesign --force --sign - --identifier local.lee.USBVolume "$build_root/Volo.app"
codesign --verify --strict "$build_root/Volo.app"
printf 'Built: %s/Volo.app\n' "$build_root"
