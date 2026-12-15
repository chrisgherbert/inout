import AVFoundation
import SwiftUI

struct WaveformView: View {
    let player: AVPlayer
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.timecodeDisplayStyle) private var timecodeDisplayStyle
    @Environment(\.timecodeFrameRate) private var timecodeFrameRate
    let sourceSessionID: UUID
    let samples: [Double]
    let viewport: TimelineZoomState
    let onViewportChange: () -> Void
    let renderBuckets: [Double]
    let startSeconds: Double
    let playhead: ClipPlayhead
    let playheadJumpFromSeconds: Double
    let playheadJumpAnimationToken: Int
    let endSeconds: Double
    let totalDurationSeconds: Double
    let captureMarkers: [CaptureTimelineMarker]
    let suggestedMarkers: [SmartMarkerSuggestion]
    let highlightedMarkerID: UUID?
    let highlightedSuggestionID: UUID?
    let highlightedClipBoundary: ClipBoundaryHighlight?
    let captureFrameFlashToken: Int
    let quickExportFlashToken: Int
    let showsThumbnailStrip: Bool
    let thumbnailStripHeight: CGFloat
    let thumbnailTiles: [TimelineThumbnailTile]
    let thumbnailTilesRevision: Int
    let thumbnailStripImage: CGImage?
    let thumbnailStripRevision: Int
    let thumbnailStripShouldCrossfade: Bool
    let isThumbnailStripLoading: Bool
    let thumbnailStripSourceStartSeconds: Double
    let thumbnailStripSourceEndSeconds: Double
    let thumbnailStripSourceVisibleDurationSeconds: Double
    let onSeek: (Double, Bool) -> Void
    let onSuggestionSeek: (SmartMarkerSuggestion) -> Void
    let onSuggestionDoubleClick: (SmartMarkerSuggestion) -> Void
    let onPlayheadDragEdgePan: (CGFloat, CGFloat) -> Void
    let onPlayheadDragStateChanged: (Bool) -> Void
    let onClipBoundaryDragStateChanged: (Bool) -> Void
    let onSetStart: (Double) -> Void
    let onSetEnd: (Double) -> Void
    let onHoverChanged: (Bool) -> Void
    let onPointerTimeChanged: (Double?) -> Void
    let onHostViewAvailable: (WaveformRasterHostView) -> Void

    @State private var isPlayheadCaptureFlashing = false

    var body: some View {
        let range = viewport.visibleRange(for: totalDurationSeconds)
        let visibleStartSeconds = range.lowerBound
        let visibleEndSeconds = range.upperBound
        WaveformRasterLayerView(
            player: player,
            sourceSessionID: sourceSessionID,
            samples: samples,
            zoomLevel: viewport.level,
            renderBuckets: renderBuckets,
            clipStartSeconds: startSeconds,
            clipEndSeconds: endSeconds,
            totalDurationSeconds: totalDurationSeconds,
            visibleStartSeconds: visibleStartSeconds,
            visibleEndSeconds: visibleEndSeconds,
            timecodeDisplayStyle: timecodeDisplayStyle,
            timecodeFrameRate: timecodeFrameRate,
            isDarkAppearance: colorScheme == .dark,
            playheadSeconds: playhead.displayedVisualSeconds,
            playheadJumpFromSeconds: playheadJumpFromSeconds,
            playheadJumpAnimationToken: playheadJumpAnimationToken,
            isPlayheadCaptureFlashing: isPlayheadCaptureFlashing,
            captureMarkers: captureMarkers,
            suggestedMarkers: suggestedMarkers,
            highlightedMarkerID: highlightedMarkerID,
            highlightedSuggestionID: highlightedSuggestionID,
            highlightedClipBoundary: highlightedClipBoundary,
            quickExportFlashToken: quickExportFlashToken,
            showsThumbnailStrip: showsThumbnailStrip,
            thumbnailStripHeight: thumbnailStripHeight,
            thumbnailTiles: thumbnailTiles,
            thumbnailTilesRevision: thumbnailTilesRevision,
            thumbnailStripImage: thumbnailStripImage,
            thumbnailStripRevision: thumbnailStripRevision,
            thumbnailStripShouldCrossfade: thumbnailStripShouldCrossfade,
            isThumbnailStripLoading: isThumbnailStripLoading,
            thumbnailStripSourceStartSeconds: thumbnailStripSourceStartSeconds,
            thumbnailStripSourceEndSeconds: thumbnailStripSourceEndSeconds,
            thumbnailStripSourceVisibleDurationSeconds: thumbnailStripSourceVisibleDurationSeconds,
            onMarkerSeek: { seconds in
                onSeek(seconds, true)
            },
            onSuggestionSeek: { suggestionID, seconds in
                guard let suggestion = suggestedMarkers.first(where: { $0.id == suggestionID }) else {
                    onSeek(seconds, true)
                    return
                }
                onSuggestionSeek(suggestion)
            },
            onSuggestionDoubleClick: { suggestionID, seconds in
                guard let suggestion = suggestedMarkers.first(where: { $0.id == suggestionID }) else {
                    onSeek(seconds, true)
                    return
                }
                onSuggestionDoubleClick(suggestion)
            },
            onInteractiveSeek: onSeek,
            onPlayheadDragStateChanged: onPlayheadDragStateChanged,
            onClipBoundaryDragStateChanged: onClipBoundaryDragStateChanged,
            onPlayheadDragEdgePan: onPlayheadDragEdgePan,
            onSetStart: onSetStart,
            onSetEnd: onSetEnd,
            onHoverChanged: onHoverChanged,
            onPointerTimeChanged: onPointerTimeChanged,
            onHostViewAvailable: onHostViewAvailable
        )
        .overlay(alignment: .bottomLeading) {
            DisplayTimecodeText(seconds: visibleStartSeconds)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(Color.white.opacity(0.9))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.black.opacity(0.78))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .stroke(Color.white.opacity(0.08), lineWidth: 0.6)
                )
                .padding(.leading, 6)
                .padding(.bottom, 4)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .bottomTrailing) {
            DisplayTimecodeText(seconds: visibleEndSeconds)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(Color.white.opacity(0.9))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.black.opacity(0.78))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .stroke(Color.white.opacity(0.08), lineWidth: 0.6)
                )
                .padding(.trailing, 6)
                .padding(.bottom, 4)
                .allowsHitTesting(false)
        }
        .onChange(of: range) { onViewportChange() }
        .task(id: captureFrameFlashToken) {
            guard captureFrameFlashToken > 0 else { return }
            withAnimation(.easeOut(duration: 0.08)) {
                isPlayheadCaptureFlashing = true
            }
            try? await Task.sleep(nanoseconds: 220_000_000)
            withAnimation(.easeOut(duration: 0.2)) {
                isPlayheadCaptureFlashing = false
            }
        }
    }
}
