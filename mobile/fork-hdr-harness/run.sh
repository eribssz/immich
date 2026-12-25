#!/usr/bin/env bash
# Installs the test and its photos on the running emulator, and shows what it measured.
set -euo pipefail
cd "$(dirname "$0")"
app=fork.hdr.harness
adb install -r build/outputs/apk/debug/fork-hdr-harness-debug.apk
adb install -r build/outputs/apk/androidTest/debug/fork-hdr-harness-debug-androidTest.apk
adb shell run-as $app mkdir -p files
adb push /tmp/photos.tar /data/local/tmp/photos.tar
adb shell "cat /data/local/tmp/photos.tar | run-as $app tar xf - -C files"
adb logcat -c
adb shell am instrument -w $app.test/androidx.test.runner.AndroidJUnitRunner | tee result.txt
adb logcat -d -s FORKHDR AndroidRuntime ImageDecoder BitmapFactory skia Bitmap
grep -q '^OK (' result.txt
