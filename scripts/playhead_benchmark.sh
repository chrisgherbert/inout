#!/usr/bin/env zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT_DIR/dist/In-Out.app"
APP_EXE="$APP/Contents/MacOS/BulwarkVideoTools"
ARTIFACT_DIR="$ROOT_DIR/.artifacts/playhead-benchmark"
FIXTURE_DIR="$ARTIFACT_DIR/fixtures"
DEFAULT_FIXTURE="$FIXTURE_DIR/playhead-benchmark-fixture.mp4"
DEFAULT_OUTPUT="$ARTIFACT_DIR/latest.json"
DEFAULT_PROGRESS="$ARTIFACT_DIR/latest.progress.json"
DEFAULT_SAMPLE="$ARTIFACT_DIR/latest.sample.txt"

MEDIA_PATH=""
OUTPUT_PATH="$DEFAULT_OUTPUT"
PROGRESS_PATH="$DEFAULT_PROGRESS"
BASELINE_PATH=""
SAMPLE_PATH="$DEFAULT_SAMPLE"
SCENARIOS="slow_drag,fast_scrub,back_and_forth,edge_auto_pan,transcript_playback"
TRANSCRIPT_STRESS=""
COMPLETED_TRANSCRIPT=""
PLAYBACK_DURATION=""
DISABLE_TRANSCRIPT_FOLLOW=0
DISABLE_TRANSCRIPT_ACTIVE_ROW=0
DISABLE_TRANSCRIPT_BATCHING=0
TIMEOUT_SECONDS=120
SHOULD_BUILD=1
MAX_ATTEMPTS=2

usage() {
  cat <<USAGE
Usage: $(basename "$0") [options]

Options:
  --media PATH         Use an existing media file instead of the generated fixture.
  --output PATH        Write benchmark JSON to PATH.
  --baseline PATH      Compare the run against an existing benchmark JSON.
  --scenarios CSV      Override scenarios (comma-separated).
                       Use timeline_zoom,timeline_pan for viewport performance.
                       Use thumbnail_traversal to sample memory across a long file.
  --transcript-stress N
                       Simulate transcript preview updates at N segments/sec during the run.
  --completed-transcript N
                       Preload a completed transcript containing N segments.
  --playback-duration SECONDS
                       Override the transcript playback scenario duration.
  --disable-transcript-follow
                       Highlight active transcript rows without scrolling the table.
  --disable-transcript-active-row
                       Keep the transcript active row fixed during playback.
  --disable-transcript-batching
                       Benchmark with preview segments published immediately instead of batched.
  --timeout SECONDS    Benchmark timeout. Default: ${TIMEOUT_SECONDS}
  --skip-build         Reuse the existing app build.
  --help               Show this help.
USAGE
}

absolute_path() {
  python3 -c 'import pathlib,sys; print(pathlib.Path(sys.argv[1]).expanduser().resolve())' "$1"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --media)
      MEDIA_PATH="$2"
      shift 2
      ;;
    --output)
      OUTPUT_PATH="$2"
      PROGRESS_PATH="$(python3 -c 'import pathlib,sys; print(pathlib.Path(sys.argv[1]).with_suffix(".progress.json"))' "$2")"
      SAMPLE_PATH="$(python3 -c 'import pathlib,sys; print(pathlib.Path(sys.argv[1]).with_suffix(".sample.txt"))' "$2")"
      shift 2
      ;;
    --baseline)
      BASELINE_PATH="$2"
      shift 2
      ;;
    --scenarios)
      SCENARIOS="$2"
      shift 2
      ;;
    --transcript-stress)
      TRANSCRIPT_STRESS="$2"
      shift 2
      ;;
    --completed-transcript)
      COMPLETED_TRANSCRIPT="$2"
      shift 2
      ;;
    --playback-duration)
      PLAYBACK_DURATION="$2"
      shift 2
      ;;
    --disable-transcript-follow)
      DISABLE_TRANSCRIPT_FOLLOW=1
      shift
      ;;
    --disable-transcript-active-row)
      DISABLE_TRANSCRIPT_ACTIVE_ROW=1
      shift
      ;;
    --disable-transcript-batching)
      DISABLE_TRANSCRIPT_BATCHING=1
      shift
      ;;
    --timeout)
      TIMEOUT_SECONDS="$2"
      shift 2
      ;;
    --skip-build)
      SHOULD_BUILD=0
      shift
      ;;
    --help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

