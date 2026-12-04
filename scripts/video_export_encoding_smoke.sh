#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUTPUT_DIR="$ROOT_DIR/.build/video-export-encoding-smoke"
CORE_DIR="$OUTPUT_DIR/core"
FFMPEG="${FFMPEG:-$ROOT_DIR/vendor/ffmpeg/macos-arm64/ffmpeg}"
mkdir -p "$CORE_DIR" "$OUTPUT_DIR/renders"

xcrun swiftc \
  -target arm64-apple-macos14.0 \
  -emit-library \
  -emit-module \
  -module-name InOutCore \
  -emit-module-path "$CORE_DIR/InOutCore.swiftmodule" \
  -framework AVFoundation \
  -framework CoreMedia \
  -framework CoreVideo \
  "$ROOT_DIR"/src-core/*.swift \
  -o "$CORE_DIR/libInOutCore.dylib"

xcrun swiftc \
  -target arm64-apple-macos14.0 \
  -parse-as-library \
  -I "$CORE_DIR" \
  -L "$CORE_DIR" \
  -lInOutCore \
  -framework AppKit \
  -framework AVFoundation \
  -framework Combine \
  -framework SwiftUI \
  -framework UniformTypeIdentifiers \
  "$ROOT_DIR/src/AppCoreTypes.swift" \
  "$ROOT_DIR/src/VideoExportEncodingPolicy.swift" \
  "$ROOT_DIR/scripts/video_export_encoding_smoke.swift" \
  -o "$OUTPUT_DIR/video-export-encoding-smoke"

DYLD_LIBRARY_PATH="$CORE_DIR" "$OUTPUT_DIR/video-export-encoding-smoke"

if [[ ! -x "$FFMPEG" ]]; then
  echo "Video export encoding smoke test requires ffmpeg: $FFMPEG" >&2
  exit 1
fi
FFMPEG="${FFMPEG:a}"

render() {
  local name="$1"
  local extension="$2"
  shift 2
  "$FFMPEG" \
    -y \
    -hide_banner \
    -loglevel error \
    -f lavfi \
    -i "testsrc2=size=320x180:rate=30:duration=0.35" \
    -an \
    "$@" \
    -pix_fmt yuv420p \
    -b:v 500k \
    "$OUTPUT_DIR/renders/$name.$extension"
}

render h264-hardware mp4 \
  -c:v h264_videotoolbox -prio_speed true
render hevc-hardware mov \
  -c:v hevc_videotoolbox -prio_speed true
render h264-balanced mp4 \
  -c:v libx264 -preset veryfast
render hevc-balanced mov \
  -c:v libx265 -preset faster
render vp9-fast webm \
  -c:v libvpx-vp9 -deadline realtime -cpu-used 7 -row-mt 1
render vp9-balanced webm \
  -c:v libvpx-vp9 -deadline good -cpu-used 5 -row-mt 1

# Use a source with A/53 captions, which VideoToolbox can corrupt when
# forwarding them into the staged clip.
render a53-source h264 -c:v libx264 -x264-params aud=1
python3 - "$OUTPUT_DIR/renders/a53-source.h264" "$OUTPUT_DIR/renders/a53-captioned.h264" <<'PY'
from pathlib import Path
import re
import sys

parts = re.split(rb"(\x00\x00(?:\x00)?\x01)", Path(sys.argv[1]).read_bytes())
assert parts[0] == b""
# Registered ITU-T T.35 user data with one CEA-608 caption pair.
payload = bytes.fromhex("b5 00 31 47 41 39 34 03 41 ff fc 94 2c ff")
sei = b"\x00\x00\x00\x01\x06\x04" + bytes([len(payload)]) + payload + b"\x80"
output = bytearray()
for start_code, unit in zip(parts[1::2], parts[2::2]):
    if unit[0] & 31 in (1, 5):
        output.extend(sei)
    output.extend(start_code + unit)
Path(sys.argv[2]).write_bytes(output)
PY

"$FFMPEG" -y -hide_banner -loglevel error \
  -i "$OUTPUT_DIR/renders/a53-captioned.h264" -an \
  -c:v h264_videotoolbox -a53cc 0 -pix_fmt yuv420p -b:v 500k \
  "$OUTPUT_DIR/renders/webm-caption-stage.mkv"

cat > "$OUTPUT_DIR/renders/captions.srt" <<'SRT'
1
00:00:00,000 --> 00:00:00,350
Transcript captions
SRT

(
  cd "$OUTPUT_DIR/renders"
  "$FFMPEG" -y -hide_banner -loglevel error -xerror -abort_on empty_output_stream \
    -i webm-caption-stage.mkv -map 0:v:0 -vf subtitles=captions.srt \
    -c:v libvpx-vp9 -deadline good -cpu-used 5 -row-mt 1 \
    -pix_fmt yuv420p -b:v 500k webm-caption-final.webm
)

echo "Video export encoder launch smoke test passed."
