#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUTPUT_DIR="$ROOT_DIR/.build/timeline-waveform-smoke"
FFMPEG="${FFMPEG:-$(command -v ffmpeg)}"
mkdir -p "$OUTPUT_DIR"

# Quarter-scale stereo with opposite polarity, silence, a one-frame peak
# on the right channel, and a half-scale signal above the old preview bandwidth.
"$FFMPEG" -v error -y -f lavfi -i \
  'aevalsrc=if(lt(n\,12000)\,0.25\,0)|if(lt(n\,12000)\,-0.25\,if(eq(n\,30001)\,-1\,if(gte(n\,36000)\,0.5*sin(PI*n/2)\,0))):s=48000:d=1' \
  -c:a pcm_f32le "$OUTPUT_DIR/peaks.wav"
"$FFMPEG" -v error -y -i "$OUTPUT_DIR/peaks.wav" -af volume=-12dB -c:a pcm_f32le "$OUTPUT_DIR/quiet.wav"

xcrun swiftc -target arm64-apple-macos14.0 -parse-as-library \
  "$ROOT_DIR/src/TimelineWaveform.swift" "$ROOT_DIR/scripts/timeline_waveform_smoke.swift" \
  -o "$OUTPUT_DIR/timeline-waveform-smoke"
"$OUTPUT_DIR/timeline-waveform-smoke" "$FFMPEG" "$OUTPUT_DIR"
