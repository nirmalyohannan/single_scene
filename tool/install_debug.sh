#!/bin/sh
# Installs the debug build that was made last, keeping all projects.
set -e
cd "$(dirname "$0")/.."
app=com.example.single_scene
# Debug builds unpack 63 MB of their own code here and do so again when it is
# missing. Emulators need that space for the installation.
if adb shell pm path $app >/dev/null; then
  adb shell am force-stop $app
  adb shell "run-as $app sh -c 'rm -rf app_flutter/flutter_assets app_flutter/res_timestamp-*'"
fi
adb install -r -t build/app/outputs/apk/debug/app-debug.apk >/dev/null
