import AVFoundation
import SwiftUI

struct ClipPlayerUtilityRow: View {
    @Environment(\.timecodeDisplayStyle) private var timecodeDisplayStyle
    @Environment(\.timecodeFrameRate) private var timecodeFrameRate
    let hasVideoTrack: Bool
    let hasAudioTrack: Bool
    let showsAudioMeters: Bool
    let playhead: ClipPlayhead
    let totalDurationSeconds: Double
    let playheadCopyFlash: Bool
    let timelineZoomLevels: [Double]
    let zoom: TimelineZoomState
    let canSuggestMarkers: Bool
    let isSuggestingMarkers: Bool
    let isTranscribingForMarkers: Bool
    let onCopyPlayheadTimecode: () -> Void
    let onNavigatePrevious: () -> Void
    let onNavigateNext: () -> Void
    let onToggleAudioMeters: () -> Void
    let onCaptureFrame: () -> Void
    let onSuggestMarkers: () -> Void
    let onZoomOut: () -> Void
    let onZoomIn: () -> Void
    let setZoomIndex: (Int) -> Void

    @State private var isPlayerTimecodeHovered = false
    var body: some View {
        let _ = PlayheadDiagnostics.shared.noteUtilityRowBodyEvaluation()
        ViewThatFits(in: .horizontal) {
            wideLayout
                .frame(maxWidth: 1_100)
                .frame(maxWidth: .infinity, alignment: .center)

            splitLayout
                .fixedSize(horizontal: true, vertical: false)
                .frame(maxWidth: .infinity, alignment: .leading)

            compactLayout
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.top, 2)
    }

    private var navigationControls: some View {
        HStack(spacing: 8) {
            transportControls
            audioMeterButton

            Divider()
                .frame(height: 16)

            actionControls
            aiSuggestionsButton
        }
    }

