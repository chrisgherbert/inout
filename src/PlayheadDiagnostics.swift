import AppKit
import Foundation

struct PlayheadBenchmarkConfig {
    static let shared = PlayheadBenchmarkConfig()

    let enabled: Bool
    let outputURL: URL?
    let progressURL: URL?
    let exitWhenDone: Bool
    let scenarios: [PlayheadBenchmarkScenario]
    let transcriptStressSegmentsPerSecond: Double
    let completedTranscriptSegmentCount: Int
    let playbackScenarioDurationSeconds: Double
    let disableTranscriptFollow: Bool
    let disableTranscriptActiveRowUpdates: Bool
    let disableTranscriptPreviewBatching: Bool

    private init() {
        let env = ProcessInfo.processInfo.environment
        let args = Array(CommandLine.arguments.dropFirst())

        enabled = env["INOUT_PLAYHEAD_BENCHMARK"] == "1" || args.contains("--playhead-benchmark")

        if let outputPath = env["INOUT_PLAYHEAD_BENCHMARK_OUTPUT"], !outputPath.isEmpty {
            outputURL = URL(fileURLWithPath: outputPath)
        } else if let outputPath = Self.argumentValue(named: "--playhead-benchmark-output", in: args), !outputPath.isEmpty {
            outputURL = URL(fileURLWithPath: outputPath)
        } else {
            outputURL = nil
        }

        if let progressPath = env["INOUT_PLAYHEAD_BENCHMARK_PROGRESS_OUTPUT"], !progressPath.isEmpty {
            progressURL = URL(fileURLWithPath: progressPath)
        } else if let progressPath = Self.argumentValue(named: "--playhead-benchmark-progress", in: args), !progressPath.isEmpty {
            progressURL = URL(fileURLWithPath: progressPath)
        } else if let outputURL {
            progressURL = outputURL.deletingPathExtension().appendingPathExtension("progress.json")
        } else {
            progressURL = nil
        }

        exitWhenDone = env["INOUT_PLAYHEAD_BENCHMARK_EXIT"] != "0" && !args.contains("--playhead-benchmark-no-exit")

        let rawScenarios = env["INOUT_PLAYHEAD_BENCHMARK_SCENARIOS"] ?? Self.argumentValue(named: "--playhead-benchmark-scenarios", in: args)
        if let rawScenarios, !rawScenarios.isEmpty {
            let parsed = rawScenarios
                .split(separator: ",")
                .compactMap { PlayheadBenchmarkScenario(rawValue: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            scenarios = parsed.isEmpty ? PlayheadBenchmarkScenario.defaultScenarios : parsed
        } else {
            scenarios = PlayheadBenchmarkScenario.defaultScenarios
        }

        let rawTranscriptStress = env["INOUT_PLAYHEAD_BENCHMARK_TRANSCRIPT_STRESS"] ?? Self.argumentValue(named: "--playhead-benchmark-transcript-stress", in: args)
        if let rawTranscriptStress,
           let parsed = Double(rawTranscriptStress),
           parsed.isFinite,
           parsed > 0 {
            transcriptStressSegmentsPerSecond = parsed
        } else {
            transcriptStressSegmentsPerSecond = 0
        }

        let rawCompletedTranscript = env["INOUT_PLAYHEAD_BENCHMARK_COMPLETED_TRANSCRIPT"] ??
            Self.argumentValue(named: "--playhead-benchmark-completed-transcript", in: args)
        if let rawCompletedTranscript,
           let parsed = Int(rawCompletedTranscript),
           parsed > 0 {
            completedTranscriptSegmentCount = parsed
        } else {
            completedTranscriptSegmentCount = 0
        }

        let rawPlaybackDuration = env["INOUT_PLAYHEAD_BENCHMARK_PLAYBACK_DURATION"] ??
            Self.argumentValue(named: "--playhead-benchmark-playback-duration", in: args)
        if let rawPlaybackDuration,
           let parsed = Double(rawPlaybackDuration),
           parsed.isFinite {
            playbackScenarioDurationSeconds = min(max(parsed, 0.5), 60)
        } else {
            playbackScenarioDurationSeconds = 4
        }

        disableTranscriptFollow =
            env["INOUT_PLAYHEAD_BENCHMARK_DISABLE_TRANSCRIPT_FOLLOW"] == "1" ||
            args.contains("--playhead-benchmark-disable-transcript-follow")

        disableTranscriptActiveRowUpdates =
            env["INOUT_PLAYHEAD_BENCHMARK_DISABLE_TRANSCRIPT_ACTIVE_ROW"] == "1" ||
            args.contains("--playhead-benchmark-disable-transcript-active-row")

        disableTranscriptPreviewBatching =
            env["INOUT_PLAYHEAD_BENCHMARK_DISABLE_TRANSCRIPT_BATCHING"] == "1" ||
            args.contains("--playhead-benchmark-disable-transcript-batching")
    }

    private static func argumentValue(named name: String, in args: [String]) -> String? {
        guard let index = args.firstIndex(of: name), args.indices.contains(index + 1) else {
            return nil
        }
        return args[index + 1]
    }
}

enum PlayheadBenchmarkScenario: String, Codable, CaseIterable {
    case slowDrag = "slow_drag"
    case fastScrub = "fast_scrub"
    case backAndForth = "back_and_forth"
    case edgeAutoPan = "edge_auto_pan"
    case thumbnailTraversal = "thumbnail_traversal"
    case timelineZoom = "timeline_zoom"
    case timelinePan = "timeline_pan"
    case transcriptPlayback = "transcript_playback"

    static let defaultScenarios: [PlayheadBenchmarkScenario] = [.slowDrag, .fastScrub, .backAndForth, .edgeAutoPan, .transcriptPlayback]
}

struct PlayheadTimingSummary: Codable {
    let averageMs: Double
    let p50Ms: Double
    let p95Ms: Double
    let maxMs: Double
}

struct PlayheadCounterSummary: Codable {
    let count: Int
    let perSecond: Double
}

struct ThumbnailTraversalSample: Codable {
    let position: Double
    let loading: Bool
    let layers: Int
    let stripCacheBytes: Int
    let footprintBytes: UInt64?

    static func currentFootprint() -> UInt64? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : nil
    }
}

struct PlayheadBenchmarkScenarioSummary: Codable {
    let name: String
    let durationMs: Double
    let inputEvents: PlayheadCounterSummary
    let visualUpdates: PlayheadCounterSummary
    let inputInterval: PlayheadTimingSummary?
    let scrubTargetDeltaSeconds: PlayheadTimingSummary?
    let scrubTargetSpanSeconds: Double
    let visualInterval: PlayheadTimingSummary?
    let inputToVisualLatency: PlayheadTimingSummary?
    let interactiveSeekCompletionLatency: PlayheadTimingSummary?
    let mainThreadPulse: PlayheadTimingSummary?
    let mainThreadStallsOver25Ms: Int
    let layoutPasses: PlayheadCounterSummary
    let updateNSViewPasses: PlayheadCounterSummary
    let fullTimelineUpdates: PlayheadCounterSummary
    let decorationUpdates: PlayheadCounterSummary
    let markerLayoutUpdates: PlayheadCounterSummary
    let waveformImageRebuilds: PlayheadCounterSummary
    let miniMapBodyEvaluations: PlayheadCounterSummary
    let utilityRowBodyEvaluations: PlayheadCounterSummary
    let selectionPanelBodyEvaluations: PlayheadCounterSummary
    let interactiveSeekRequests: PlayheadCounterSummary
    let interactiveSeekCompletions: PlayheadCounterSummary
    let interactiveSeekCancelledCount: Int
    let updateNSViewDuration: PlayheadTimingSummary?
    let decorationDuration: PlayheadTimingSummary?
    let markerLayoutDuration: PlayheadTimingSummary?
    let waveformRebuildDuration: PlayheadTimingSummary?
    let transcriptTableUpdateDuration: PlayheadTimingSummary?
    let transcriptFollowDuration: PlayheadTimingSummary?
    let transcriptFollowUpdates: PlayheadCounterSummary
    let transcriptRowLayouts: PlayheadCounterSummary
    let transcriptRowViewsCreated: PlayheadCounterSummary
    let transcriptCellsCreated: PlayheadCounterSummary
    let thumbnailSamples: [ThumbnailTraversalSample]?
    let modelWrites: [String: Int]
}

struct PlayheadBenchmarkSummary: Codable {
    let generatedAtISO8601: String
    let scenarios: [PlayheadBenchmarkScenarioSummary]
}

struct PlayheadBenchmarkProgress: Codable {
    let generatedAtISO8601: String
    let stage: String
    let scenario: String?
}

@MainActor
final class PlayheadDiagnostics {
    static let shared = PlayheadDiagnostics()

