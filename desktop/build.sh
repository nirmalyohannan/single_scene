#!/bin/sh
# Builds "Single Scene.app" for this Mac in desktop/build.
#   desktop/build.sh            only builds
#   desktop/build.sh --install  also puts it into /Applications and opens it
#
# It is signed for this Mac only. SIGN_AS="<identity>" uses a certificate.
set -e
cd "$(dirname "$0")"
app="build/Single Scene.app"
swift build -c release &
swift=$!
(cd ../packages/scene_bridge && dart compile exe bin/scene_bridge.dart -o build/scene_bridge >/dev/null)
wait $swift

rm -rf "$app" build/AppIcon.iconset
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Resources" build/AppIcon.iconset
for size in 16 32 128 256 512; do
  sips -z $size $size AppIcon.png --out build/AppIcon.iconset/icon_${size}x$size.png >/dev/null
  sips -z $((size * 2)) $((size * 2)) AppIcon.png --out build/AppIcon.iconset/icon_${size}x$size@2x.png >/dev/null
done
iconutil -c icns build/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
cp Info.plist "$app/Contents/"
cp "$(swift build -c release --show-bin-path)/SingleSceneDesktop" "$app/Contents/MacOS/"
cp ../packages/scene_bridge/build/scene_bridge "$app/Contents/Helpers/"
codesign --force --sign "${SIGN_AS:--}" "$app/Contents/Helpers/scene_bridge"
codesign --force --sign "${SIGN_AS:--}" "$app"
codesign --verify --deep --strict "$app"
echo "Built desktop/$app"

[ "$1" = --install ] || exit 0
id=$(plutil -extract CFBundleIdentifier raw Info.plist)
# Asks first if an AI is working.
osascript -e "if application id \"$id\" is running then tell application id \"$id\" to quit" 2>/dev/null || true
for _ in 1 2 3 4 5 6 7 8; do
  pgrep -x SingleSceneDesktop >/dev/null || break
  sleep 1
done
if pgrep -x SingleSceneDesktop >/dev/null; then
  echo "Single Scene is still open. Quit it and run this again." >&2
  exit 1
fi
rm -rf "/Applications/Single Scene.app"
cp -R "$app" /Applications/
open "/Applications/Single Scene.app"
echo "Installed in /Applications"
