#!/usr/bin/env bash
set -euo pipefail

# Real Simultaneous Multi-Camera SRT + VideoToolbox Benchmark
# Measures actual CPU%, aggregate RSS MB, thermal state, per-stream speed/FPS, and aggregate throughput.

OUT_DIR="${1:-/Users/abdulrahmansalimalhamodi/.gemini/antigravity/brain/596fe795-eb4e-4c91-ac43-13df12dbad00/scratch/v3_bench}"
mkdir -p "$OUT_DIR"

DURATION=15
SRC_1080="$OUT_DIR/src_1080p30.mp4"
SRC_4K="$OUT_DIR/src_4k30.mp4"

echo "=== Host Hardware & Thermal Baseline ==="
sysctl -n machdep.cpu.brand_string
echo "CPUs: $(sysctl -n hw.ncpu) | RAM_GB: $(( $(sysctl -n hw.memsize) / 1024 / 1024 / 1024 ))"
pmset -g therm || true

if [[ ! -f "$SRC_1080" ]]; then
  echo "Preparing 1080p30 HEVC source clip (1.5 Mbps motion pattern)..."
  ffmpeg -y -f lavfi -i "testsrc2=size=1920x1080:rate=30" -f lavfi -i "sine=frequency=440:sample_rate=48000" \
    -t 5 -c:v hevc_videotoolbox -b:v 2500k -c:a aac -b:a 128k "$SRC_1080" >/dev/null 2>&1
fi

if [[ ! -f "$SRC_4K" ]]; then
  echo "Preparing 4K30 HEVC source clip (6 Mbps motion pattern)..."
  ffmpeg -y -f lavfi -i "testsrc2=size=3840x2160:rate=30" -f lavfi -i "sine=frequency=440:sample_rate=48000" \
    -t 5 -c:v hevc_videotoolbox -b:v 6000k -c:a aac -b:a 128k "$SRC_4K" >/dev/null 2>&1
fi

run_matrix() {
  local TIER="$1"
  local CAMS="$2"
  local SRC="$3"
  local BASE_PORT="$4"

  echo ""
  echo "============================================================"
  echo "BENCHMARK: $TIER — $CAMS Simultaneous Cameras (${DURATION}s)"
  echo "============================================================"

  local -a RECV_PIDS=()
  local -a SEND_PIDS=()

  for i in $(seq 1 "$CAMS"); do
    local PORT=$((BASE_PORT + (i - 1) * 2))
    local RLOG="$OUT_DIR/${TIER}_${CAMS}c_recv_${i}.log"
    local SLOG="$OUT_DIR/${TIER}_${CAMS}c_send_${i}.log"
    rm -f "$RLOG" "$SLOG"

    # Real receiver simulating Video Wall / Studio ingest: SRT listener -> VideoToolbox HW decode -> scale 640x360 MJPEG null sink
    ffmpeg -nostdin -y -hwaccel videotoolbox -fflags nobuffer -flags low_delay \
      -i "srt://127.0.0.1:${PORT}?mode=listener&latency=50000" \
      -t "$DURATION" -vf "scale=640:-2" -r 15 -f image2pipe -vcodec mjpeg /dev/null </dev/null >"$RLOG" 2>&1 &
    RECV_PIDS+=($!)
  done

  sleep 0.9

  for i in $(seq 1 "$CAMS"); do
    local PORT=$((BASE_PORT + (i - 1) * 2))
    local SLOG="$OUT_DIR/${TIER}_${CAMS}c_send_${i}.log"
    ffmpeg -nostdin -y -stream_loop -1 -re -i "$SRC" -t "$DURATION" \
      -c copy -f mpegts "srt://127.0.0.1:${PORT}?streamid=obscam&latency=50000&connect_timeout=5000" </dev/null >"$SLOG" 2>&1 &
    SEND_PIDS+=($!)
  done

  local MAX_RECV_RSS_KB=0
  local MAX_SEND_RSS_KB=0
  local PEAK_RECV_CPU="0"

  for _ in $(seq 1 12); do
    local ANY_ALIVE=0
    local SUM_R_RSS=0
    local SUM_R_CPU=0
    local SUM_S_RSS=0
    for pid in "${RECV_PIDS[@]}"; do
      if kill -0 "$pid" 2>/dev/null; then
        ANY_ALIVE=1
        local STATS
        STATS=$(ps -o rss=,pcpu= -p "$pid" 2>/dev/null || echo "0 0")
        local R_RSS=$(echo "$STATS" | awk '{print int($1)}')
        local R_CPU=$(echo "$STATS" | awk '{print $2}')
        SUM_R_RSS=$((SUM_R_RSS + ${R_RSS:-0}))
        SUM_R_CPU=$(awk -v a="$SUM_R_CPU" -v b="${R_CPU:-0}" 'BEGIN {printf "%.1f", a + b}')
      fi
    done
    for pid in "${SEND_PIDS[@]}"; do
      if kill -0 "$pid" 2>/dev/null; then
        ANY_ALIVE=1
        local S_RSS
        S_RSS=$(ps -o rss= -p "$pid" 2>/dev/null | tr -d ' ' || echo 0)
        SUM_S_RSS=$((SUM_S_RSS + ${S_RSS:-0}))
      fi
    done
    [[ "$SUM_R_RSS" -gt "$MAX_RECV_RSS_KB" ]] && MAX_RECV_RSS_KB=$SUM_R_RSS
    [[ "$SUM_S_RSS" -gt "$MAX_SEND_RSS_KB" ]] && MAX_SEND_RSS_KB=$SUM_S_RSS
    PEAK_RECV_CPU=$(awk -v a="$PEAK_RECV_CPU" -v b="$SUM_R_CPU" 'BEGIN {print (b+0 > a+0) ? b : a}')
    [[ "$ANY_ALIVE" -eq 0 ]] && break
    sleep 1
  done

  for pid in "${RECV_PIDS[@]}" "${SEND_PIDS[@]}"; do
    wait "$pid" || true
  done

  local TOTAL_KBPS=0
  local FAILED=0
  local MIN_SPEED="99.0"
  for i in $(seq 1 "$CAMS"); do
    local SLOG="$OUT_DIR/${TIER}_${CAMS}c_send_${i}.log"
    local RLOG="$OUT_DIR/${TIER}_${CAMS}c_recv_${i}.log"
    local SLINE RLINE
    SLINE=$(grep -E "speed=" "$SLOG" | tail -n 1 || true)
    RLINE=$(grep -E "speed=" "$RLOG" | tail -n 1 || true)
    if [[ -z "$SLINE" || -z "$RLINE" ]]; then
      FAILED=$((FAILED + 1))
      echo "  Cam $i: FAILED (missing transfer summary)"
      grep -iE "error|failed|timeout" "$SLOG" "$RLOG" | head -n 3 || true
    else
      local SPD KBPS RFPS
      SPD=$(echo "$SLINE" | sed -nE 's/.*speed=([0-9.]+)x.*/\1/p' | head -n 1)
      KBPS=$(echo "$SLINE" | sed -nE 's/.*bitrate= *([0-9.]+)kbits\/s.*/\1/p' | head -n 1)
      RFPS=$(echo "$RLINE" | sed -nE 's/.*fps= *([0-9.]+).*/\1/p' | head -n 1)
      TOTAL_KBPS=$(awk -v a="$TOTAL_KBPS" -v b="${KBPS:-0}" 'BEGIN {printf "%.1f", a + b}')
      MIN_SPEED=$(awk -v a="$MIN_SPEED" -v b="${SPD:-0}" 'BEGIN {print (b+0 < a+0) ? b : a}')
      echo "  Cam $i: SendSpeed=${SPD:-?}x Bitrate=${KBPS:-?}kbps | DecodeFPS=${RFPS:-?}"
    fi
  done

  local TOTAL_MBPS
  TOTAL_MBPS=$(awk -v k="$TOTAL_KBPS" 'BEGIN {printf "%.2f", k / 1000.0}')
  echo "SUMMARY [$TIER x$CAMS]: Failed=$FAILED/$CAMS | MinSpeed=${MIN_SPEED}x | TotalThroughput=${TOTAL_MBPS} Mbps | PeakRecvCPU=${PEAK_RECV_CPU}% | PeakRecvRAM=$((MAX_RECV_RSS_KB / 1024)) MB | PeakSendRAM=$((MAX_SEND_RSS_KB / 1024)) MB"
}