    @ViewBuilder
    private var audioMeterButton: some View {
        if hasAudioTrack {
            Button(action: onToggleAudioMeters) {
                Image(systemName: "waveform")
                    .foregroundStyle(showsAudioMeters ? Color.accentColor : Color.primary)
                    .frame(width: 16, height: 16)
                    .background {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(showsAudioMeters ? Color.accentColor.opacity(0.14) : Color.clear)
                    }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(showsAudioMeters ? "Hide Audio Meters" : "Show Audio Meters")
            .accessibilityLabel(showsAudioMeters ? "Hide Audio Meters" : "Show Audio Meters")
            .accessibilityValue(showsAudioMeters ? "Shown" : "Hidden")
        }
    }

    private var transportControls: some View {
        ControlGroup {
            Button(action: onNavigatePrevious) {
                Image(systemName: "chevron.up.circle")
            }
            .help("Previous Marker or Clip Edge (Up Arrow)")
            .accessibilityLabel("Previous Marker or Clip Edge")

            Button(action: onNavigateNext) {
                Image(systemName: "chevron.down.circle")
            }
            .help("Next Marker or Clip Edge (Down Arrow)")
            .accessibilityLabel("Next Marker or Clip Edge")
        }
        .controlSize(.small)
    }

    @ViewBuilder
    private var actionControls: some View {
        HStack(spacing: 6) {
            if hasVideoTrack {
                Button(action: onCaptureFrame) {
                    Label("Capture Frame", systemImage: "camera")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Save a PNG frame at the current playhead")
                .accessibilityLabel("Capture Frame")
            }
        }
    }

    private var aiSuggestionsButton: some View {
        Button(action: onSuggestMarkers) {
            Label(
                isTranscribingForMarkers
                    ? "Transcribing…"
                    : (isSuggestingMarkers ? "Analyzing…" : "AI Suggestions…"),
                systemImage: "sparkles"
            )
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(!canSuggestMarkers || isSuggestingMarkers || isTranscribingForMarkers)
        .help(
            canSuggestMarkers
                ? "Generate editorial suggestions, creating a transcript first if needed"
                : "AI Suggestions requires an audio transcript"
        )
        .accessibilityLabel("AI Suggestions")
    }

    private var compactNavigationControls: some View {
        ViewThatFits(in: .horizontal) {
            navigationControls
                .fixedSize(horizontal: true, vertical: false)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    transportControls
                    actionControls
                }
                aiSuggestionsButton
            }
        }
    }

    private var timecodeReadout: some View {
        Button(action: onCopyPlayheadTimecode) {
            HStack(spacing: 0) {
                Color.clear
                    .frame(width: 20, height: 16)

                timecodeText

                Color.clear
                    .frame(width: 20, height: 16)
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 3)
            .background {
                Capsule(style: .continuous)
                    .fill(
                        Color.accentColor.opacity(
                            playheadCopyFlash ? 0.14 : (isPlayerTimecodeHovered ? 0.07 : 0)
                        )
                    )
            }
            .overlay(alignment: .leading) {
                Image(systemName: playheadCopyFlash ? "checkmark" : "doc.on.doc")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(playheadCopyFlash ? Color.accentColor : Color.secondary)
                    .frame(width: 20, height: 16)
                    .padding(.leading, 2)
                    .opacity(isPlayerTimecodeHovered || playheadCopyFlash ? 1 : 0)
            }
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .help("Copy playhead timecode")
        .accessibilityLabel("Copy playhead timecode")
        .contextMenu {
            Button("Copy Timecode", action: onCopyPlayheadTimecode)
        }
        .onHover { hovering in
            isPlayerTimecodeHovered = hovering
        }
        .animation(.easeOut(duration: 0.12), value: isPlayerTimecodeHovered)
        .animation(.easeOut(duration: 0.12), value: playheadCopyFlash)
    }

    private var timecodeText: some View {
        HStack(spacing: 6) {
            PlayheadTimecode(playhead: playhead, duration: totalDurationSeconds)
                .font(.caption.monospacedDigit())
                .fontWeight(.semibold)
                .foregroundStyle(playheadCopyFlash ? Color.accentColor : Color.primary)
            Text("/")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Text(formatDisplayTimecode(
                totalDurationSeconds,
                style: timecodeDisplayStyle,
                frameRate: timecodeFrameRate,
                mediaDuration: totalDurationSeconds
            ))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private var zoomControls: some View {
        TimelineZoomControls(
            zoom: zoom,
            timelineZoomLevels: timelineZoomLevels,
            onZoomOut: onZoomOut,
            onZoomIn: onZoomIn,
            setZoomIndex: setZoomIndex
        )
    }

    private var wideLayout: some View {
        HStack(spacing: 0) {
            navigationControls
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: 310, maxWidth: .infinity, alignment: .leading)

            timecodeReadout
                .fixedSize(horizontal: true, vertical: false)

            zoomControls
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: 310, maxWidth: .infinity, alignment: .trailing)
        }
    }

    private var splitLayout: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                navigationControls
                Spacer(minLength: 16)
                timecodeReadout
            }

            HStack {
                Spacer(minLength: 0)
                zoomControls
            }
        }
    }

    private var compactLayout: some View {
        VStack(alignment: .leading, spacing: 8) {
            compactNavigationControls

            timecodeReadout

            HStack {
                Spacer(minLength: 0)
                zoomControls
            }
        }
    }
}

extension ClipPlayerUtilityRow: Equatable {
    static func == (lhs: ClipPlayerUtilityRow, rhs: ClipPlayerUtilityRow) -> Bool {
        lhs.hasVideoTrack == rhs.hasVideoTrack &&
        lhs.hasAudioTrack == rhs.hasAudioTrack &&
        lhs.showsAudioMeters == rhs.showsAudioMeters &&
        lhs.playhead === rhs.playhead &&
        lhs.zoom === rhs.zoom &&
        lhs.totalDurationSeconds == rhs.totalDurationSeconds &&
            lhs.playheadCopyFlash == rhs.playheadCopyFlash &&
            lhs.timelineZoomLevels == rhs.timelineZoomLevels &&
            lhs.canSuggestMarkers == rhs.canSuggestMarkers &&
            lhs.isSuggestingMarkers == rhs.isSuggestingMarkers &&
            lhs.isTranscribingForMarkers == rhs.isTranscribingForMarkers
    }
}