OUTPUT_PATH="$(absolute_path "$OUTPUT_PATH")"
PROGRESS_PATH="$(absolute_path "$PROGRESS_PATH")"
if [[ -n "$BASELINE_PATH" ]]; then
  BASELINE_PATH="$(absolute_path "$BASELINE_PATH")"
fi

mkdir -p "$ARTIFACT_DIR" "$FIXTURE_DIR"

choose_ffmpeg() {
  local bundled="$APP/Contents/Resources/ffmpeg"
  if [[ -x "$bundled" ]]; then
    echo "$bundled"
    return
  fi
  if command -v ffmpeg >/dev/null 2>&1; then
    command -v ffmpeg
    return
  fi
  echo "ERROR: ffmpeg not found. Build the app first or install ffmpeg." >&2
  exit 1
}

kill_existing_app_instances() {
  local pids
  pids="$(pgrep -f "$APP_EXE" || true)"
  if [[ -n "$pids" ]]; then
    echo "Stopping existing benchmark app process(es)..."
    while IFS= read -r pid; do
      [[ -n "$pid" ]] || continue
      kill "$pid" >/dev/null 2>&1 || true
    done <<< "$pids"
    sleep 1
  fi
}

generate_fixture() {
  local ffmpeg_bin="$1"
  local fixture="$2"
  echo "Generating benchmark fixture at $fixture"
  "$ffmpeg_bin" -y \
    -f lavfi -i "testsrc2=size=1280x720:rate=30" \
    -f lavfi -i "sine=frequency=220:sample_rate=48000:duration=240" \
    -f lavfi -i "anoisesrc=color=pink:sample_rate=48000:duration=240:amplitude=0.10" \
    -filter_complex "[1:a][2:a]amix=inputs=2:weights='1 0.35',volume=0.9[aout]" \
    -map 0:v:0 -map "[aout]" \
    -t 240 \
    -c:v libx264 -preset veryfast -pix_fmt yuv420p \
    -c:a aac -b:a 160k \
    "$fixture" >/dev/null 2>&1
}

capture_sample_if_possible() {
  local pid="$1"
  local sample_path="$2"
  if ! command -v sample >/dev/null 2>&1; then
    return
  fi
  echo "Capturing sample to $sample_path" >&2
  sample "$pid" 1 1 -file "$sample_path" >/dev/null 2>&1 || true
}

if (( SHOULD_BUILD )); then
  echo "Building app (dev)..."
  "$ROOT_DIR/scripts/build_app.sh" dev >/dev/null
fi

if [[ ! -x "$APP_EXE" ]]; then
  echo "ERROR: app executable not found at $APP_EXE" >&2
  exit 1
fi

if [[ -z "$MEDIA_PATH" ]]; then
  if [[ ! -f "$DEFAULT_FIXTURE" ]]; then
    generate_fixture "$(choose_ffmpeg)" "$DEFAULT_FIXTURE"
  fi
  MEDIA_PATH="$DEFAULT_FIXTURE"
fi

MEDIA_PATH="$(absolute_path "$MEDIA_PATH")"

if [[ ! -f "$MEDIA_PATH" ]]; then
  echo "ERROR: media file not found at $MEDIA_PATH" >&2
  exit 1
fi

rm -f "$OUTPUT_PATH"
rm -f "$PROGRESS_PATH"
rm -f "$SAMPLE_PATH"

