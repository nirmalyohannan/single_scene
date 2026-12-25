#!/bin/sh
# Runs the engine tests on the connected device and scores the result against
# the same scene made by ffmpeg. Fails below VMAF 95.
set -e
cd "$(dirname "$0")/.."
app=com.example.single_scene
out=build/export_check
media=android/app/src/androidTest/assets
mkdir -p "$out"
tool/make_test_media.sh
(cd android && ./gradlew -q :app:assembleDebug :app:assembleDebugAndroidTest -Ptarget-platform=android-arm64)
adb install -r -t build/app/outputs/apk/debug/app-debug.apk >/dev/null
adb install -r -t build/app/outputs/apk/androidTest/debug/app-debug-androidTest.apk >/dev/null
adb shell am instrument -w -r -e package $app.engine $app.test/androidx.test.runner.AndroidJUnitRunner >"$out/log.txt"
grep -E "exportMs|Exception|^OK|FAILURES" "$out/log.txt" || true
grep -q "^OK" "$out/log.txt"
adb exec-out run-as $app cat files/export.mp4 >"$out/export.mp4"
# Emulators have little space. Remove the test app and the files it made; the app
# itself and its projects stay.
adb exec-out run-as $app sh -c 'cd files && rm -f *.mp4 *.png text.txt'
adb uninstall $app.test >/dev/null
scene="[0:v]format=gbrp,colorchannelmixer=rr=0.8:gg=0.8:bb=0.8[a];\
[1:v]trim=start=1,setpts=PTS-STARTPTS,scale=768:432:flags=bilinear,format=gbrap,colorchannelmixer=aa=0.75[b];\
[a][b]overlay=960:108:format=gbrp,format=yuv420p"
ffmpeg -v error -y -i $media/a_sdr.mp4 -i $media/b_sdr.mp4 -filter_complex "$scene" \
  -frames:v 60 -c:v libx264 -crf 4 -preset fast "$out/reference.mp4"
compare() { ffmpeg -hide_banner -i "$out/export.mp4" -i "$out/reference.mp4" -lavfi "$1" -f null - 2>&1; }
compare psnr | grep -o "PSNR.*"
score=$(compare libvmaf=n_threads=4 | sed -n 's/.*VMAF score: //p')
echo "VMAF $score"
awk "BEGIN { exit !($score >= 95) }"
