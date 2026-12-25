#!/bin/sh
# Creates the clips used by the Android export test. They are not in Git.
set -e
cd "$(dirname "$0")/../android/app/src/androidTest"
mkdir -p assets && cd assets
tags="-colorspace bt709 -color_primaries bt709 -color_trc bt709 -color_range tv"
[ -f a_sdr.mp4 ] || ffmpeg -v error -f lavfi -i "testsrc2=s=1920x1080:r=30:d=4" \
  -vf scale=out_color_matrix=bt709:out_range=tv -c:v libx264 -crf 8 -pix_fmt yuv420p $tags a_sdr.mp4
[ -f b_sdr.mp4 ] || ffmpeg -v error -f lavfi -i "mandelbrot=s=1280x720:r=30" -t 4 \
  -vf scale=out_color_matrix=bt709:out_range=tv -c:v libx264 -crf 8 -pix_fmt yuv420p $tags b_sdr.mp4