ATTEMPT=1
while (( ATTEMPT <= MAX_ATTEMPTS )); do
  rm -f "$OUTPUT_PATH" "$PROGRESS_PATH"
  rm -f "$SAMPLE_PATH"
  kill_existing_app_instances

  echo "Running playhead benchmark against $MEDIA_PATH (attempt ${ATTEMPT}/${MAX_ATTEMPTS})"
  app_args=(
    --playhead-benchmark
    --playhead-benchmark-output "$OUTPUT_PATH"
    --playhead-benchmark-progress "$PROGRESS_PATH"
    --playhead-benchmark-scenarios "$SCENARIOS"
  )
  if [[ -n "$TRANSCRIPT_STRESS" ]]; then
    app_args+=(--playhead-benchmark-transcript-stress "$TRANSCRIPT_STRESS")
  fi
  if [[ -n "$COMPLETED_TRANSCRIPT" ]]; then
    app_args+=(--playhead-benchmark-completed-transcript "$COMPLETED_TRANSCRIPT")
  fi
  if [[ -n "$PLAYBACK_DURATION" ]]; then
    app_args+=(--playhead-benchmark-playback-duration "$PLAYBACK_DURATION")
  fi
  if (( DISABLE_TRANSCRIPT_FOLLOW )); then
    app_args+=(--playhead-benchmark-disable-transcript-follow)
  fi
  if (( DISABLE_TRANSCRIPT_ACTIVE_ROW )); then
    app_args+=(--playhead-benchmark-disable-transcript-active-row)
  fi
  if (( DISABLE_TRANSCRIPT_BATCHING )); then
    app_args+=(--playhead-benchmark-disable-transcript-batching)
  fi
  open -n -W -a "$APP" "$MEDIA_PATH" --args "${app_args[@]}" >/dev/null 2>&1 &
  APP_PID=$!

  TIMED_OUT=0
  SECONDS_WAITED=0
  while kill -0 "$APP_PID" 2>/dev/null; do
    if [[ -f "$OUTPUT_PATH" ]]; then
      break
    fi
    if (( SECONDS_WAITED >= TIMEOUT_SECONDS )); then
      TIMED_OUT=1
      break
    fi
    sleep 1
    ((SECONDS_WAITED += 1))
  done

  if (( TIMED_OUT )); then
    echo "Benchmark attempt ${ATTEMPT} timed out after ${TIMEOUT_SECONDS}s" >&2
    if [[ -f "$PROGRESS_PATH" ]]; then
      echo "Last benchmark progress:" >&2
      cat "$PROGRESS_PATH" >&2
    fi
    capture_sample_if_possible "$APP_PID" "$SAMPLE_PATH"
    kill_existing_app_instances
    kill "$APP_PID" >/dev/null 2>&1 || true
    wait "$APP_PID" >/dev/null 2>&1 || true
    if (( ATTEMPT < MAX_ATTEMPTS )); then
      echo "Retrying benchmark..." >&2
      ((ATTEMPT += 1))
      sleep 2
      continue
    fi
    exit 1
  fi

  wait "$APP_PID"

  if [[ -f "$OUTPUT_PATH" ]]; then
    break
  fi

  echo "Benchmark attempt ${ATTEMPT} exited without producing output." >&2
  if [[ -f "$PROGRESS_PATH" ]]; then
    echo "Last benchmark progress:" >&2
    cat "$PROGRESS_PATH" >&2
  fi
  capture_sample_if_possible "$APP_PID" "$SAMPLE_PATH"
  if (( ATTEMPT < MAX_ATTEMPTS )); then
    echo "Retrying benchmark..." >&2
    ((ATTEMPT += 1))
    sleep 2
    continue
  fi
  exit 1
done

if [[ ! -f "$OUTPUT_PATH" ]]; then
  echo "ERROR: benchmark did not produce output at $OUTPUT_PATH" >&2
  exit 1
fi

python3 - "$OUTPUT_PATH" "$BASELINE_PATH" <<'PY'
import json
import math
import pathlib
import sys

output_path = pathlib.Path(sys.argv[1])
baseline_path = pathlib.Path(sys.argv[2]) if len(sys.argv) > 2 and sys.argv[2] else None

with output_path.open() as f:
    data = json.load(f)

baseline = None
if baseline_path and baseline_path.exists():
    with baseline_path.open() as f:
        baseline = json.load(f)


def scenario_map(doc):
    return {item["name"]: item for item in doc.get("scenarios", [])}


def metric(doc):
    scenarios = doc.get("scenarios", [])
    if not scenarios:
        return {}
    def avg(values):
        values = [v for v in values if v is not None]
        return sum(values) / len(values) if values else None
    return {
        "avg_input_to_visual_p95_ms": avg([s.get("inputToVisualLatency", {}).get("p95Ms") if s.get("inputToVisualLatency") else None for s in scenarios]),
        "avg_interactive_seek_completion_p95_ms": avg([s.get("interactiveSeekCompletionLatency", {}).get("p95Ms") if s.get("interactiveSeekCompletionLatency") else None for s in scenarios]),
        "avg_visual_interval_p95_ms": avg([s.get("visualInterval", {}).get("p95Ms") if s.get("visualInterval") else None for s in scenarios]),
        "avg_main_thread_p95_ms": avg([s.get("mainThreadPulse", {}).get("p95Ms") if s.get("mainThreadPulse") else None for s in scenarios]),
        "total_stalls_over_25ms": sum(s.get("mainThreadStallsOver25Ms", 0) for s in scenarios),
        "interactive_seek_completions_per_second": avg([s.get("interactiveSeekCompletions", {}).get("perSecond") for s in scenarios]),
        "interactive_seek_cancelled_count": sum(s.get("interactiveSeekCancelledCount", 0) for s in scenarios),
        "mini_map_per_second": avg([s.get("miniMapBodyEvaluations", {}).get("perSecond") for s in scenarios]),
        "utility_row_per_second": avg([s.get("utilityRowBodyEvaluations", {}).get("perSecond") for s in scenarios]),
        "selection_panel_per_second": avg([s.get("selectionPanelBodyEvaluations", {}).get("perSecond") for s in scenarios]),
        "full_timeline_updates_per_second": avg([s.get("fullTimelineUpdates", {}).get("perSecond") for s in scenarios]),
        "model_writes_per_second": avg([
            (sum(s.get("modelWrites", {}).values()) / max(0.001, s.get("durationMs", 1) / 1000.0))
            for s in scenarios
        ]),
    }