    private final class RunningScenario {
        let name: String
        let startTime: CFTimeInterval
        var endTime: CFTimeInterval?
        var inputIntervals: [Double] = []
        var visualIntervals: [Double] = []
        var inputToVisualLatencies: [Double] = []
        var scrubTargetDeltas: [Double] = []
        var interactiveSeekCompletionLatencies: [Double] = []
        var mainThreadPulseIntervals: [Double] = []
        var updateNSViewDurations: [Double] = []
        var decorationDurations: [Double] = []
        var markerLayoutDurations: [Double] = []
        var waveformRebuildDurations: [Double] = []
        var transcriptTableUpdateDurations: [Double] = []
        var transcriptFollowDurations: [Double] = []
        var lastInputTime: CFTimeInterval?
        var lastVisualTime: CFTimeInterval?
        var lastInputSeconds: Double?
        var pendingInputTimes: [CFTimeInterval] = []
        var pendingInteractiveSeekStartTimes: [String: CFTimeInterval] = [:]
        var minInputSeconds = Double.greatestFiniteMagnitude
        var maxInputSeconds = -Double.greatestFiniteMagnitude
        var inputEvents = 0
        var visualUpdates = 0
        var interactiveSeekRequests = 0
        var interactiveSeekCompletions = 0
        var interactiveSeekCancelledCount = 0
        var mainThreadStallsOver25Ms = 0
        var layoutPasses = 0
        var updateNSViewPasses = 0
        var fullTimelineUpdates = 0
        var decorationUpdates = 0
        var markerLayoutUpdates = 0
        var waveformImageRebuilds = 0
        var miniMapBodyEvaluations = 0
        var utilityRowBodyEvaluations = 0
        var selectionPanelBodyEvaluations = 0
        var transcriptFollowUpdates = 0
        var transcriptRowLayouts = 0
        var transcriptRowViewsCreated = 0
        var transcriptCellsCreated = 0
        var thumbnailSamples: [ThumbnailTraversalSample] = []
        var modelWrites: [String: Int] = [:]

