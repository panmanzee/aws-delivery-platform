#!/usr/bin/env bash
# Stitch recorded terminal MP4s and UI PNGs into docs/demo/delivery.gif (<= 45 s, <= 8 MB, 1200 px wide, loops).
set -euo pipefail

FRAMES_DIR=${1:-/root/.cache/adp-demo/frames}
OUT_GIF=${2:-docs/demo/delivery.gif}
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

FONT=/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf
[ -f "$FONT" ] || FONT=/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf

norm_video() {
  local in="$1" out="$2" target_max="$3" label="$4"
  local dur factor
  printf '%s' "$label" > "$WORK/label.txt"
  dur=$(ffprobe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 "$in")
  factor=$(python3 -c "d=float('$dur'); m=float('$target_max'); print(f'{m/d:.4f}' if d > m else '1.0')")
  ffmpeg -y -i "$in" -vf "setpts=${factor}*PTS,fps=10,scale=1200:764:flags=lanczos,pad=1200:800:0:36:color=#1a1b26,drawtext=fontfile=${FONT}:textfile=${WORK}/label.txt:expansion=none:fontcolor=#7aa2f7:fontsize=18:x=20:y=9" \
    -c:v libx264 -pix_fmt yuv420p -an "$out" >/dev/null 2>&1
}

norm_image() {
  local in="$1" out="$2" dur="$3" label="$4"
  printf '%s' "$label" > "$WORK/label.txt"
  ffmpeg -y -loop 1 -t "$dur" -i "$in" \
    -vf "fps=10,scale=1200:764:flags=lanczos,pad=1200:800:0:36:color=#1a1b26,drawtext=fontfile=${FONT}:textfile=${WORK}/label.txt:expansion=none:fontcolor=#7aa2f7:fontsize=18:x=20:y=9" \
    -c:v libx264 -pix_fmt yuv420p -an "$out" >/dev/null 2>&1
}

norm_video "$FRAMES_DIR/01-baseline.mp4"       "$WORK/01.mp4" 5.5 "1. Baseline: kind + Argo CD Synced/Healthy + Prometheus 0% errors"
norm_image "$FRAMES_DIR/02-argocd-healthy.png" "$WORK/02.mp4" 3.5 "2. Argo CD UI (port-forward): delivery-api Synced & Healthy"
norm_video "$FRAMES_DIR/03-fault.mp4"          "$WORK/03.mp4" 5.5 "3. Fault drill: commit FAULT_ERROR_PERCENT=50 & Argo CD rollout"
norm_video "$FRAMES_DIR/04-firing.mp4"         "$WORK/04.mp4" 4.5 "4. Error drill script: error ratio > 7.2%, AvailabilityFastBurn firing"
norm_image "$FRAMES_DIR/05-grafana-firing.png" "$WORK/05.mp4" 4.5 "5. Grafana SLO dashboard: 500s spike & 5m error ratio passes 40% (release fails 50% of requests)"
norm_image "$FRAMES_DIR/06-prom-firing.png"    "$WORK/06.mp4" 3.5 "6. Prometheus Alerts UI: AvailabilityFastBurn FIRING (severity=page)"
norm_video "$FRAMES_DIR/07-rollback.mp4"       "$WORK/07.mp4" 5.0 "7. Rollback: git revert HEAD & Argo CD syncs clean revision"
norm_video "$FRAMES_DIR/08-recovered.mp4"      "$WORK/08.mp4" 4.0 "8. Drill check: FAULT_ERROR_PERCENT removed, AvailabilityFastBurn cleared"
norm_image "$FRAMES_DIR/09-grafana-ok.png"     "$WORK/09.mp4" 3.5 "9. Grafana SLO dashboard: error ratio falling back toward 0%"
norm_image "$FRAMES_DIR/10-argocd-ok.png"      "$WORK/10.mp4" 3.5 "10. Argo CD UI: rolled back commit Synced & Healthy"

cat > "$WORK/list.txt" <<EOF
file '$WORK/01.mp4'
file '$WORK/02.mp4'
file '$WORK/03.mp4'
file '$WORK/04.mp4'
file '$WORK/05.mp4'
file '$WORK/06.mp4'
file '$WORK/07.mp4'
file '$WORK/08.mp4'
file '$WORK/09.mp4'
file '$WORK/10.mp4'
EOF

ffmpeg -y -f concat -safe 0 -i "$WORK/list.txt" -c copy "$WORK/joined.mp4" >/dev/null 2>&1
joined_dur=$(ffprobe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 "$WORK/joined.mp4")
echo "Joined duration: ${joined_dur}s"

mkdir -p "$(dirname "$OUT_GIF")"
for colors in 192 128 96; do
  ffmpeg -y -i "$WORK/joined.mp4" -vf "fps=10,palettegen=max_colors=${colors}:stats_mode=diff" "$WORK/palette.png" >/dev/null 2>&1
  ffmpeg -y -i "$WORK/joined.mp4" -i "$WORK/palette.png" -lavfi "fps=10,paletteuse=dither=bayer:bayer_scale=3" -loop 0 "$OUT_GIF" >/dev/null 2>&1
  sz=$(stat -c%s "$OUT_GIF")
  echo "Built $OUT_GIF (${sz} bytes, max_colors=${colors})"
  if [ "$sz" -le 8000000 ]; then
    break
  fi
done
