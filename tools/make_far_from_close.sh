#!/usr/bin/env bash
# A class whose distant take came out as a clipped tick gets its far report from the close one:
# high end rolled off, two slapback echoes, a one second tail. Run after make_weapon_stock.py.
# Usage: make_far_from_close.sh <class> (magnum)
set -euo pipefail
cls=${1:?weapon class}
dir="$(dirname "$0")/../addons/gs_audio/stock/weapons"
tmp=$(mktemp --suffix=.wav); trap 'rm -f "$tmp"' EXIT
peak() { ffmpeg -nostats -i "$1" -af volumedetect -f null - 2>&1 | awk '/max_volume/{print $5}'; }
for far in "$dir/${cls}"_far_*.ogg; do
  i=${far##*_}
  ffmpeg -v error -y -i "$dir/${cls}_fire_$i" -af "lowpass=f=2600,lowpass=f=4000,highpass=f=60,aecho=0.9:0.8:90|170:0.25|0.15,afade=t=out:st=0.75:d=0.3,atrim=0:1.05" "$tmp"
  gain=$(python3 -c "print($(peak "$far") - ($(peak "$tmp")))")
  ffmpeg -v error -y -i "$tmp" -af "volume=${gain}dB" -c:a libvorbis -q:a 4 "$far"
done