        init(name: String, startTime: CFTimeInterval) {
            self.name = name
            self.startTime = startTime
        }
    }

    private let config = PlayheadBenchmarkConfig.shared
    private var currentScenario: RunningScenario?
    private var completedScenarios: [PlayheadBenchmarkScenarioSummary] = []
    private var mainThreadPulseTimer: DispatchSourceTimer?
    private var lastMainThreadPulseTimestamp: CFTimeInterval?

    var isEnabled: Bool { config.enabled }
    var isScenarioActive: Bool { currentScenario != nil }

    private init() {}

    func beginScenario(_ scenario: PlayheadBenchmarkScenario) {
        guard isEnabled else { return }
        currentScenario = RunningScenario(name: scenario.rawValue, startTime: CACurrentMediaTime())
        startMainThreadPulseMonitor()
        writeProgress(stage: "scenario_running", scenario: scenario.rawValue)
    }

    func endScenario() {
        guard var scenario = currentScenario else { return }
        scenario.endTime = CACurrentMediaTime()
        currentScenario = nil
        stopMainThreadPulseMonitor()
        completedScenarios.append(makeSummary(for: scenario))
        writeProgress(stage: "scenario_finished", scenario: scenario.name)
    }

    func writeSummaryIfConfigured() {
        guard isEnabled, let outputURL = config.outputURL else { return }
        let summary = PlayheadBenchmarkSummary(
            generatedAtISO8601: ISO8601DateFormatter().string(from: Date()),
            scenarios: completedScenarios
        )
        do {
            let data = try JSONEncoder.pretty.encode(summary)
            try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: outputURL, options: .atomic)
        } catch {
            fputs("Failed to write playhead benchmark summary: \(error)\n", stderr)
        }
    }

