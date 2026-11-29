#!/bin/zsh
# Regenerate docs/media/demo.gif: renders the live prompter (simulated speaker, welcome script) to frames,
# then composites them on a soft background with ffmpeg. Usage: scripts/demo-gif.sh [seconds]
set -euo pipefail
cd "$(dirname "$0")/.."
SECONDS_LEN=${1:-22}
FRAMES=$(mktemp -d)
trap 'rm -rf "$FRAMES"' EXIT
scripts/bundle.sh release
build/Halo.app/Contents/MacOS/Halo --demo --record-demo="$FRAMES" --record-seconds="$SECONDS_LEN" --record-fps=20
read W H < <(sips -g pixelWidth -g pixelHeight "$FRAMES/frame-0000.png" | awk '/pixel/{print $2}' | xargs)
BW=$((W + 232))
ffmpeg -y -loglevel error \
  -f lavfi -i "gradients=s=${BW}x${H}:c0=0x3a4a6b:c1=0x8a6a8f:x0=0:y0=0:x1=${BW}:y1=${H}:d=${SECONDS_LEN}:r=20" \
  -framerate 20 -i "$FRAMES/frame-%04d.png" \
  -filter_complex "[0][1]overlay=(W-w)/2:0:shortest=1,fps=12,scale=900:-1:flags=lanczos,split[a][b];[a]drawbox=x=0:y=0:w=48:h=48:color=0xFF3B2F:t=fill,palettegen=max_colors=112:stats_mode=full[p];[b][p]paletteuse=dither=bayer:bayer_scale=5:diff_mode=rectangle" \
  docs/media/demo.gif
echo "Wrote docs/media/demo.gif ($(du -h docs/media/demo.gif | cut -f1))"