private struct PlayheadTimecode: View {
    @Environment(\.timecodeDisplayStyle) private var style
    @Environment(\.timecodeFrameRate) private var frameRate
    let playhead: ClipPlayhead
    let duration: Double

    var body: some View {
        Text(formatDisplayTimecode(
            playhead.displayedSeconds,
            style: style,
            frameRate: frameRate,
            mediaDuration: duration
        ))
    }
}

// Observe the level only here so slider changes don't
// rebuild the navigation and timecode controls in every adaptive layout.
private struct TimelineZoomControls: View {
    let zoom: TimelineZoomState
    let timelineZoomLevels: [Double]
    let onZoomOut: () -> Void
    let onZoomIn: () -> Void
    let setZoomIndex: (Int) -> Void

    @State private var isZoomOutHovered = false
    @State private var isZoomInHovered = false

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onZoomOut) {
                Image(systemName: "minus.magnifyingglass")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 18, height: 18)
                    .background(
                        Circle()
                            .fill(Color.primary.opacity(isZoomOutHovered ? 0.10 : 0.0))
                    )
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Zoom Out")
            .onHover { hovering in
                isZoomOutHovered = hovering
            }

            Slider(
                value: Binding(
                    get: { Double(timelineZoomLevels.firstIndex(of: zoom.level) ?? 0) },
                    set: { setZoomIndex(Int($0.rounded())) }
                ),
                in: 0...Double(max(0, timelineZoomLevels.count - 1)),
                step: 1
            )
            .controlSize(.regular)
            .frame(width: 104, height: 22)

            Button(action: onZoomIn) {
                Image(systemName: "plus.magnifyingglass")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 18, height: 18)
                    .background(
                        Circle()
                            .fill(Color.primary.opacity(isZoomInHovered ? 0.10 : 0.0))
                    )
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Zoom In")
            .onHover { hovering in
                isZoomInHovered = hovering
            }

            TimelineZoomMenu(zoom: zoom, timelineZoomLevels: timelineZoomLevels, setZoomIndex: setZoomIndex)
                .frame(width: 72, height: 22)
                .help("Timeline Zoom")
        }
    }
}

// Keep the menu and its intrinsic width stable while stepping through levels.
// Only a duration change can replace the available choices.
private struct TimelineZoomMenu: NSViewRepresentable {
    let zoom: TimelineZoomState
    let timelineZoomLevels: [Double]
    let setZoomIndex: (Int) -> Void

    @MainActor
    final class Coordinator: NSObject {
        var levels: [Double] = []
        var select: ((Int) -> Void)?

        @objc func changed(_ sender: NSPopUpButton) {
            let index = sender.indexOfSelectedItem
            guard levels.indices.contains(index) else { return }
            select?(index)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.controlSize = .small
        button.font = .systemFont(ofSize: NSFont.systemFontSize(for: .small))
        button.setAccessibilityLabel("Timeline Zoom")
        button.target = context.coordinator
        button.action = #selector(Coordinator.changed(_:))
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.select = setZoomIndex
        if context.coordinator.levels != timelineZoomLevels {
            context.coordinator.levels = timelineZoomLevels
            button.removeAllItems()
            button.addItems(withTitles: timelineZoomLevels.indices.map { zoomLabel(at: $0) })
        }
        let index = timelineZoomLevels.firstIndex(of: zoom.level) ?? 0
        if button.indexOfSelectedItem != index { button.selectItem(at: index) }
    }

    private func zoomLabel(at index: Int) -> String {
        guard index > 0, timelineZoomLevels.indices.contains(index) else {
            return "Fit"
        }
        let zoom = timelineZoomLevels[index]
        if abs(zoom.rounded() - zoom) < 0.001 {
            return "\(Int(zoom.rounded()))×"
        }
        return String(format: "%.1f×", zoom)
    }
}