    func finishBenchmarkAndMaybeExit() {
        guard isEnabled else { return }
        writeSummaryIfConfigured()
        writeProgress(stage: "completed", scenario: nil)
        if config.exitWhenDone {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                NSApp.terminate(nil)
            }
        }
    }

    func noteScrubInput(source: String, seconds: Double) {
        guard var scenario = currentScenario else { return }
        let now = CACurrentMediaTime()
        if let last = scenario.lastInputTime {
            scenario.inputIntervals.append(now - last)
        }
        scenario.lastInputTime = now
        if let lastSeconds = scenario.lastInputSeconds {
            scenario.scrubTargetDeltas.append(abs(seconds - lastSeconds))
        }
        scenario.lastInputSeconds = seconds
        scenario.minInputSeconds = min(scenario.minInputSeconds, seconds)
        scenario.maxInputSeconds = max(scenario.maxInputSeconds, seconds)
        scenario.pendingInputTimes.append(now)
        scenario.inputEvents += 1
        currentScenario = scenario
        _ = source
        _ = seconds
    }

    func noteVisualPlayheadUpdate(source: String, seconds: Double) {
        guard var scenario = currentScenario else { return }
        let now = CACurrentMediaTime()
        if let last = scenario.lastVisualTime {
            scenario.visualIntervals.append(now - last)
        }
        scenario.lastVisualTime = now
        if !scenario.pendingInputTimes.isEmpty {
            let inputTime = scenario.pendingInputTimes.removeFirst()
            scenario.inputToVisualLatencies.append(now - inputTime)
        }
        scenario.visualUpdates += 1
        currentScenario = scenario
        _ = source
        _ = seconds
    }

    func noteInteractiveSeekRequested(id: String) {
        guard var scenario = currentScenario else { return }
        scenario.pendingInteractiveSeekStartTimes[id] = CACurrentMediaTime()
        scenario.interactiveSeekRequests += 1
        currentScenario = scenario
    }

    func noteInteractiveSeekCompleted(id: String, finished: Bool) {
        guard var scenario = currentScenario else { return }
        let now = CACurrentMediaTime()
        let start = scenario.pendingInteractiveSeekStartTimes.removeValue(forKey: id)
        if finished, let start {
            scenario.interactiveSeekCompletions += 1
            scenario.interactiveSeekCompletionLatencies.append(now - start)
        } else if !finished {
            scenario.interactiveSeekCancelledCount += 1
        }
        currentScenario = scenario
    }

    func noteLayoutPass(source: String) {
        guard var scenario = currentScenario else { return }
        scenario.layoutPasses += 1
        currentScenario = scenario
        _ = source
    }

    func noteUpdateNSView(duration: CFTimeInterval, didFullTimelineUpdate: Bool) {
        guard var scenario = currentScenario else { return }
        scenario.updateNSViewPasses += 1
        scenario.updateNSViewDurations.append(duration)
        if didFullTimelineUpdate {
            scenario.fullTimelineUpdates += 1
        }
        currentScenario = scenario
    }

    func noteDecorationUpdate(duration: CFTimeInterval) {
        guard var scenario = currentScenario else { return }
        scenario.decorationUpdates += 1
        scenario.decorationDurations.append(duration)
        currentScenario = scenario
    }

    func noteMarkerLayout(duration: CFTimeInterval) {
        guard var scenario = currentScenario else { return }
        scenario.markerLayoutUpdates += 1
        scenario.markerLayoutDurations.append(duration)
        currentScenario = scenario
    }

    func noteThumbnailSample(_ sample: ThumbnailTraversalSample) {
        currentScenario?.thumbnailSamples.append(sample)
    }

    func noteWaveformImageRebuild(duration: CFTimeInterval) {
        guard var scenario = currentScenario else { return }
        scenario.waveformImageRebuilds += 1
        scenario.waveformRebuildDurations.append(duration)
        currentScenario = scenario
    }

    func noteTranscriptTableUpdate(duration: CFTimeInterval) {
        guard var scenario = currentScenario else { return }
        scenario.transcriptTableUpdateDurations.append(duration)
        currentScenario = scenario
    }

    func noteTranscriptFollow(duration: CFTimeInterval) {
        guard var scenario = currentScenario else { return }
        scenario.transcriptFollowUpdates += 1
        scenario.transcriptFollowDurations.append(duration)
        currentScenario = scenario
    }

    func noteTranscriptRowLayout() {
        guard var scenario = currentScenario else { return }
        scenario.transcriptRowLayouts += 1
        currentScenario = scenario
    }

    func noteTranscriptRowViewCreated() {
        guard var scenario = currentScenario else { return }
        scenario.transcriptRowViewsCreated += 1
        currentScenario = scenario
    }

    func noteTranscriptCellCreated() {
        guard var scenario = currentScenario else { return }
        scenario.transcriptCellsCreated += 1
        currentScenario = scenario
    }

    func noteModelWrite(_ kind: String) {
        guard var scenario = currentScenario else { return }
        scenario.modelWrites[kind, default: 0] += 1
        currentScenario = scenario
    }

    func noteMiniMapBodyEvaluation() {
        guard var scenario = currentScenario else { return }
        scenario.miniMapBodyEvaluations += 1
        currentScenario = scenario
    }

    func noteUtilityRowBodyEvaluation() {
        guard var scenario = currentScenario else { return }
        scenario.utilityRowBodyEvaluations += 1
        currentScenario = scenario
    }

    func noteSelectionPanelBodyEvaluation() {
        guard var scenario = currentScenario else { return }
        scenario.selectionPanelBodyEvaluations += 1
        currentScenario = scenario
    }

    func writeProgress(stage: String, scenario: String?) {
        guard isEnabled, let progressURL = config.progressURL else { return }
        let progress = PlayheadBenchmarkProgress(
            generatedAtISO8601: ISO8601DateFormatter().string(from: Date()),
            stage: stage,
            scenario: scenario
        )
        do {
            let data = try JSONEncoder.pretty.encode(progress)
            try FileManager.default.createDirectory(at: progressURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: progressURL, options: .atomic)
        } catch {
            fputs("Failed to write playhead benchmark progress: \(error)\n", stderr)
        }
    }

    private func startMainThreadPulseMonitor() {
        guard mainThreadPulseTimer == nil else { return }
        lastMainThreadPulseTimestamp = nil
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: .milliseconds(16), leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.handleMainThreadPulse()
        }
        mainThreadPulseTimer = timer
        timer.resume()
    }

    private func stopMainThreadPulseMonitor() {
        mainThreadPulseTimer?.cancel()
        mainThreadPulseTimer = nil
        lastMainThreadPulseTimestamp = nil
    }

    private func handleMainThreadPulse() {
        guard var scenario = currentScenario else { return }
        let now = CACurrentMediaTime()
        if let last = lastMainThreadPulseTimestamp {
            let delta = now - last
            scenario.mainThreadPulseIntervals.append(delta)
            if delta > 0.025 {
                scenario.mainThreadStallsOver25Ms += 1
            }
            currentScenario = scenario
        }
        lastMainThreadPulseTimestamp = now
    }

    private func makeSummary(for scenario: RunningScenario) -> PlayheadBenchmarkScenarioSummary {
        let endTime = scenario.endTime ?? CACurrentMediaTime()
        let duration = max(0.0001, endTime - scenario.startTime)
        return PlayheadBenchmarkScenarioSummary(
            name: scenario.name,
            durationMs: duration * 1000.0,
            inputEvents: counterSummary(count: scenario.inputEvents, duration: duration),
            visualUpdates: counterSummary(count: scenario.visualUpdates, duration: duration),
            inputInterval: timingSummary(scenario.inputIntervals),
            scrubTargetDeltaSeconds: timingSummary(scenario.scrubTargetDeltas, scale: 1.0),
            scrubTargetSpanSeconds: scenario.maxInputSeconds.isFinite && scenario.minInputSeconds.isFinite
                ? max(0, scenario.maxInputSeconds - scenario.minInputSeconds)
                : 0,
            visualInterval: timingSummary(scenario.visualIntervals),
            inputToVisualLatency: timingSummary(scenario.inputToVisualLatencies),
            interactiveSeekCompletionLatency: timingSummary(scenario.interactiveSeekCompletionLatencies),
            mainThreadPulse: timingSummary(scenario.mainThreadPulseIntervals),
            mainThreadStallsOver25Ms: scenario.mainThreadStallsOver25Ms,
            layoutPasses: counterSummary(count: scenario.layoutPasses, duration: duration),
            updateNSViewPasses: counterSummary(count: scenario.updateNSViewPasses, duration: duration),
            fullTimelineUpdates: counterSummary(count: scenario.fullTimelineUpdates, duration: duration),
            decorationUpdates: counterSummary(count: scenario.decorationUpdates, duration: duration),
            markerLayoutUpdates: counterSummary(count: scenario.markerLayoutUpdates, duration: duration),
            waveformImageRebuilds: counterSummary(count: scenario.waveformImageRebuilds, duration: duration),
            miniMapBodyEvaluations: counterSummary(count: scenario.miniMapBodyEvaluations, duration: duration),
            utilityRowBodyEvaluations: counterSummary(count: scenario.utilityRowBodyEvaluations, duration: duration),
            selectionPanelBodyEvaluations: counterSummary(count: scenario.selectionPanelBodyEvaluations, duration: duration),
            interactiveSeekRequests: counterSummary(count: scenario.interactiveSeekRequests, duration: duration),
            interactiveSeekCompletions: counterSummary(count: scenario.interactiveSeekCompletions, duration: duration),
            interactiveSeekCancelledCount: scenario.interactiveSeekCancelledCount,
            updateNSViewDuration: timingSummary(scenario.updateNSViewDurations),
            decorationDuration: timingSummary(scenario.decorationDurations),
            markerLayoutDuration: timingSummary(scenario.markerLayoutDurations),
            waveformRebuildDuration: timingSummary(scenario.waveformRebuildDurations),
            transcriptTableUpdateDuration: timingSummary(scenario.transcriptTableUpdateDurations),
            transcriptFollowDuration: timingSummary(scenario.transcriptFollowDurations),
            transcriptFollowUpdates: counterSummary(count: scenario.transcriptFollowUpdates, duration: duration),
            transcriptRowLayouts: counterSummary(count: scenario.transcriptRowLayouts, duration: duration),
            transcriptRowViewsCreated: counterSummary(count: scenario.transcriptRowViewsCreated, duration: duration),
            transcriptCellsCreated: counterSummary(count: scenario.transcriptCellsCreated, duration: duration),
            thumbnailSamples: scenario.thumbnailSamples.isEmpty ? nil : scenario.thumbnailSamples,
            modelWrites: scenario.modelWrites.sorted { $0.key < $1.key }.reduce(into: [:]) { $0[$1.key] = $1.value }
        )
    }

    private func counterSummary(count: Int, duration: CFTimeInterval) -> PlayheadCounterSummary {
        PlayheadCounterSummary(count: count, perSecond: duration > 0 ? Double(count) / duration : 0)
    }

    private func timingSummary(_ samples: [Double], scale: Double = 1000.0) -> PlayheadTimingSummary? {
        guard !samples.isEmpty else { return nil }
        let sorted = samples.sorted()
        return PlayheadTimingSummary(
            averageMs: (samples.reduce(0, +) / Double(samples.count)) * scale,
            p50Ms: percentile(sorted, 0.50) * scale,
            p95Ms: percentile(sorted, 0.95) * scale,
            maxMs: (sorted.last ?? 0) * scale
        )
    }

    private func percentile(_ sorted: [Double], _ fraction: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let clamped = min(max(0, fraction), 1)
        let position = Double(sorted.count - 1) * clamped
        let lower = Int(position.rounded(.down))
        let upper = Int(position.rounded(.up))
        if lower == upper { return sorted[lower] }
        let weight = position - Double(lower)
        return sorted[lower] + ((sorted[upper] - sorted[lower]) * weight)
    }
}