for N in 2 4 6 8; do
  run_matrix "1080p30" "$N" "$SRC_1080" $((19300 + N * 20))
done

for N in 2 4 6 8; do
  run_matrix "4K30" "$N" "$SRC_4K" $((19500 + N * 20))
done

echo ""
echo "============================================================"
echo "ISOLATION TEST: 4-Cam Live with Single-Cam Drop & Reconnect"
echo "============================================================"
declare -a ISO_RECV=()
declare -a ISO_SEND=()
for i in 1 3 4; do
  P=$((19800 + i * 2))
  ffmpeg -nostdin -y -i "srt://127.0.0.1:${P}?mode=listener&latency=50000" -c copy -t 10 "$OUT_DIR/iso_${i}.ts" </dev/null >/dev/null 2>&1 &
  ISO_RECV+=($!)
done
sleep 0.5
for i in 1 3 4; do
  P=$((19800 + i * 2))
  ffmpeg -nostdin -y -stream_loop -1 -re -i "$SRC_1080" -t 10 -c copy -f mpegts "srt://127.0.0.1:${P}?streamid=obscam&latency=50000" </dev/null >/dev/null 2>&1 &
  ISO_SEND+=($!)
done
# Cam 2 runs Phase A (3s), drops (1.5s), reconnects Phase B (4s)
ffmpeg -nostdin -y -i "srt://127.0.0.1:19804?mode=listener&latency=50000" -c copy -t 3 "$OUT_DIR/iso_2a.ts" </dev/null >/dev/null 2>&1 &
P2R=$!
sleep 0.4
ffmpeg -nostdin -y -stream_loop -1 -re -i "$SRC_1080" -t 3 -c copy -f mpegts "srt://127.0.0.1:19804?streamid=obscam&latency=50000" </dev/null >/dev/null 2>&1
wait "$P2R" || true
sleep 1.5
ffmpeg -nostdin -y -i "srt://127.0.0.1:19804?mode=listener&latency=50000" -c copy -t 4 "$OUT_DIR/iso_2b.ts" </dev/null >/dev/null 2>&1 &
P2R2=$!
sleep 0.4
ffmpeg -nostdin -y -stream_loop -1 -re -i "$SRC_1080" -t 4 -c copy -f mpegts "srt://127.0.0.1:19804?streamid=obscam&latency=50000" </dev/null >/dev/null 2>&1
wait "$P2R2" || true
for pid in "${ISO_RECV[@]}" "${ISO_SEND[@]}"; do wait "$pid" || true; done

echo "Iso bytes -> Cam1=$(wc -c < "$OUT_DIR/iso_1.ts") Cam2A=$(wc -c < "$OUT_DIR/iso_2a.ts") Cam2B=$(wc -c < "$OUT_DIR/iso_2b.ts") Cam3=$(wc -c < "$OUT_DIR/iso_3.ts") Cam4=$(wc -c < "$OUT_DIR/iso_4.ts")"
echo "=== Post-Benchmark Thermal State ==="
pmset -g therm || true
