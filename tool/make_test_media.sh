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
# Four grey bars in 10 bits, as these video levels, with one kind of HDR stated.
bars() {
  [ -f "$1.mp4" ] || ffmpeg -v error -f lavfi -i "color=gray:s=640x480:r=30:d=1,format=yuv420p10le,geq=lum='if(lt(X,160),$3,if(lt(X,320),$4,if(lt(X,480),$5,$6)))':cb=512:cr=512" \
    -c:v libx265 -crf 4 -preset fast -pix_fmt yuv420p10le -tag:v hvc1 \
    -x265-params "log-level=error:colorprim=bt2020:transfer=$2:colormatrix=bt2020nc:range=limited" \
    -color_primaries bt2020 -color_trc "$2" -colorspace bt2020nc -color_range tv "$1.mp4"
}
# 50, 75 and 100 % of HLG, and black.
bars bars_hlg arib-std-b67 502 721 940 64
# 100, 203 and 1000 nits in PQ, and black.
bars bars_pq smpte2084 509 573 723 64
# 18 % and 90 % grey in O-Log, and black.
bars bars_olog bt709 493 685 64 64
# Moving detail in 4K, like phone footage, with sound: to measure speed.
[ -f uhd.mp4 ] || ffmpeg -v error -f lavfi -i "testsrc2=s=3840x2160:r=60:d=4" -f lavfi -i "sine=440:r=48000:d=4" \
  -vf "noise=alls=8:allf=t,format=yuv420p10le,setparams=color_primaries=bt2020:color_trc=arib-std-b67:colorspace=bt2020nc:range=tv" -c:v hevc_videotoolbox -profile:v main10 -b:v 60M -tag:v hvc1 \
  -color_primaries bt2020 -color_trc arib-std-b67 -colorspace bt2020nc -color_range tv -c:a aac uhd.mp4
# A ground that moves to the left and a patch that moves to the right, at 60 frames per second,
# and the same with every other frame left out: to measure smooth slow motion.
[ -f glide.mp4 ] || {
  ffmpeg -v error -y -f lavfi -i "nullsrc=s=960x360:r=1:d=1,format=gray,geq=lum='random(1)*255',gblur=sigma=4,normalize" -frames:v 1 ground.png
  ffmpeg -v error -y -f lavfi -i "nullsrc=s=160x120:r=1:d=1,format=gray,geq=lum='random(7)*255',gblur=sigma=3,normalize" -frames:v 1 patch.png
  for step in 1 2; do
    ffmpeg -v error -loop 1 -r 60 -i ground.png -loop 1 -r 60 -i patch.png -filter_complex \
      "[0]format=yuv420p,crop=640:360:x='4*n':y=0:exact=1[g];[1]format=yuv420p,eq=brightness=0.15[p];[g][p]overlay=x='100+6*n':y=120,select='not(mod(n,$step))',setpts=N/(60/$step)/TB" \
      -t 1 -r $((60 / step)) -c:v libx264 -crf 8 -pix_fmt yuv420p "glide$([ $step = 1 ] && echo _all).mp4"
  done
  rm ground.png patch.png
}