@MainActor
final class PlayheadBenchmarkCoordinator {
    static let shared = PlayheadBenchmarkCoordinator()

    struct Driver {
        let isReady: () -> Bool
        let maxZoomIndex: () -> Int
        let setZoomIndex: (Int) -> Void
        let panByPoints: (CGFloat) -> Void
        let moveViewport: (Double) -> Void
        let thumbnailsLoading: () -> Bool
        let thumbnailSample: (Double) -> ThumbnailTraversalSample
        let beginScrubAtRatio: (Double) -> Void
        let updateScrubToRatio: (Double) -> Void
        let endScrubAtRatio: (Double) -> Void
        let setTranscriptStressRate: (Double?) -> Void
        let loadCompletedTranscript: (Int) -> Void
        let startPlayback: () -> Void
        let stopPlayback: () -> Void
    }

    private let config = PlayheadBenchmarkConfig.shared
    private var driver: Driver?
    private var didStart = false

    private init() {}

    func register(driver: Driver) {
        guard config.enabled else { return }
        self.driver = driver
        PlayheadDiagnostics.shared.writeProgress(stage: "driver_registered", scenario: nil)
        guard !didStart else { return }
        didStart = true
        Task { @MainActor in
            await runBenchmarksWhenReady()
        }
    }

    private func runBenchmarksWhenReady() async {
        PlayheadDiagnostics.shared.writeProgress(stage: "waiting_for_ready", scenario: nil)
        let deadline = CACurrentMediaTime() + 30.0
        while CACurrentMediaTime() < deadline {
            if let driver, driver.isReady() {
                break
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }

        guard let driver, driver.isReady() else {
            PlayheadDiagnostics.shared.writeProgress(stage: "ready_timeout", scenario: nil)
            PlayheadDiagnostics.shared.finishBenchmarkAndMaybeExit()
            return
        }

        PlayheadDiagnostics.shared.writeProgress(stage: "ready", scenario: nil)
        if config.completedTranscriptSegmentCount > 0 {
            driver.loadCompletedTranscript(config.completedTranscriptSegmentCount)
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        if config.transcriptStressSegmentsPerSecond > 0 {
            driver.setTranscriptStressRate(config.transcriptStressSegmentsPerSecond)
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        defer {
            driver.setTranscriptStressRate(nil)
        }

        for scenario in config.scenarios {
            await runScenario(scenario, driver: driver)
            try? await Task.sleep(nanoseconds: 400_000_000)
        }

        PlayheadDiagnostics.shared.finishBenchmarkAndMaybeExit()
    }

    private func runScenario(_ scenario: PlayheadBenchmarkScenario, driver: Driver) async {
        let maxZoomIndex = driver.maxZoomIndex()
        switch scenario {
        case .thumbnailTraversal:
            driver.setZoomIndex(maxZoomIndex)
            try? await Task.sleep(nanoseconds: 400_000_000)
            PlayheadDiagnostics.shared.beginScenario(scenario)
            // Visit distant windows at one scale, then revisit them in reverse.
            let positions = (0...24).map { Double($0) / 24 }
            for position in positions + positions.reversed().dropFirst() {
                driver.moveViewport(position)
                try? await Task.sleep(nanoseconds: 350_000_000)
                for _ in 0..<25 {
                    guard driver.thumbnailsLoading() else { break }
                    try? await Task.sleep(nanoseconds: 50_000_000)
                }
                PlayheadDiagnostics.shared.noteThumbnailSample(driver.thumbnailSample(position))
            }
            PlayheadDiagnostics.shared.endScenario()
        case .timelineZoom:
            driver.setZoomIndex(0)
            try? await Task.sleep(nanoseconds: 250_000_000)
            PlayheadDiagnostics.shared.beginScenario(scenario)
            let levels = Array(0...maxZoomIndex)
            for index in levels.dropFirst() + levels.reversed().dropFirst() {
                driver.setZoomIndex(index)
                try? await Task.sleep(nanoseconds: 80_000_000)
            }
            PlayheadDiagnostics.shared.endScenario()
        case .timelinePan:
            driver.setZoomIndex(maxZoomIndex)
            try? await Task.sleep(nanoseconds: 400_000_000)
            PlayheadDiagnostics.shared.beginScenario(scenario)
            for step in 0..<120 {
                driver.panByPoints(step < 60 ? -18 : 18)
                try? await Task.sleep(nanoseconds: 16_000_000)
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
            PlayheadDiagnostics.shared.endScenario()
        case .slowDrag:
            driver.setZoomIndex(min(maxZoomIndex, 6))
            try? await Task.sleep(nanoseconds: 150_000_000)
            PlayheadDiagnostics.shared.beginScenario(scenario)
            await animateScrub(driver: driver, keyframes: [(0.12, 0.0), (0.88, 2.4)])
            PlayheadDiagnostics.shared.endScenario()
        case .fastScrub:
            driver.setZoomIndex(min(maxZoomIndex, 6))
            try? await Task.sleep(nanoseconds: 150_000_000)
            PlayheadDiagnostics.shared.beginScenario(scenario)
            await animateScrub(driver: driver, keyframes: [(0.10, 0.0), (0.90, 0.42)])
            PlayheadDiagnostics.shared.endScenario()
        case .backAndForth:
            driver.setZoomIndex(min(maxZoomIndex, 7))
            try? await Task.sleep(nanoseconds: 150_000_000)
            PlayheadDiagnostics.shared.beginScenario(scenario)
            await animateScrub(driver: driver, keyframes: [(0.20, 0.0), (0.82, 0.70), (0.34, 1.35), (0.78, 1.95), (0.28, 2.55)])
            PlayheadDiagnostics.shared.endScenario()
        case .edgeAutoPan:
            driver.setZoomIndex(min(maxZoomIndex, 10))
            try? await Task.sleep(nanoseconds: 150_000_000)
            PlayheadDiagnostics.shared.beginScenario(scenario)
            await animateScrub(driver: driver, keyframes: [(0.82, 0.0), (0.97, 0.25), (0.98, 1.35)])
            PlayheadDiagnostics.shared.endScenario()
        case .transcriptPlayback:
            driver.setZoomIndex(min(maxZoomIndex, 6))
            driver.beginScrubAtRatio(0.08)
            driver.endScrubAtRatio(0.08)
            try? await Task.sleep(nanoseconds: 150_000_000)
            PlayheadDiagnostics.shared.beginScenario(scenario)
            driver.startPlayback()
            try? await Task.sleep(
                nanoseconds: UInt64(config.playbackScenarioDurationSeconds * 1_000_000_000)
            )
            driver.stopPlayback()
            PlayheadDiagnostics.shared.endScenario()
        }
    }

    private func animateScrub(driver: Driver, keyframes: [(Double, Double)]) async {
        guard let first = keyframes.first else { return }
        driver.beginScrubAtRatio(first.0)
        var previous = first
        for next in keyframes.dropFirst() {
            let segmentDuration = max(0.0001, next.1 - previous.1)
            let steps = max(2, Int((segmentDuration * 60.0).rounded()))
            for step in 1...steps {
                let t = Double(step) / Double(steps)
                let ratio = previous.0 + ((next.0 - previous.0) * t)
                driver.updateScrubToRatio(ratio)
                try? await Task.sleep(nanoseconds: 16_000_000)
            }
            previous = next
        }
        driver.endScrubAtRatio(previous.0)
    }
}

private extension JSONEncoder {
    static var pretty: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}
