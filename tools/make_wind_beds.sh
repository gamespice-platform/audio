#!/usr/bin/env bash
# Builds the daytime wind beds from the CC0 park wind recording by Thimras
# (https://opengameart.org/content/park-ambiences). Usage: make_wind_beds.sh <dir with park_ambience_wind.wav>
# High-passed, so what is left is air and leaves rather than the low rumble of wind on a microphone.
set -euo pipefail
src=${1:?directory with park_ambience_wind.wav}
moods="$(dirname "$0")/../addons/gs_audio/stock/moods"
amb="$(dirname "$0")/../addons/gs_audio/stock/ambience"
bed() { # out start seconds highpass_hz lufs channels quality
  local tmp; tmp=$(mktemp -d)
  ffmpeg -v error -y -ss "$2" -t "$3" -i "$src/park_ambience_wind.wav" -ac "$6" -ar 44100 \
    -af "highpass=f=$4,highpass=f=$4,highshelf=f=2500:g=3,lowpass=f=11000" "$tmp/seg.wav"
  # Tail crossfaded into the head, so the file loops with no seam.
  ffmpeg -v error -y -ss 4 -i "$tmp/seg.wav" -c copy "$tmp/a.wav"
  ffmpeg -v error -y -t 4 -i "$tmp/seg.wav" -c copy "$tmp/b.wav"
  ffmpeg -v error -y -i "$tmp/a.wav" -i "$tmp/b.wav" -filter_complex "acrossfade=d=4:c1=qsin:c2=qsin" "$tmp/loop.wav"
  local lufs; lufs=$(ffmpeg -nostats -i "$tmp/loop.wav" -af ebur128 -f null - 2>&1 | awk '/I:/{v=$2} END{print v}')
  local gain; gain=$(python3 -c "print($5 - ($lufs))")
  ffmpeg -v error -y -i "$tmp/loop.wav" -af "volume=${gain}dB,alimiter=limit=0.7:level=disabled" -c:a libvorbis -q:a "$7" "$1"
  rm -rf "$tmp"
}
mkdir -p "$moods/open_air"
bed "$moods/open_air/breeze_a.ogg" 62 48 110 -30 2 3
bed "$moods/open_air/breeze_b.ogg" 126 41 260 -34 2 3
bed "$moods/outdoor_night/wind.ogg" 30 44 90 -34 2 3
bed "$moods/snow_wind/wind_c.ogg" 196 44 90 -34 2 3
bed "$amb/amb_wind.ogg" 100 40 110 -25 1 2
