#!/bin/sh
# Installs the profile build that was made last, keeping all projects. Make it
# with: cd android && ./gradlew :app:assembleProfile -Ptarget-platform=android-arm64
set -e
cd "$(dirname "$0")/.."
app=com.example.single_scene
# A debug build from `flutter run` leaves 63 MB of its own code here, and makes
# it again when needed. Emulators need that space for the installation.
if adb shell pm path $app >/dev/null; then
  adb shell am force-stop $app
  adb shell "run-as $app sh -c 'rm -rf app_flutter/flutter_assets app_flutter/res_timestamp-*'"
fi
adb install -r -t build/app/outputs/apk/profile/app-profile.apk >/dev/null
