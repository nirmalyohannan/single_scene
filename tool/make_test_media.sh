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
# Stored sideways like phone footage: red is on the left of the stored picture.
[ -f rotated.mp4 ] || {
  ffmpeg -v error -y -f lavfi -i "color=red:s=160x180:r=30:d=1" -f lavfi -i "color=blue:s=160x180:r=30:d=1" \
    -filter_complex "hstack,scale=out_color_matrix=bt709:out_range=tv" -c:v libx264 -crf 8 -pix_fmt yuv420p $tags stored.mp4
  ffmpeg -v error -display_rotation:v:0 -90 -i stored.mp4 -c copy rotated.mp4
  rm stored.mp4
}
# 1 kHz for two seconds, then 400 Hz, at 44.1 kHz.
[ -f tone.mp4 ] || ffmpeg -v error -f lavfi -i "color=gray:s=320x240:r=30:d=3" \
  -f lavfi -i "aevalsrc='0.125*sin(2*PI*t*if(lt(t,2),1000,400))':s=44100:d=3" \
  -c:v libx264 -crf 12 -pix_fmt yuv420p -c:a aac -b:a 192k tone.mp4
# Frame N has luma 20 + 3 * N, with B-frames and a keyframe each second.
[ -f counter.mp4 ] || ffmpeg -v error -f lavfi -i "color=gray:s=320x240:r=30:d=2,format=yuv420p,geq=lum='20+3*N':cb=128:cr=128" \
  -c:v libx264 -crf 1 -g 30 -bf 2 -pix_fmt yuv420p -color_range tv counter.mp4
# A sentence, then another from 5 s on. The voice comes with macOS.
[ -f speech.mp4 ] || {
  say -v Samantha -o one.aiff "Good morning everyone and welcome to the show."
  say -v Samantha -o two.aiff "The second sentence starts after a pause."
  ffmpeg -v error -i one.aiff -i two.aiff -filter_complex \
    "[0]apad=whole_dur=5[a];[1]apad=whole_dur=3[b];[a][b]concat=n=2:v=0:a=1" -ar 48000 -c:a aac -b:a 128k speech.mp4
  rm one.aiff two.aiff
}
# The same red stored with three matrices. Only the matrix is stated in the file.
red() {
  [ -f "red_$1.mp4" ] || ffmpeg -v error -f lavfi -i "color=0xC81E1E:s=$2:r=30:d=0.5,format=gbrp" \
    -vf "scale=out_color_matrix=$1:out_range=tv,format=yuv420p" \
    -c:v libx264 -crf 4 -colorspace "$1" -color_range tv "red_$1.mp4"
}
red bt709 320x240
red smpte170m 1280x960
red bt2020nc 320x240