def fmt(value):
    if value is None:
        return "n/a"
    if isinstance(value, int):
        return str(value)
    return f"{value:.2f}"

current_metrics = metric(data)
print(f"Playhead benchmark summary: {output_path}")
print()
for scenario in data.get("scenarios", []):
    latency = scenario.get("inputToVisualLatency") or {}
    scrub_delta = scenario.get("scrubTargetDeltaSeconds") or {}
    seek_completion = scenario.get("interactiveSeekCompletionLatency") or {}
    visual = scenario.get("visualInterval") or {}
    pulse = scenario.get("mainThreadPulse") or {}
    if scenario.get("thumbnailSamples"):
        samples = scenario["thumbnailSamples"]
        footprints = [v["footprintBytes"] / 1048576 for v in samples if "footprintBytes" in v]
        print(
            f"- thumbnail_traversal: {len(samples)} stops, "
            f"{sum(v['loading'] for v in samples)} still loading, "
            f"peak thumbnail layers {max(v['layers'] for v in samples)}, "
            f"peak strip cache {max(v['stripCacheBytes'] for v in samples) / 1048576:.2f} MiB, "
            f"peak sampled app footprint {fmt(max(footprints, default=None))} MiB"
        )
        continue
    if scenario["name"] in ("timeline_zoom", "timeline_pan"):
        update = scenario.get("updateNSViewDuration") or {}
        print(
            f"- {scenario['name']}: timeline update p95 {fmt(update.get('p95Ms'))} ms, "
            f"main-thread pulse p95 {fmt(pulse.get('p95Ms'))} ms, "
            f"stalls>25ms {scenario.get('mainThreadStallsOver25Ms', 0)}, "
            f"timeline updates {scenario['fullTimelineUpdates']['count']}, "
            f"waveform renders {scenario['waveformImageRebuilds']['count']}"
        )
        continue
    print(
        f"- {scenario['name']}: latency p95 {fmt(latency.get('p95Ms'))} ms, "
        f"scrub delta p95 {fmt(scrub_delta.get('p95Ms'))} s, "
        f"scrub span {fmt(scenario.get('scrubTargetSpanSeconds'))} s, "
        f"seek completion p95 {fmt(seek_completion.get('p95Ms'))} ms, "
        f"visual interval p95 {fmt(visual.get('p95Ms'))} ms, "
        f"main-thread pulse p95 {fmt(pulse.get('p95Ms'))} ms, "
        f"stalls>25ms {scenario.get('mainThreadStallsOver25Ms', 0)}, "
        f"mini-map {fmt(scenario.get('miniMapBodyEvaluations', {}).get('perSecond'))}/s, "
        f"utility row {fmt(scenario.get('utilityRowBodyEvaluations', {}).get('perSecond'))}/s, "
        f"selection panel {fmt(scenario.get('selectionPanelBodyEvaluations', {}).get('perSecond'))}/s"
    )

print()
print("Aggregate proxies:")
for key, value in current_metrics.items():
    print(f"  {key}: {fmt(value)}")

if baseline:
    print()
    print(f"Comparison vs baseline: {baseline_path}")
    baseline_metrics = metric(baseline)
    for key, value in current_metrics.items():
        previous = baseline_metrics.get(key)
        if value is None or previous is None:
            delta = "n/a"
        else:
            change = value - previous
            sign = "+" if change >= 0 else ""
            delta = f"{sign}{change:.2f}"
        print(f"  {key}: {fmt(previous)} -> {fmt(value)} ({delta})")
PY

echo
echo "Benchmark JSON written to $OUTPUT_PATH"
