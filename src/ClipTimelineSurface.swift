import AppKit
import AVFoundation
import Foundation
import QuartzCore
import SwiftUI

final class WaveformRasterHostView: NSView {
    struct MarkerHotspot {
        let id: UUID
        let seconds: Double
        let x: CGFloat
        let isSuggestion: Bool
        let toolTip: String?
        let hitRect: CGRect?

        init(
            id: UUID,
            seconds: Double,
            x: CGFloat,
            isSuggestion: Bool,
            toolTip: String?,
            hitRect: CGRect? = nil
        ) {
            self.id = id
            self.seconds = seconds
            self.x = x
            self.isSuggestion = isSuggestion
            self.toolTip = toolTip
            self.hitRect = hitRect
        }
    }

    let surfaceLayer = CALayer()
    let backgroundLayer = CALayer()
    let rulerBaselineLayer = CALayer()
    let rulerTicksLayer = CAShapeLayer()
    let rulerLabelsLayer = CALayer()
    let selectionFillLayer = CALayer()
    let selectionFillMaskLayer = CAShapeLayer()
    let selectionOutlineLayer = CAShapeLayer()
    let selectionFlashLayer = CALayer()
    let selectionFlashMaskLayer = CAShapeLayer()
    let startEdgeGlowLayer = CAGradientLayer()
    let endEdgeGlowLayer = CAGradientLayer()
    let startBoundaryPulseLayer = CAGradientLayer()
    let endBoundaryPulseLayer = CAGradientLayer()
    let thumbnailClipLayer = CALayer()
    let thumbnailPlaceholderLayer = CAGradientLayer()
    let thumbnailLayer = CALayer()
    let thumbnailSeparatorLayer = CALayer()
    let waveformClipLayer = CALayer()
    let waveformTintLayer = CALayer()
    let waveformMaskLayer = CALayer()
    let markerContainerLayer = CALayer()
    let suggestionContainerLayer = CALayer()
    let playheadLayer = CALayer()
    weak var player: AVPlayer?
    var clipStartSeconds: Double = 0
    var clipEndSeconds: Double = 0
    var totalDurationSeconds: Double = 0
    var visibleStartSeconds: Double = 0
    var visibleEndSeconds: Double = 1
    var timecodeDisplayStyle: TimecodeFormatConfiguration = TimecodeDisplayStyle.precise.format
    var timecodeFrameRate: Double?
    var showsThumbnailStrip = false
    var thumbnailStripHeight: CGFloat = 0
    var suggestionLaneCount = 0
    var modelPlayheadSeconds: Double = 0
    var playheadDisplayWidth: CGFloat = 2
    var isDarkAppearance = false
    var highlightedClipBoundary: ClipBoundaryHighlight?
    private var livePlaybackDisplayLink: CADisplayLink?
    private var playbackAnchorSeconds: Double = 0
    private var playbackAnchorHostTime: CFTimeInterval = 0
    private var playbackAnchorRate: Float = 0
    private var hasPlaybackAnchor = false
    private var lastDragSampleHostTime: CFTimeInterval = 0
    var onMarkerSeek: ((Double) -> Void)?
    var onSuggestionSeek: ((UUID, Double) -> Void)?
    var onSuggestionDoubleClick: ((UUID, Double) -> Void)?
    var onInteractiveSeek: ((Double, Bool) -> Void)?
    var onPlayheadDragStateChanged: ((Bool) -> Void)?
    var onClipBoundaryDragStateChanged: ((Bool) -> Void)?
    var onPlayheadDragEdgePan: ((CGFloat, CGFloat) -> Void)?
    var onSetStart: ((Double) -> Void)?
    var onSetEnd: ((Double) -> Void)?
    var onHoverChanged: ((Bool) -> Void)?
    var onPointerTimeChanged: ((Double?) -> Void)?
    var markerHotspots: [MarkerHotspot] = []
    var markerLayersByID: [UUID: CALayer] = [:]
    var thumbnailTileLayersByKey: [String: CALayer] = [:]
    private var trackingAreaRef: NSTrackingArea?
    private var markerCursorActive = false
    private let markerHitTolerance: CGFloat = 12
    private var isDraggingPlayhead = false
    private var isDraggingStartEdge = false
    private var isDraggingEndEdge = false
    private var benchmarkPlayheadDragLocationX: CGFloat?
    private var isPointerInside = false
    private var isStartEdgeHovered = false
    private var isEndEdgeHovered = false
    private var lastDecorationSignature: Int?
    var dragPlayheadSeconds: Double?
    private var lastDragCommitTimestamp: CFTimeInterval = 0
    private var hoveredMarkerID: UUID? {
        didSet {
            applyMarkerHoverState(animated: true)
        }
    }
    private var lastStartEdgeGlowOpacity: Float = 0
    private var lastEndEdgeGlowOpacity: Float = 0
    private var lastStartBoundaryPulseOpacity: Float = 0
    private var lastEndBoundaryPulseOpacity: Float = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        surfaceLayer.isGeometryFlipped = true
        surfaceLayer.masksToBounds = false
        layer?.addSublayer(surfaceLayer)
        backgroundLayer.actions = [
            "bounds": NSNull(),
            "position": NSNull(),
            "backgroundColor": NSNull()
        ]
        backgroundLayer.cornerCurve = .continuous
        backgroundLayer.cornerRadius = UIRadius.small
        surfaceLayer.addSublayer(backgroundLayer)
        rulerBaselineLayer.actions = [
            "bounds": NSNull(),
            "position": NSNull(),
            "backgroundColor": NSNull()
        ]
        surfaceLayer.addSublayer(rulerBaselineLayer)
        rulerTicksLayer.actions = [
            "path": NSNull(),
            "bounds": NSNull(),
            "position": NSNull(),
            "strokeColor": NSNull()
        ]
        rulerTicksLayer.fillColor = nil
        rulerTicksLayer.lineCap = .square
        surfaceLayer.addSublayer(rulerTicksLayer)
        rulerLabelsLayer.actions = [
            "sublayers": NSNull(),
            "bounds": NSNull(),
            "position": NSNull()
        ]
        rulerLabelsLayer.isGeometryFlipped = true
        surfaceLayer.addSublayer(rulerLabelsLayer)
        selectionFillLayer.actions = [
            "bounds": NSNull(),
            "position": NSNull(),
            "backgroundColor": NSNull(),
            "opacity": NSNull(),
            "cornerRadius": NSNull()
        ]
        selectionFillMaskLayer.actions = [
            "path": NSNull(),
            "bounds": NSNull(),
            "position": NSNull()
        ]
        selectionFillLayer.mask = selectionFillMaskLayer
        selectionFillLayer.zPosition = 30
        surfaceLayer.addSublayer(selectionFillLayer)
        selectionOutlineLayer.actions = [
            "path": NSNull(),
            "strokeColor": NSNull(),
            "lineWidth": NSNull(),
            "opacity": NSNull()
        ]
        selectionOutlineLayer.fillColor = nil
        selectionOutlineLayer.zPosition = 31
        surfaceLayer.addSublayer(selectionOutlineLayer)
        selectionFlashLayer.actions = [
            "bounds": NSNull(),
            "position": NSNull(),
            "backgroundColor": NSNull(),
            "opacity": NSNull(),
            "cornerRadius": NSNull()
        ]
        selectionFlashMaskLayer.actions = [
            "path": NSNull(),
            "bounds": NSNull(),
            "position": NSNull()
        ]
        selectionFlashLayer.mask = selectionFlashMaskLayer
        selectionFlashLayer.zPosition = 32
        surfaceLayer.addSublayer(selectionFlashLayer)
        for edgeLayer in [startEdgeGlowLayer, endEdgeGlowLayer, startBoundaryPulseLayer, endBoundaryPulseLayer] {
            edgeLayer.actions = [
                "bounds": NSNull(),
                "position": NSNull(),
                "colors": NSNull(),
                "opacity": NSNull()
            ]
            edgeLayer.startPoint = CGPoint(x: 0, y: 0.5)
            edgeLayer.endPoint = CGPoint(x: 1, y: 0.5)
            edgeLayer.zPosition = 33
            surfaceLayer.addSublayer(edgeLayer)
        }
        thumbnailClipLayer.masksToBounds = true
        thumbnailClipLayer.cornerCurve = .continuous
        thumbnailClipLayer.cornerRadius = UIRadius.small
        thumbnailClipLayer.backgroundColor = NSColor.black.withAlphaComponent(0.14).cgColor
        thumbnailClipLayer.actions = [
            "bounds": NSNull(),
            "position": NSNull(),
            "opacity": NSNull(),
            "backgroundColor": NSNull()
        ]
        thumbnailPlaceholderLayer.actions = [
            "bounds": NSNull(),
            "position": NSNull(),
            "colors": NSNull(),
            "opacity": NSNull()
        ]
        thumbnailPlaceholderLayer.startPoint = CGPoint(x: 0, y: 0.5)
        thumbnailPlaceholderLayer.endPoint = CGPoint(x: 1, y: 0.5)
        thumbnailPlaceholderLayer.colors = [
            NSColor.white.withAlphaComponent(0.05).cgColor,
            NSColor.white.withAlphaComponent(0.09).cgColor,
            NSColor.white.withAlphaComponent(0.05).cgColor
        ]
        thumbnailPlaceholderLayer.locations = [0, 0.5, 1]
        thumbnailPlaceholderLayer.opacity = 0
        thumbnailLayer.contentsGravity = .resize
        thumbnailLayer.magnificationFilter = .linear
        thumbnailLayer.minificationFilter = .trilinear
        thumbnailLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
        thumbnailLayer.actions = [
            "contents": NSNull(),
            "contentsRect": NSNull(),
            "bounds": NSNull(),
            "position": NSNull(),
            "opacity": NSNull()
        ]
        thumbnailSeparatorLayer.actions = [
            "bounds": NSNull(),
            "position": NSNull(),
            "backgroundColor": NSNull(),
            "opacity": NSNull()
        ]
        thumbnailSeparatorLayer.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
        thumbnailSeparatorLayer.opacity = 0
        waveformClipLayer.masksToBounds = true
        waveformClipLayer.cornerCurve = .continuous
        waveformClipLayer.cornerRadius = UIRadius.small
        waveformTintLayer.mask = waveformMaskLayer
        waveformTintLayer.actions = [
            "backgroundColor": NSNull(),
            "bounds": NSNull(),
            "position": NSNull()
        ]
        waveformMaskLayer.contentsGravity = .resize
        waveformMaskLayer.magnificationFilter = .linear
        waveformMaskLayer.minificationFilter = .linear
        waveformMaskLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
        waveformMaskLayer.actions = [
            "contents": NSNull(),
            "contentsRect": NSNull(),
            "bounds": NSNull(),
            "position": NSNull()
        ]
        markerContainerLayer.actions = [
            "sublayers": NSNull(),
            "bounds": NSNull(),
            "position": NSNull()
        ]
        markerContainerLayer.masksToBounds = false
        markerContainerLayer.isGeometryFlipped = true
        suggestionContainerLayer.actions = [
            "sublayers": NSNull(),
            "bounds": NSNull(),
            "position": NSNull()
        ]
        suggestionContainerLayer.masksToBounds = false
        playheadLayer.backgroundColor = NSColor.systemRed.cgColor
        playheadLayer.actions = [
            "bounds": NSNull(),
            "position": NSNull(),
            "opacity": NSNull(),
            "shadowOpacity": NSNull(),
            "shadowRadius": NSNull()
        ]
        thumbnailClipLayer.addSublayer(thumbnailPlaceholderLayer)
        thumbnailClipLayer.addSublayer(thumbnailLayer)
        thumbnailClipLayer.zPosition = 20
        surfaceLayer.addSublayer(thumbnailClipLayer)
        thumbnailSeparatorLayer.zPosition = 21
        surfaceLayer.addSublayer(thumbnailSeparatorLayer)
        waveformClipLayer.addSublayer(waveformTintLayer)
        waveformClipLayer.zPosition = 22
        surfaceLayer.addSublayer(waveformClipLayer)
        markerContainerLayer.zPosition = 40
        surfaceLayer.addSublayer(markerContainerLayer)
        suggestionContainerLayer.zPosition = 41
        surfaceLayer.addSublayer(suggestionContainerLayer)
        playheadLayer.zPosition = 50
        surfaceLayer.addSublayer(playheadLayer)
    }

    deinit {
        stopLivePlaybackTimer()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let window, window !== newWindow {
            NotificationCenter.default.removeObserver(
                self, name: NSWindow.didChangeOcclusionStateNotification, object: window
            )
            stopLivePlaybackTimer()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowOcclusionDidChange),
            name: NSWindow.didChangeOcclusionStateNotification,
            object: window
        )
        updateLivePlaybackTimerState()
    }

    @objc private func windowOcclusionDidChange() {
        updateLivePlaybackTimerState()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let options: NSTrackingArea.Options = [
            .activeInKeyWindow,
            .inVisibleRect,
            .mouseMoved,
            .mouseEnteredAndExited
        ]
        let area = NSTrackingArea(rect: .zero, options: options, owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingAreaRef = area
    }

    private func markerNear(point: NSPoint) -> MarkerHotspot? {
        // Shared hover/click hit test so both behaviors match exactly.
        markerHotspots.first {
            if let hitRect = $0.hitRect {
                return hitRect.contains(point)
            }
            return abs($0.x - point.x) <= markerHitTolerance
        }
    }

    private var visibleDuration: Double {
        max(0.0001, visibleEndSeconds - visibleStartSeconds)
    }

    private var rulerHeight: CGFloat { TimelineSuggestionLayout.rulerHeight }
    private var thumbnailGap: CGFloat { showsThumbnailStrip ? 4 : 0 }
    private var edgeHoverProximity: CGFloat { 22 }
    private var edgeGlowWidth: CGFloat {
        let selectionWidth = abs(xPosition(for: clipEndSeconds) - xPosition(for: clipStartSeconds))
        return min(max(selectionWidth * 0.18, 18), 44)
    }

    private var rulerTextColor: NSColor {
        if isDarkAppearance {
            return NSColor.white.withAlphaComponent(0.55)
        }
        return NSColor.labelColor.withAlphaComponent(0.55)
    }

    private var rulerTickColor: NSColor {
        if isDarkAppearance {
            return NSColor.white.withAlphaComponent(0.18)
        }
        return NSColor.labelColor.withAlphaComponent(0.18)
    }

    private var rulerBaselineColor: NSColor {
        if isDarkAppearance {
            return NSColor.white.withAlphaComponent(0.10)
        }
        return NSColor.labelColor.withAlphaComponent(0.10)
    }

    private func xPosition(for seconds: Double) -> CGFloat {
        let local = (seconds - visibleStartSeconds) / visibleDuration
        return CGFloat(local) * bounds.width
    }

    private func timeValue(forX x: CGFloat) -> Double {
        guard bounds.width > 0 else { return modelPlayheadSeconds }
        let ratio = min(max(0, x / bounds.width), 1.0)
        return min(totalDurationSeconds, max(0, visibleStartSeconds + (Double(ratio) * visibleDuration)))
    }

    func timelineRect() -> CGRect {
        TimelineSuggestionLayout.timelineRect(
            in: bounds,
            laneCount: suggestionLaneCount
        )
    }

    func thumbnailStripRect() -> CGRect {
        let fullRect = timelineRect()
        guard showsThumbnailStrip, thumbnailStripHeight > 0 else { return .zero }
        let maxHeight = max(0, fullRect.height - 18)
        let stripHeight = min(thumbnailStripHeight, maxHeight)
        guard stripHeight > 0 else { return .zero }
        return CGRect(x: fullRect.minX, y: fullRect.minY, width: fullRect.width, height: stripHeight)
    }

    func waveformRect() -> CGRect {
        let fullRect = timelineRect()
        let stripRect = thumbnailStripRect()
        guard !stripRect.isEmpty else { return fullRect }
        let waveformY = stripRect.maxY + thumbnailGap
        return CGRect(
            x: fullRect.minX,
            y: waveformY,
            width: fullRect.width,
            height: max(1, fullRect.maxY - waveformY)
        )
    }

    private func updateCursorForInteraction() {
        if hoveredMarkerID != nil {
            if !markerCursorActive {
                NSCursor.pointingHand.set()
                markerCursorActive = true
            }
            return
        }
        if markerCursorActive {
            markerCursorActive = false
        }
        if isDraggingStartEdge || isDraggingEndEdge {
            NSCursor.closedHand.set()
        } else if isStartEdgeHovered || isEndEdgeHovered {
            NSCursor.resizeLeftRight.set()
        } else {
            NSCursor.arrow.set()
        }
    }

    private func updateHoverState(at point: NSPoint) {
        guard !isDraggingStartEdge, !isDraggingEndEdge else { return }
        onPointerTimeChanged?(timeValue(forX: point.x))
        if let marker = markerNear(point: point) {
            hoveredMarkerID = marker.id
            toolTip = marker.toolTip
            isStartEdgeHovered = false
            isEndEdgeHovered = false
            updateTimelineDecorationLayers()
            updateCursorForInteraction()
            return
        }
        hoveredMarkerID = nil
        toolTip = nil
        let startDistance = abs(point.x - xPosition(for: clipStartSeconds))
        let endDistance = abs(point.x - xPosition(for: clipEndSeconds))
        let nearStart = startDistance <= edgeHoverProximity
        let nearEnd = endDistance <= edgeHoverProximity
        if nearStart && nearEnd {
            isStartEdgeHovered = startDistance <= endDistance
            isEndEdgeHovered = !isStartEdgeHovered
        } else {
            isStartEdgeHovered = nearStart
            isEndEdgeHovered = nearEnd
        }
        updateTimelineDecorationLayers()
        updateCursorForInteraction()
    }

    private func snappedPlayheadFrame(for seconds: Double) -> CGRect {
        let timelineRect = timelineRect()
        let local = (seconds - visibleStartSeconds) / visibleDuration
        let x = CGFloat(local) * timelineRect.width
        // Match the paused playhead's physical-pixel grid during playback and dragging.
        let scale = window?.backingScaleFactor ?? 1
        let snappedX = (x * scale).rounded() / scale
        let height = timelineRect.height + 8
        return CGRect(
            x: snappedX - (playheadDisplayWidth / 2.0),
            y: timelineRect.minY - 4,
            width: playheadDisplayWidth,
            height: height
        )
    }

    private func applyDisplayedPlayhead(_ seconds: Double) {
        let targetFrame = snappedPlayheadFrame(for: seconds)
        let visible = targetFrame.midX >= -6 && targetFrame.midX <= (bounds.width + 6)
        let opacity: Float = visible ? 1 : 0
        if playheadLayer.frame != targetFrame || playheadLayer.opacity != opacity {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            playheadLayer.frame = targetFrame
            playheadLayer.opacity = opacity
            CATransaction.commit()
        }
        PlayheadDiagnostics.shared.noteVisualPlayheadUpdate(source: "host_apply_displayed_playhead", seconds: seconds)
    }

    private func predictedPlaybackSeconds(at hostTime: CFTimeInterval) -> Double {
        guard hasPlaybackAnchor else { return modelPlayheadSeconds }
        let elapsed = max(0, hostTime - playbackAnchorHostTime)
        let predicted = playbackAnchorSeconds + (Double(playbackAnchorRate) * elapsed)
        return min(totalDurationSeconds, max(0, predicted))
    }

    private func animateDraggedPlayhead(to seconds: Double, forceDisplaySync: Bool = false) {
        let clamped = min(totalDurationSeconds, max(0, seconds))
        lastDragSampleHostTime = CACurrentMediaTime()
        applyDisplayedPlayhead(clamped)
    }

    fileprivate func updatePlaybackAnchor(seconds: Double, rate: Float, forceDisplaySync: Bool = false) {
        let clampedSeconds = min(totalDurationSeconds, max(0, seconds))
        let now = CACurrentMediaTime()
        let priorPrediction = predictedPlaybackSeconds(at: now)
        let shouldResyncDisplay =
            forceDisplaySync ||
            !hasPlaybackAnchor ||
            abs(priorPrediction - clampedSeconds) > (1.0 / 45.0) ||
            abs(playbackAnchorRate - rate) > 0.001

        playbackAnchorSeconds = clampedSeconds
        playbackAnchorHostTime = now
        playbackAnchorRate = rate
        hasPlaybackAnchor = true

        if shouldResyncDisplay {
            applyDisplayedPlayhead(clampedSeconds)
        }
    }

    private func rulerMajorStep(for visibleDuration: Double) -> Double {
        let candidates: [Double] = [
            1.0 / 30.0, 1.0 / 15.0, 0.1, 0.2, 0.5,
            1, 2, 5, 10, 15, 30, 60, 120, 300, 600
        ]
        for step in candidates where (visibleDuration / step) <= 10 {
            return step
        }
        return candidates.last ?? 600
    }

    private func rulerMinorDivisions(for majorStep: Double) -> Int {
        if majorStep >= 60 { return 6 }
        if majorStep >= 1 { return 5 }
        return 2
    }

    private func rulerLabel(for seconds: Double, majorStep: Double) -> String {
        let clamped = max(0, seconds)
        let whole = Int(clamped)
        let hours = whole / 3600
        let minutes = (whole % 3600) / 60
        let secs = whole % 60
        if majorStep < 1 {
            let centiseconds = Int(((clamped - floor(clamped)) * 100).rounded())
            if hours > 0 {
                return String(format: "%d:%02d:%02d.%02d", hours, minutes, secs, centiseconds)
            }
            return String(format: "%02d:%02d.%02d", minutes, secs, centiseconds)
        }
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

    private func makeRulerTicks(majorStep: Double, minorStep: Double) -> (minor: [CGFloat], major: [(CGFloat, Double)]) {
        var minorTicks: [CGFloat] = []
        var majorTicks: [(CGFloat, Double)] = []
        let epsilon = minorStep * 0.001
        var t = floor(visibleStartSeconds / minorStep) * minorStep
        var guardCount = 0
        while t <= (visibleEndSeconds + minorStep) && guardCount < 10_000 {
            let x = xPosition(for: t)
            if x >= -1 && x <= bounds.width + 1 {
                let majorRatio = t / majorStep
                if abs(majorRatio - majorRatio.rounded()) <= epsilon {
                    majorTicks.append((x, t))
                } else {
                    minorTicks.append(x)
                }
            }
            t += minorStep
            guardCount += 1
        }
        return (minorTicks, majorTicks)
    }

    private func filterLabeledMajorTicks(_ majorTicks: [(CGFloat, Double)], minLabelSpacing: CGFloat = 72) -> [(CGFloat, Double)] {
        var labeled: [(CGFloat, Double)] = []
        var lastX = -CGFloat.greatestFiniteMagnitude
        for tick in majorTicks where tick.0 - lastX >= minLabelSpacing {
            labeled.append(tick)
            lastX = tick.0
        }
        return labeled
    }

    func updateTimelineDecorationLayers() {
        let diagnosticsStart = CACurrentMediaTime()
        var hasher = Hasher()
        hasher.combine(Int((bounds.width * 10).rounded()))
        hasher.combine(Int((bounds.height * 10).rounded()))
        hasher.combine(Int((visibleStartSeconds * 1000).rounded()))
        hasher.combine(Int((visibleEndSeconds * 1000).rounded()))
        hasher.combine(Int((clipStartSeconds * 1000).rounded()))
        hasher.combine(Int((clipEndSeconds * 1000).rounded()))
        hasher.combine(isDarkAppearance)
        hasher.combine(isPointerInside)
        hasher.combine(isStartEdgeHovered)
        hasher.combine(isEndEdgeHovered)
        hasher.combine(isDraggingStartEdge)
        hasher.combine(isDraggingEndEdge)
        hasher.combine(highlightedClipBoundary)
        let decorationSignature = hasher.finalize()
        guard decorationSignature != lastDecorationSignature else { return }
        lastDecorationSignature = decorationSignature

        let timelineRect = timelineRect()
        let backingScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let pixel = CGFloat(1.0 / backingScale)
        func snapToPixel(_ value: CGFloat) -> CGFloat {
            (value / pixel).rounded() * pixel
        }
        backgroundLayer.frame = bounds
        backgroundLayer.backgroundColor = NSColor.black.withAlphaComponent(isPointerInside ? 0.16 : 0.12).cgColor

        rulerBaselineLayer.frame = CGRect(x: 0, y: rulerHeight - 0.8, width: bounds.width, height: 0.8)
        rulerBaselineLayer.backgroundColor = rulerBaselineColor.cgColor

        let majorStep = rulerMajorStep(for: visibleDuration)
        let minorStep = majorStep / Double(max(1, rulerMinorDivisions(for: majorStep)))
        let ticks = makeRulerTicks(majorStep: majorStep, minorStep: minorStep)
        let path = CGMutablePath()
        for tick in ticks.minor {
            path.move(to: CGPoint(x: tick, y: rulerHeight - 4))
            path.addLine(to: CGPoint(x: tick, y: rulerHeight - 1))
        }
        for tick in ticks.major {
            path.move(to: CGPoint(x: tick.0, y: rulerHeight - 7))
            path.addLine(to: CGPoint(x: tick.0, y: rulerHeight - 1))
        }
        rulerTicksLayer.frame = CGRect(x: 0, y: 0, width: bounds.width, height: rulerHeight)
        rulerTicksLayer.path = path
        rulerTicksLayer.strokeColor = rulerTickColor.cgColor
        rulerTicksLayer.lineWidth = 1

        let labeledTicks = filterLabeledMajorTicks(ticks.major)
        rulerLabelsLayer.frame = CGRect(x: 0, y: 0, width: bounds.width, height: rulerHeight)
        rulerLabelsLayer.sublayers = labeledTicks.map { tick in
            let label = CATextLayer()
            label.contentsScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
            label.string = NSAttributedString(
                string: rulerLabel(for: tick.1, majorStep: majorStep),
                attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize(for: .mini), weight: .regular),
                    .foregroundColor: rulerTextColor
                ]
            )
            label.alignmentMode = .left
            label.truncationMode = .none
            label.frame = CGRect(x: tick.0 + 2, y: 0, width: 80, height: rulerHeight)
            return label
        }

        let selectionStartX = min(xPosition(for: clipStartSeconds), xPosition(for: clipEndSeconds))
        let selectionEndX = max(xPosition(for: clipStartSeconds), xPosition(for: clipEndSeconds))
        let drawSelectionStartX = snapToPixel(max(0, selectionStartX))
        let drawSelectionEndX = snapToPixel(min(bounds.width, selectionEndX))
        let drawSelectionWidth = max(0, drawSelectionEndX - drawSelectionStartX)
        let hasSelection = drawSelectionWidth > 0.5
        let selectionLocalRect = CGRect(
            x: drawSelectionStartX,
            y: 0,
            width: drawSelectionWidth,
            height: timelineRect.height
        )
        selectionFillLayer.frame = timelineRect
        selectionFillLayer.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.38).cgColor
        selectionFillLayer.cornerRadius = UIRadius.small
        selectionFillLayer.opacity = hasSelection ? 1.0 : 0.0
        selectionFillMaskLayer.frame = selectionFillLayer.bounds
        selectionFillMaskLayer.path = hasSelection
            ? CGPath(
                roundedRect: selectionLocalRect,
                cornerWidth: UIRadius.small,
                cornerHeight: UIRadius.small,
                transform: nil
            )
            : nil

        selectionOutlineLayer.frame = timelineRect
        selectionOutlineLayer.opacity = hasSelection ? 1.0 : 0.0
        selectionOutlineLayer.lineWidth = (isStartEdgeHovered || isEndEdgeHovered || isDraggingStartEdge || isDraggingEndEdge) ? 3.4 : 3.0
        selectionOutlineLayer.strokeColor = NSColor.controlAccentColor.withAlphaComponent(isPointerInside ? 0.98 : 0.92).cgColor
        if hasSelection {
            selectionOutlineLayer.path = CGPath(
                roundedRect: selectionLocalRect,
                cornerWidth: UIRadius.small,
                cornerHeight: UIRadius.small,
                transform: nil
            )
        } else {
            selectionOutlineLayer.path = nil
        }

        selectionFlashLayer.frame = timelineRect
        selectionFlashLayer.cornerRadius = UIRadius.small
        selectionFlashLayer.backgroundColor = NSColor.white.withAlphaComponent(1.0).cgColor
        selectionFlashLayer.opacity = hasSelection ? selectionFlashLayer.opacity : 0.0
        selectionFlashMaskLayer.frame = selectionFlashLayer.bounds
        selectionFlashMaskLayer.path = hasSelection
            ? CGPath(
                roundedRect: selectionLocalRect,
                cornerWidth: UIRadius.small,
                cornerHeight: UIRadius.small,
                transform: nil
            )
            : nil

        let startX = snapToPixel(xPosition(for: clipStartSeconds))
        let endX = snapToPixel(xPosition(for: clipEndSeconds))
        let edgeWidth = edgeGlowWidth
        let edgeHeight = timelineRect.height
        let startGlowOpacity: Float = isDraggingStartEdge ? 1.0 : (isStartEdgeHovered ? 0.78 : 0.0)
        let endGlowOpacity: Float = isDraggingEndEdge ? 1.0 : (isEndEdgeHovered ? 0.78 : 0.0)
        startEdgeGlowLayer.frame = CGRect(x: startX, y: timelineRect.minY, width: edgeWidth, height: edgeHeight)
        startEdgeGlowLayer.colors = [NSColor.controlAccentColor.withAlphaComponent(CGFloat(startGlowOpacity)).cgColor, NSColor.clear.cgColor]
        let targetStartGlowOpacity: Float = hasSelection ? startGlowOpacity : 0
        animateLayerOpacityIfNeeded(
            startEdgeGlowLayer,
            from: lastStartEdgeGlowOpacity,
            to: targetStartGlowOpacity,
            duration: 0.16
        )
        startEdgeGlowLayer.opacity = targetStartGlowOpacity
        lastStartEdgeGlowOpacity = targetStartGlowOpacity
        endEdgeGlowLayer.frame = CGRect(x: max(startX, endX - edgeWidth), y: timelineRect.minY, width: edgeWidth, height: edgeHeight)
        endEdgeGlowLayer.colors = [NSColor.clear.cgColor, NSColor.controlAccentColor.withAlphaComponent(CGFloat(endGlowOpacity)).cgColor]
        let targetEndGlowOpacity: Float = hasSelection ? endGlowOpacity : 0
        animateLayerOpacityIfNeeded(
            endEdgeGlowLayer,
            from: lastEndEdgeGlowOpacity,
            to: targetEndGlowOpacity,
            duration: 0.16
        )
        endEdgeGlowLayer.opacity = targetEndGlowOpacity
        lastEndEdgeGlowOpacity = targetEndGlowOpacity

        let startPulseOpacity: Float = highlightedClipBoundary == .start ? 0.95 : 0
        let endPulseOpacity: Float = highlightedClipBoundary == .end ? 0.95 : 0
        startBoundaryPulseLayer.frame = CGRect(x: startX, y: timelineRect.minY, width: edgeWidth, height: edgeHeight)
        startBoundaryPulseLayer.colors = [NSColor.controlAccentColor.withAlphaComponent(CGFloat(startPulseOpacity)).cgColor, NSColor.clear.cgColor]
        let targetStartPulseOpacity: Float = hasSelection ? startPulseOpacity : 0
        animateLayerOpacityIfNeeded(
            startBoundaryPulseLayer,
            from: lastStartBoundaryPulseOpacity,
            to: targetStartPulseOpacity,
            duration: 0.16
        )
        startBoundaryPulseLayer.opacity = targetStartPulseOpacity
        lastStartBoundaryPulseOpacity = targetStartPulseOpacity
        endBoundaryPulseLayer.frame = CGRect(x: max(startX, endX - edgeWidth), y: timelineRect.minY, width: edgeWidth, height: edgeHeight)
        endBoundaryPulseLayer.colors = [NSColor.clear.cgColor, NSColor.controlAccentColor.withAlphaComponent(CGFloat(endPulseOpacity)).cgColor]
        let targetEndPulseOpacity: Float = hasSelection ? endPulseOpacity : 0
        animateLayerOpacityIfNeeded(
            endBoundaryPulseLayer,
            from: lastEndBoundaryPulseOpacity,
            to: targetEndPulseOpacity,
            duration: 0.16
        )
        endBoundaryPulseLayer.opacity = targetEndPulseOpacity
        lastEndBoundaryPulseOpacity = targetEndPulseOpacity
        PlayheadDiagnostics.shared.noteDecorationUpdate(duration: CACurrentMediaTime() - diagnosticsStart)
    }

    private func animateLayerOpacityIfNeeded(_ layer: CALayer, from oldValue: Float, to newValue: Float, duration: CFTimeInterval) {
        guard oldValue != newValue else { return }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = layer.presentation()?.opacity ?? oldValue
        animation.toValue = newValue
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        animation.isRemovedOnCompletion = true
        layer.add(animation, forKey: "opacityTransition")
    }

    func triggerSelectionFlash() {
        let flashIn = CABasicAnimation(keyPath: "opacity")
        flashIn.fromValue = 0.0
        flashIn.toValue = 0.52
        flashIn.duration = 0.14
        flashIn.timingFunction = CAMediaTimingFunction(name: .easeOut)
        flashIn.autoreverses = false
        flashIn.isRemovedOnCompletion = true
        selectionFlashLayer.add(flashIn, forKey: "selectionFlashIn")

        let flashOut = CABasicAnimation(keyPath: "opacity")
        flashOut.beginTime = CACurrentMediaTime() + 0.26
        flashOut.fromValue = 0.52
        flashOut.toValue = 0.0
        flashOut.duration = 0.34
        flashOut.timingFunction = CAMediaTimingFunction(name: .easeOut)
        flashOut.fillMode = .both
        flashOut.isRemovedOnCompletion = true
        selectionFlashLayer.add(flashOut, forKey: "selectionFlashOut")
    }

    private func updateInteractiveDrag(at point: NSPoint, forceCommit: Bool) {
        let target = timeValue(forX: point.x)
        PlayheadDiagnostics.shared.noteScrubInput(source: "host_interactive_drag", seconds: target)
        dragPlayheadSeconds = target
        animateDraggedPlayhead(to: target, forceDisplaySync: forceCommit && lastDragSampleHostTime == 0)
        onPlayheadDragEdgePan?(point.x, bounds.width)

        let now = CACurrentMediaTime()
        // Keep the visible line immediate, but reduce actual seek pressure while dragging.
        // Lower seek cadence generally feels smoother than trying to seek on every drag event.
        let commitInterval = 1.0 / 30.0
        guard forceCommit || (now - lastDragCommitTimestamp) >= commitInterval else { return }
        lastDragCommitTimestamp = now
        PlayheadDiagnostics.shared.noteModelWrite("host_interactive_seek_dispatch")
        onInteractiveSeek?(target, forceCommit)
    }

    func applyMarkerHoverState(animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        for (id, layer) in markerLayersByID {
            let isHighlighted = (layer.value(forKey: "isHighlighted") as? Bool) ?? false
            let isRangeSuggestion =
                (layer.value(forKey: "isRangeSuggestion") as? Bool) ?? false
            let isHovered = id == hoveredMarkerID

            if isRangeSuggestion {
                layer.removeAnimation(forKey: "hoverShadowOpacity")
                layer.removeAnimation(forKey: "hoverShadowRadius")
                layer.removeAnimation(forKey: "hoverScaleX")
                layer.removeAnimation(forKey: "hoverScaleY")
                layer.removeAnimation(forKey: "hoverScale")
                layer.shadowOpacity = isHighlighted ? 0.35 : 0
                layer.shadowRadius = isHighlighted ? 7 : 0
                layer.transform = CATransform3DIdentity
                continue
            }

            let targetShadowOpacity: Float = {
                if isHighlighted && isHovered { return 0.86 }
                if isHighlighted { return 0.6 }
                if isHovered { return 0.38 }
                return 0.0
            }()
            let targetShadowRadius: CGFloat = {
                if isHighlighted && isHovered { return 6.2 }
                if isHighlighted { return 4.0 }
                if isHovered { return 3.0 }
                return 0.0
            }()
            let targetScale: CGFloat = {
                if isHighlighted && isHovered { return 1.12 }
                if isHighlighted { return 1.0 }
                if isHovered { return 1.08 }
                return 1.0
            }()

            if animated {
                let shadowAnim = CABasicAnimation(keyPath: "shadowOpacity")
                shadowAnim.fromValue = layer.presentation()?.shadowOpacity ?? layer.shadowOpacity
                shadowAnim.toValue = targetShadowOpacity
                shadowAnim.duration = 0.12
                shadowAnim.timingFunction = CAMediaTimingFunction(name: .easeOut)
                shadowAnim.isRemovedOnCompletion = true
                layer.add(shadowAnim, forKey: "hoverShadowOpacity")

                let radiusAnim = CABasicAnimation(keyPath: "shadowRadius")
                radiusAnim.fromValue = layer.presentation()?.shadowRadius ?? layer.shadowRadius
                radiusAnim.toValue = targetShadowRadius
                radiusAnim.duration = 0.12
                radiusAnim.timingFunction = CAMediaTimingFunction(name: .easeOut)
                radiusAnim.isRemovedOnCompletion = true
                layer.add(radiusAnim, forKey: "hoverShadowRadius")

                let scaleAnim = CABasicAnimation(keyPath: "transform.scale")
                scaleAnim.fromValue =
                    (layer.presentation()?.value(forKeyPath: "transform.scale") as? CGFloat) ?? 1.0
                scaleAnim.toValue = targetScale
                scaleAnim.duration = 0.12
                scaleAnim.timingFunction = CAMediaTimingFunction(name: .easeOut)
                scaleAnim.isRemovedOnCompletion = true
                layer.add(scaleAnim, forKey: "hoverScale")
            }

            layer.shadowOpacity = targetShadowOpacity
            layer.shadowRadius = targetShadowRadius
            layer.transform = CATransform3DMakeScale(targetScale, targetScale, 1)
        }
        CATransaction.commit()
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        updateHoverState(at: point)
        super.mouseMoved(with: event)
    }

    override func mouseEntered(with event: NSEvent) {
        isPointerInside = true
        onHoverChanged?(true)
        updateTimelineDecorationLayers()
        updateHoverState(at: convert(event.locationInWindow, from: nil))
        super.mouseEntered(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        hoveredMarkerID = nil
        toolTip = nil
        isPointerInside = false
        isStartEdgeHovered = false
        isEndEdgeHovered = false
        onHoverChanged?(false)
        onPointerTimeChanged?(nil)
        updateTimelineDecorationLayers()
        updateCursorForInteraction()
        super.mouseExited(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let marker = markerNear(point: point) {
            applyDisplayedPlayhead(marker.seconds)
            if marker.isSuggestion {
                if event.clickCount >= 2 {
                    onSuggestionDoubleClick?(marker.id, marker.seconds)
                } else {
                    onSuggestionSeek?(marker.id, marker.seconds)
                }
            } else {
                onMarkerSeek?(marker.seconds)
            }
            return
        }

        let startDistance = abs(point.x - xPosition(for: clipStartSeconds))
        let endDistance = abs(point.x - xPosition(for: clipEndSeconds))
        if startDistance <= edgeHoverProximity && startDistance <= endDistance {
            isDraggingStartEdge = true
            onClipBoundaryDragStateChanged?(true)
            isStartEdgeHovered = true
            isEndEdgeHovered = false
            updateTimelineDecorationLayers()
            updateCursorForInteraction()
            onSetStart?(min(max(0, timeValue(forX: point.x)), clipEndSeconds))
            return
        }
        if endDistance <= edgeHoverProximity {
            isDraggingEndEdge = true
            onClipBoundaryDragStateChanged?(true)
            isEndEdgeHovered = true
            isStartEdgeHovered = false
            updateTimelineDecorationLayers()
            updateCursorForInteraction()
            onSetEnd?(max(min(totalDurationSeconds, timeValue(forX: point.x)), clipStartSeconds))
            return
        }

        isDraggingPlayhead = true
        lastDragCommitTimestamp = 0
        lastDragSampleHostTime = 0
        onPlayheadDragStateChanged?(true)

        updateInteractiveDrag(at: point, forceCommit: true)
        updateLivePlaybackTimerState()
    }

    func beginBenchmarkPlayheadDrag(atX x: CGFloat) {
        let point = benchmarkPlayheadPoint(forX: x)
        benchmarkPlayheadDragLocationX = point.x
        isDraggingStartEdge = false
        isDraggingEndEdge = false
        isDraggingPlayhead = true
        lastDragCommitTimestamp = 0
        lastDragSampleHostTime = 0
        onPlayheadDragStateChanged?(true)
        updateInteractiveDrag(at: point, forceCommit: true)
        updateLivePlaybackTimerState()
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if isDraggingStartEdge {
            onSetStart?(min(max(0, timeValue(forX: point.x)), clipEndSeconds))
            onPointerTimeChanged?(timeValue(forX: point.x))
            return
        }
        if isDraggingEndEdge {
            onSetEnd?(max(min(totalDurationSeconds, timeValue(forX: point.x)), clipStartSeconds))
            onPointerTimeChanged?(timeValue(forX: point.x))
            return
        }
        guard isDraggingPlayhead else {
            super.mouseDragged(with: event)
            return
        }
        updateInteractiveDrag(at: point, forceCommit: false)
    }

    func updateBenchmarkPlayheadDrag(atX x: CGFloat) {
        guard isDraggingPlayhead else { return }
        benchmarkPlayheadDragLocationX = x
        let point = benchmarkPlayheadPoint(forX: x)
        updateInteractiveDrag(at: point, forceCommit: false)
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if isDraggingStartEdge {
            onSetStart?(min(max(0, timeValue(forX: point.x)), clipEndSeconds))
            isDraggingStartEdge = false
            onClipBoundaryDragStateChanged?(false)
            updateHoverState(at: point)
            updateTimelineDecorationLayers()
            return
        }
        if isDraggingEndEdge {
            onSetEnd?(max(min(totalDurationSeconds, timeValue(forX: point.x)), clipStartSeconds))
            isDraggingEndEdge = false
            onClipBoundaryDragStateChanged?(false)
            updateHoverState(at: point)
            updateTimelineDecorationLayers()
            return
        }
        guard isDraggingPlayhead else {
            super.mouseUp(with: event)
            return
        }
        updateInteractiveDrag(at: point, forceCommit: true)
        isDraggingPlayhead = false
        benchmarkPlayheadDragLocationX = nil
        dragPlayheadSeconds = nil
        lastDragSampleHostTime = 0
        playheadLayer.removeAnimation(forKey: "dragPlayheadPosition")
        playheadLayer.removeAnimation(forKey: "dragPlayheadOpacity")
        onPlayheadDragStateChanged?(false)
        updateLivePlaybackTimerState()
    }

    func endBenchmarkPlayheadDrag(atX x: CGFloat) {
        guard isDraggingPlayhead else { return }
        benchmarkPlayheadDragLocationX = x
        let point = benchmarkPlayheadPoint(forX: x)
        updateInteractiveDrag(at: point, forceCommit: true)
        isDraggingPlayhead = false
        benchmarkPlayheadDragLocationX = nil
        dragPlayheadSeconds = nil
        lastDragSampleHostTime = 0
        playheadLayer.removeAnimation(forKey: "dragPlayheadPosition")
        playheadLayer.removeAnimation(forKey: "dragPlayheadOpacity")
        onPlayheadDragStateChanged?(false)
        updateLivePlaybackTimerState()
    }

    override func layout() {
        super.layout()
        surfaceLayer.frame = bounds
        backgroundLayer.frame = bounds
        let thumbnailRect = thumbnailStripRect()
        thumbnailClipLayer.frame = thumbnailRect
        thumbnailPlaceholderLayer.frame = thumbnailClipLayer.bounds
        thumbnailLayer.frame = thumbnailClipLayer.bounds
        thumbnailSeparatorLayer.frame = CGRect(
            x: 0,
            y: thumbnailRect.maxY + 1,
            width: bounds.width,
            height: 1
        )
        waveformClipLayer.frame = waveformRect()
        waveformTintLayer.frame = waveformClipLayer.bounds
        waveformMaskLayer.frame = waveformTintLayer.bounds
        markerContainerLayer.frame = timelineRect()
        suggestionContainerLayer.frame = surfaceLayer.bounds
        updateTimelineDecorationLayers()
        PlayheadDiagnostics.shared.noteLayoutPass(source: "waveform_host_layout")
    }

    private final class DisplayLinkTarget: NSObject {
        weak var view: WaveformRasterHostView?

        @objc func tick(_ displayLink: CADisplayLink) {
            view?.tickLivePlayhead()
        }
    }

    private func startLivePlaybackTimerIfNeeded() {
        guard livePlaybackDisplayLink == nil else { return }
        let target = DisplayLinkTarget()
        target.view = self
        let displayLink = displayLink(target: target, selector: #selector(DisplayLinkTarget.tick(_:)))
        livePlaybackDisplayLink = displayLink
        displayLink.add(to: .main, forMode: .common)
    }

    private func stopLivePlaybackTimer() {
        livePlaybackDisplayLink?.invalidate()
        livePlaybackDisplayLink = nil
    }

    func updateLivePlaybackTimerState() {
        let isPlaying = (player?.rate ?? 0) != 0
        if let window, isDraggingPlayhead || (isPlaying && window.occlusionState.contains(.visible)) {
            startLivePlaybackTimerIfNeeded()
            return
        }

        stopLivePlaybackTimer()
        guard !isPlaying else { return }
        if player != nil {
            updatePlaybackAnchor(seconds: modelPlayheadSeconds, rate: 0, forceDisplaySync: true)
        } else {
            hasPlaybackAnchor = false
            playbackAnchorRate = 0
        }
    }

    private func benchmarkPlayheadPoint(forX x: CGFloat) -> NSPoint {
        let clampedX = min(max(0, x), bounds.width)
        let timelineRect = timelineRect()
        let y = timelineRect.minY + (timelineRect.height * 0.5)
        return NSPoint(x: clampedX, y: y)
    }

    private func tickLivePlayhead() {
        if isDraggingPlayhead {
            if let benchmarkPlayheadDragLocationX {
                let sampledPoint = benchmarkPlayheadPoint(forX: benchmarkPlayheadDragLocationX)
                updateInteractiveDrag(at: sampledPoint, forceCommit: false)
                return
            }
            if let window {
                let sampledPoint = convert(window.mouseLocationOutsideOfEventStream, from: nil)
                updateInteractiveDrag(at: sampledPoint, forceCommit: false)
            }
            return
        }

        guard let player, player.rate != 0 else {
            stopLivePlaybackTimer()
            return
        }
        let predicted = predictedPlaybackSeconds(at: CACurrentMediaTime())
        applyDisplayedPlayhead(predicted)
    }
}

@MainActor
final class WaveformRasterCoordinator {
    private struct RasterSize: Hashable {
        let width: Int
        let usesDetailedBars: Bool

        init(zoomBucket: Double) {
            width = Int(min(98_304, max(4_096, (1_024.0 * zoomBucket).rounded())))
            usesDetailedBars = zoomBucket >= 32
        }
    }

    private var zoomRenderBuckets: [Double] = [1, 2, 4, 8, 16, 32, 64, 96, 128, 192, 256]
    private(set) var cachedSessionID: UUID?
    private(set) var cachedSamples: [Double] = []
    private var cachedBucketImages: [RasterSize: CGImage] = [:]
    private var bucketAccessOrder: [RasterSize] = []
    private var bucketImageBytes = 0
    // A single maximum-width alpha mask costs 9 MiB.
    private let bucketImageByteLimit = 48 * 1_024 * 1_024
    var lastAppliedContentsRect: CGRect = .null
    var lastContentsRectUpdateTime: CFTimeInterval = 0
    var lastAppliedBounds: CGRect = .zero
    private var renderTask: Task<Void, Never>?
    private var requestedSize: RasterSize?
    private weak var maskLayer: CALayer?

    deinit { renderTask?.cancel() }

    var lastPlayheadJumpAnimationToken: Int = -1
    var lastPlayheadCaptureFlashing: Bool = false
    var lastHighlightedMarkerID: UUID?
    var lastHighlightedSuggestionID: UUID?
    var lastMarkerLayoutSignature: Int?
    var lastQuickExportFlashToken: Int = 0
    var lastStaticTimelineSignature: Int?
    var lastCaptureMarkers: [CaptureTimelineMarker] = []
    var lastSuggestions: [SmartMarkerSuggestion] = []
    var suggestionLaneByID: [UUID: Int] = [:]
    var lastThumbnailTilesRevision: Int = -1
    var lastThumbnailStripLoading = false
    var lastShowsThumbnailStrip = false
    var lastThumbnailStripHeight: CGFloat = -1

    func setZoomRenderBuckets(_ buckets: [Double]) {
        guard buckets != zoomRenderBuckets else { return }
        let normalized = Array(Set(buckets.map { max(1, $0) })).sorted()
        guard !normalized.isEmpty, normalized != zoomRenderBuckets else { return }
        zoomRenderBuckets = normalized
        let keep = Set(normalized.map(RasterSize.init))
        for bucket in bucketAccessOrder.filter({ !keep.contains($0) }) {
            removeCachedImage(for: bucket)
        }
    }

    @discardableResult
    func rebuildImageIfNeeded(sessionID: UUID, samples: [Double]) -> Bool {
        let needsRebuild =
            cachedSessionID != sessionID ||
            cachedSamples.count != samples.count

        guard needsRebuild else { return false }

        cachedSessionID = sessionID
        cachedSamples = samples
        cachedBucketImages = [:]
        bucketAccessOrder = []
        bucketImageBytes = 0
        lastAppliedContentsRect = .null
        lastContentsRectUpdateTime = 0
        lastAppliedBounds = .zero
        renderTask?.cancel()
        renderTask = nil
        requestedSize = nil
        maskLayer?.contents = nil
        lastMarkerLayoutSignature = nil
        lastStaticTimelineSignature = nil
        lastThumbnailTilesRevision = -1
        lastThumbnailStripLoading = false
        lastShowsThumbnailStrip = false
        lastThumbnailStripHeight = -1
        return true
    }

    func updateMask(_ layer: CALayer, zoomBucket: Double) {
        let size = RasterSize(zoomBucket: zoomBucket)
        guard size != requestedSize || layer !== maskLayer else { return }
        renderTask?.cancel()
        renderTask = nil
        requestedSize = size
        maskLayer = layer
        if let cached = cachedBucketImages[size] {
            bucketAccessOrder.removeAll { $0 == size }
            bucketAccessOrder.append(size)
            layer.contents = cached
            return
        }

        // Every mask spans the entire source. Keep panning the current mask
        // with contentsRect while rendering the newly requested resolution.
        renderTask = Task.detached(priority: .userInitiated) { [weak self, samples = cachedSamples] in
            let start = CACurrentMediaTime()
            let peaks = Self.makePeaks(samples: samples, targetWidth: size.width)
            guard !Task.isCancelled else { return }
            let image = Self.makeWaveformMask(
                peaks: peaks, height: 96, usesDetailedBars: size.usesDetailedBars
            )
            await self?.finishRender(image, size: size, duration: CACurrentMediaTime() - start)
        }
    }

    private func finishRender(_ image: CGImage?, size: RasterSize, duration: CFTimeInterval) {
        // Check cancellation on the main actor, including when a different
        // source has requested the same size while this task was queued.
        guard !Task.isCancelled, requestedSize == size else { return }
        renderTask = nil
        guard let image else {
            requestedSize = nil
            return
        }
        let imageBytes = image.bytesPerRow * image.height
        while bucketImageBytes + imageBytes > bucketImageByteLimit, let oldest = bucketAccessOrder.first {
            removeCachedImage(for: oldest)
        }
        cachedBucketImages[size] = image
        bucketAccessOrder.append(size)
        bucketImageBytes += imageBytes
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        maskLayer?.contents = image
        CATransaction.commit()
        PlayheadDiagnostics.shared.noteWaveformImageRebuild(duration: duration)
    }

    private func removeCachedImage(for size: RasterSize) {
        if let image = cachedBucketImages.removeValue(forKey: size) {
            bucketImageBytes -= image.bytesPerRow * image.height
        }
        bucketAccessOrder.removeAll { $0 == size }
    }

    nonisolated private static func makePeaks(samples: [Double], targetWidth: Int) -> [Double] {
        let width = max(1, targetWidth)
        let n = samples.count - 1
        var peaks = Array(repeating: 0.0, count: width)
        for x in 0..<width {
            if x.isMultiple(of: 1024), Task.isCancelled { return [] }
            let startRatio = Double(x) / Double(width)
            let endRatio = Double(x + 1) / Double(width)
            var startIndex = Int((startRatio * Double(n)).rounded(.down))
            var endIndex = Int((endRatio * Double(n)).rounded(.up))
            startIndex = min(max(0, startIndex), n)
            endIndex = min(max(startIndex, endIndex), n)
            var peak = 0.0
            var sumSquares = 0.0
            var sampleCounter = 0
            var i = startIndex
            while i <= endIndex {
                let sample = samples[i]
                peak = max(peak, sample)
                sumSquares += sample * sample
                sampleCounter += 1
                i += 1
            }

            guard sampleCounter > 0 else {
                peaks[x] = 0
                continue
            }

            // When zoomed out, a pure max envelope overstates brief spikes and stops
            // matching the perceived loudness of the audio. Blend toward RMS for
            // downsampled buckets, but keep some transient energy so short events
            // still show up.
            if endIndex > startIndex {
                let rms = sqrt(sumSquares / Double(sampleCounter))
                peaks[x] = max(rms, peak * 0.4)
            } else {
                peaks[x] = peak
            }
        }
        return peaks
    }

    nonisolated private static func makeWaveformMask(
        peaks: [Double],
        height: Int,
        usesDetailedBars: Bool
    ) -> CGImage? {
        guard !peaks.isEmpty else { return nil }

        let width = peaks.count
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: nil,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.alphaOnly.rawValue)
        ) else {
            return nil
        }

        context.setShouldAntialias(false)
        context.interpolationQuality = .none
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(gray: 1, alpha: 1)

        let baselineY = 2.0
        let maxBarHeight = max(1.0, CGFloat(height) - 4.0)

        let minNormalizedBar: Double = {
            if usesDetailedBars { return 0.02 }
            return 0.01
        }()

        for x in 0..<width {
            if x.isMultiple(of: 1024), Task.isCancelled { return nil }
            if usesDetailedBars && x % 2 != 0 {
                continue
            }
            let peak = peaks[x]
            let normalized = max(minNormalizedBar, min(1.0, peak))
            let amp = CGFloat(normalized) * maxBarHeight
            let rect = CGRect(x: CGFloat(x), y: baselineY, width: 1, height: amp)
            context.fill(rect)
        }

        return context.makeImage()
    }

    func bestZoomRenderBucket(for zoomLevel: Double) -> Double {
        for bucket in zoomRenderBuckets where bucket >= zoomLevel {
            return bucket
        }
        return zoomRenderBuckets.last ?? max(1, zoomLevel)
    }
}

struct WaveformRasterLayerView: NSViewRepresentable, Equatable {
    let player: AVPlayer
    let sourceSessionID: UUID
    let samples: [Double]
    let zoomLevel: Double
    let renderBuckets: [Double]
    let clipStartSeconds: Double
    let clipEndSeconds: Double
    let totalDurationSeconds: Double
    let visibleStartSeconds: Double
    let visibleEndSeconds: Double
    let timecodeDisplayStyle: TimecodeFormatConfiguration
    let timecodeFrameRate: Double?
    let isDarkAppearance: Bool
    let playheadSeconds: Double
    let playheadJumpFromSeconds: Double
    let playheadJumpAnimationToken: Int
    let isPlayheadCaptureFlashing: Bool
    let captureMarkers: [CaptureTimelineMarker]
    let suggestedMarkers: [SmartMarkerSuggestion]
    let highlightedMarkerID: UUID?
    let highlightedSuggestionID: UUID?
    let highlightedClipBoundary: ClipBoundaryHighlight?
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
    let onMarkerSeek: (Double) -> Void
    let onSuggestionSeek: (UUID, Double) -> Void
    let onSuggestionDoubleClick: (UUID, Double) -> Void
    let onInteractiveSeek: (Double, Bool) -> Void
    let onPlayheadDragStateChanged: (Bool) -> Void
    let onClipBoundaryDragStateChanged: (Bool) -> Void
    let onPlayheadDragEdgePan: (CGFloat, CGFloat) -> Void
    let onSetStart: (Double) -> Void
    let onSetEnd: (Double) -> Void
    let onHoverChanged: (Bool) -> Void
    let onPointerTimeChanged: (Double?) -> Void
    let onHostViewAvailable: (WaveformRasterHostView) -> Void

    static func == (lhs: WaveformRasterLayerView, rhs: WaveformRasterLayerView) -> Bool {
        lhs.sourceSessionID == rhs.sourceSessionID &&
        ObjectIdentifier(lhs.player) == ObjectIdentifier(rhs.player) &&
        lhs.samples.count == rhs.samples.count &&
        abs(lhs.zoomLevel - rhs.zoomLevel) < 0.0001 &&
        lhs.renderBuckets == rhs.renderBuckets &&
        abs(lhs.clipStartSeconds - rhs.clipStartSeconds) < 0.0001 &&
        abs(lhs.clipEndSeconds - rhs.clipEndSeconds) < 0.0001 &&
        abs(lhs.totalDurationSeconds - rhs.totalDurationSeconds) < 0.0001 &&
        abs(lhs.visibleStartSeconds - rhs.visibleStartSeconds) < 0.0001 &&
        abs(lhs.visibleEndSeconds - rhs.visibleEndSeconds) < 0.0001 &&
        lhs.timecodeDisplayStyle == rhs.timecodeDisplayStyle &&
        lhs.timecodeFrameRate == rhs.timecodeFrameRate &&
        lhs.isDarkAppearance == rhs.isDarkAppearance &&
        abs(lhs.playheadSeconds - rhs.playheadSeconds) < 0.0001 &&
        abs(lhs.playheadJumpFromSeconds - rhs.playheadJumpFromSeconds) < 0.0001 &&
        lhs.playheadJumpAnimationToken == rhs.playheadJumpAnimationToken &&
        lhs.isPlayheadCaptureFlashing == rhs.isPlayheadCaptureFlashing &&
        lhs.captureMarkers == rhs.captureMarkers &&
        lhs.suggestedMarkers == rhs.suggestedMarkers &&
        lhs.highlightedMarkerID == rhs.highlightedMarkerID &&
        lhs.highlightedSuggestionID == rhs.highlightedSuggestionID &&
        lhs.highlightedClipBoundary == rhs.highlightedClipBoundary &&
        lhs.showsThumbnailStrip == rhs.showsThumbnailStrip &&
        abs(lhs.thumbnailStripHeight - rhs.thumbnailStripHeight) < 0.0001 &&
        lhs.thumbnailTilesRevision == rhs.thumbnailTilesRevision &&
        lhs.thumbnailStripRevision == rhs.thumbnailStripRevision &&
        lhs.thumbnailStripShouldCrossfade == rhs.thumbnailStripShouldCrossfade &&
        lhs.isThumbnailStripLoading == rhs.isThumbnailStripLoading &&
        abs(lhs.thumbnailStripSourceStartSeconds - rhs.thumbnailStripSourceStartSeconds) < 0.0001 &&
        abs(lhs.thumbnailStripSourceEndSeconds - rhs.thumbnailStripSourceEndSeconds) < 0.0001 &&
        abs(lhs.thumbnailStripSourceVisibleDurationSeconds - rhs.thumbnailStripSourceVisibleDurationSeconds) < 0.0001 &&
        lhs.quickExportFlashToken == rhs.quickExportFlashToken
    }

    func makeCoordinator() -> WaveformRasterCoordinator {
        WaveformRasterCoordinator()
    }

    func makeNSView(context: Context) -> WaveformRasterHostView {
        let view = WaveformRasterHostView()
        view.onMarkerSeek = onMarkerSeek
        view.onSuggestionSeek = onSuggestionSeek
        view.onSuggestionDoubleClick = onSuggestionDoubleClick
        view.onInteractiveSeek = onInteractiveSeek
        view.onPlayheadDragStateChanged = onPlayheadDragStateChanged
        view.onClipBoundaryDragStateChanged = onClipBoundaryDragStateChanged
        view.onPlayheadDragEdgePan = onPlayheadDragEdgePan
        view.onSetStart = onSetStart
        view.onSetEnd = onSetEnd
        view.onHoverChanged = onHoverChanged
        view.onPointerTimeChanged = onPointerTimeChanged
        onHostViewAvailable(view)
        return view
    }

    func updateNSView(_ nsView: WaveformRasterHostView, context: Context) {
        let diagnosticsStart = CACurrentMediaTime()
        nsView.onMarkerSeek = onMarkerSeek
        nsView.onSuggestionSeek = onSuggestionSeek
        nsView.onSuggestionDoubleClick = onSuggestionDoubleClick
        nsView.onInteractiveSeek = onInteractiveSeek
        nsView.onPlayheadDragStateChanged = onPlayheadDragStateChanged
        nsView.onClipBoundaryDragStateChanged = onClipBoundaryDragStateChanged
        nsView.onPlayheadDragEdgePan = onPlayheadDragEdgePan
        nsView.onSetStart = onSetStart
        nsView.onSetEnd = onSetEnd
        nsView.onHoverChanged = onHoverChanged
        nsView.onPointerTimeChanged = onPointerTimeChanged
        onHostViewAvailable(nsView)
        nsView.player = player
        nsView.clipStartSeconds = clipStartSeconds
        nsView.clipEndSeconds = clipEndSeconds
        nsView.totalDurationSeconds = totalDurationSeconds
        let viewportChanged = nsView.visibleStartSeconds != visibleStartSeconds ||
            nsView.visibleEndSeconds != visibleEndSeconds
        nsView.visibleStartSeconds = visibleStartSeconds
        nsView.visibleEndSeconds = visibleEndSeconds
        nsView.timecodeDisplayStyle = timecodeDisplayStyle
        nsView.timecodeFrameRate = timecodeFrameRate
        nsView.modelPlayheadSeconds = playheadSeconds
        nsView.isDarkAppearance = isDarkAppearance
        nsView.highlightedClipBoundary = highlightedClipBoundary
        // Lane assignments depend on the full list, even when only a subset is visible.
        let coordinator = context.coordinator
        let suggestionsChanged = coordinator.lastSuggestions != suggestedMarkers
        let capturesChanged = coordinator.lastCaptureMarkers != captureMarkers
        if capturesChanged {
            coordinator.lastCaptureMarkers = captureMarkers
        }
        if suggestionsChanged {
            coordinator.lastSuggestions = suggestedMarkers
            coordinator.suggestionLaneByID = TimelineSuggestionLayout.laneAssignments(
                for: suggestedMarkers.map {
                    TimelineSuggestionInterval(
                        id: $0.id,
                        startSeconds: $0.seconds,
                        endSeconds: $0.endSeconds ?? $0.seconds
                    )
                }
            )
        }
        let suggestionLaneByID = coordinator.suggestionLaneByID
        let previousLaneCount = nsView.suggestionLaneCount
        if suggestionsChanged || viewportChanged {
            var laneCount = 0
            for suggestion in suggestedMarkers {
                let endSeconds = suggestion.endSeconds ?? suggestion.seconds
                guard endSeconds >= visibleStartSeconds,
                      suggestion.seconds <= visibleEndSeconds,
                      let lane = suggestionLaneByID[suggestion.id] else { continue }
                laneCount = max(laneCount, lane + 1)
            }
            nsView.suggestionLaneCount = laneCount
        }
        let suggestionGeometryChanged = previousLaneCount != nsView.suggestionLaneCount
        let thumbnailGeometryChanged =
            nsView.showsThumbnailStrip != showsThumbnailStrip ||
            abs(nsView.thumbnailStripHeight - thumbnailStripHeight) > 0.0001 ||
            suggestionGeometryChanged
        nsView.showsThumbnailStrip = showsThumbnailStrip
        nsView.thumbnailStripHeight = thumbnailStripHeight
        context.coordinator.setZoomRenderBuckets(renderBuckets)

        let duration = max(0.0001, totalDurationSeconds)
        let rawStartNorm = min(max(0, visibleStartSeconds / duration), 1.0)
        let rawEndNorm = min(max(rawStartNorm + 0.000001, visibleEndSeconds / duration), 1.0)
        let zoomBucket = context.coordinator.bestZoomRenderBucket(for: zoomLevel)
        var staticTimelineHasher = Hasher()
        staticTimelineHasher.combine(sourceSessionID)
        staticTimelineHasher.combine(samples.count)
        staticTimelineHasher.combine(isDarkAppearance)
        staticTimelineHasher.combine(Int((totalDurationSeconds * 1000).rounded()))
        staticTimelineHasher.combine(Int((visibleStartSeconds * 1000).rounded()))
        staticTimelineHasher.combine(Int((visibleEndSeconds * 1000).rounded()))
        staticTimelineHasher.combine(timecodeDisplayStyle)
        staticTimelineHasher.combine(timecodeFrameRate)
        staticTimelineHasher.combine(Int((clipStartSeconds * 1000).rounded()))
        staticTimelineHasher.combine(Int((clipEndSeconds * 1000).rounded()))
        staticTimelineHasher.combine(Int((zoomBucket * 1000).rounded()))
        staticTimelineHasher.combine(showsThumbnailStrip)
        staticTimelineHasher.combine(Int((thumbnailStripHeight * 10).rounded()))
        staticTimelineHasher.combine(highlightedMarkerID)
        staticTimelineHasher.combine(highlightedClipBoundary)
        staticTimelineHasher.combine(Int((nsView.bounds.width * 10).rounded()))
        staticTimelineHasher.combine(Int((nsView.bounds.height * 10).rounded()))
        staticTimelineHasher.combine(highlightedSuggestionID)
        let staticTimelineSignature = staticTimelineHasher.finalize()
        let needsFullTimelineUpdate = capturesChanged || suggestionsChanged || suggestionGeometryChanged ||
            coordinator.lastStaticTimelineSignature != staticTimelineSignature

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let timelineRect = nsView.timelineRect()
        let thumbnailRect = nsView.thumbnailStripRect()
        let waveformRect = nsView.waveformRect()

        let boundsChanged = !nsView.bounds.equalTo(coordinator.lastAppliedBounds)
        if boundsChanged || thumbnailGeometryChanged {
            nsView.surfaceLayer.frame = nsView.bounds
            nsView.backgroundLayer.frame = nsView.bounds
            nsView.thumbnailClipLayer.frame = thumbnailRect
            nsView.thumbnailPlaceholderLayer.frame = nsView.thumbnailClipLayer.bounds
            nsView.thumbnailLayer.frame = nsView.thumbnailClipLayer.bounds
            nsView.thumbnailSeparatorLayer.frame = CGRect(
                x: 0,
                y: thumbnailRect.maxY + 1,
                width: nsView.bounds.width,
                height: 1
            )
            nsView.waveformClipLayer.frame = waveformRect
            nsView.waveformTintLayer.frame = nsView.waveformClipLayer.bounds
            nsView.waveformMaskLayer.frame = nsView.waveformTintLayer.bounds
            nsView.markerContainerLayer.frame = timelineRect
            nsView.suggestionContainerLayer.frame = nsView.surfaceLayer.bounds
            context.coordinator.lastAppliedBounds = nsView.bounds
        }

        let needsThumbnailUpdate =
            context.coordinator.lastThumbnailTilesRevision != thumbnailTilesRevision ||
            context.coordinator.lastThumbnailStripLoading != isThumbnailStripLoading ||
            context.coordinator.lastShowsThumbnailStrip != showsThumbnailStrip ||
            abs(context.coordinator.lastThumbnailStripHeight - thumbnailStripHeight) > 0.0001 ||
            thumbnailGeometryChanged

        if needsThumbnailUpdate {
            nsView.thumbnailClipLayer.isHidden = !showsThumbnailStrip
            nsView.thumbnailSeparatorLayer.opacity = showsThumbnailStrip ? 1.0 : 0.0
            if showsThumbnailStrip {
                nsView.thumbnailClipLayer.backgroundColor = NSColor.black.withAlphaComponent(isThumbnailStripLoading ? 0.18 : 0.12).cgColor
                nsView.thumbnailLayer.contents = nil
                let activeKeys = Set(thumbnailTiles.map(\.cacheKey))
                for (key, layer) in nsView.thumbnailTileLayersByKey where !activeKeys.contains(key) {
                    layer.removeFromSuperlayer()
                    nsView.thumbnailTileLayersByKey.removeValue(forKey: key)
                }

                let shouldCrossfadeThumbnails =
                    thumbnailStripShouldCrossfade &&
                    !thumbnailTiles.isEmpty &&
                    context.coordinator.lastThumbnailTilesRevision >= 0 &&
                    context.coordinator.lastThumbnailTilesRevision != thumbnailTilesRevision
                if shouldCrossfadeThumbnails {
                    let transition = CATransition()
                    transition.type = .fade
                    transition.duration = 0.12
                    transition.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    transition.isRemovedOnCompletion = true
                    nsView.thumbnailLayer.add(transition, forKey: "thumbnailCrossfade")
                }

                for (index, tile) in thumbnailTiles.enumerated() {
                    let tileLayer: CALayer
                    if let existing = nsView.thumbnailTileLayersByKey[tile.cacheKey] {
                        tileLayer = existing
                    } else {
                        let created = CALayer()
                        created.contentsGravity = .resize
                        created.magnificationFilter = .linear
                        created.minificationFilter = .trilinear
                        created.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
                        created.actions = [
                            "contents": NSNull(),
                            "bounds": NSNull(),
                            "position": NSNull(),
                            "opacity": NSNull()
                        ]
                        nsView.thumbnailLayer.addSublayer(created)
                        nsView.thumbnailTileLayersByKey[tile.cacheKey] = created
                        tileLayer = created
                    }
                    tileLayer.zPosition = CGFloat(index)
                    tileLayer.contents = tile.image
                    tileLayer.opacity = 1.0
                }

                nsView.thumbnailLayer.opacity = thumbnailTiles.isEmpty ? 0.0 : 1.0
                nsView.thumbnailPlaceholderLayer.opacity = thumbnailTiles.isEmpty ? 1.0 : 0.0
            } else {
                for layer in nsView.thumbnailTileLayersByKey.values {
                    layer.removeFromSuperlayer()
                }
                nsView.thumbnailTileLayersByKey.removeAll(keepingCapacity: false)
                nsView.thumbnailLayer.contents = nil
                nsView.thumbnailLayer.opacity = 0.0
                nsView.thumbnailPlaceholderLayer.opacity = 0.0
            }
            context.coordinator.lastThumbnailTilesRevision = thumbnailTilesRevision
            context.coordinator.lastThumbnailStripLoading = isThumbnailStripLoading
            context.coordinator.lastShowsThumbnailStrip = showsThumbnailStrip
            context.coordinator.lastThumbnailStripHeight = thumbnailStripHeight
        }

        if showsThumbnailStrip, !thumbnailTiles.isEmpty,
           needsThumbnailUpdate || viewportChanged || boundsChanged {
            let pointsPerSecond = max(1, thumbnailRect.width) / CGFloat(max(0.0001, visibleEndSeconds - visibleStartSeconds))
            for tile in thumbnailTiles {
                guard let tileLayer = nsView.thumbnailTileLayersByKey[tile.cacheKey] else { continue }
                let originX = CGFloat(tile.startSeconds - visibleStartSeconds) * pointsPerSecond
                let displayWidth = max(1, CGFloat(tile.endSeconds - tile.startSeconds) * pointsPerSecond)
                tileLayer.frame = CGRect(
                    x: originX,
                    y: 0,
                    width: displayWidth,
                    height: thumbnailRect.height
                )
            }
        }

        if needsFullTimelineUpdate {
            context.coordinator.rebuildImageIfNeeded(
                sessionID: sourceSessionID,
                samples: samples
            )

            nsView.updateTimelineDecorationLayers()

            if !context.coordinator.cachedSamples.isEmpty {
                coordinator.updateMask(nsView.waveformMaskLayer, zoomBucket: zoomBucket)
                let usesDetailedBars = zoomBucket >= 32
                let waveColor = isDarkAppearance ? NSColor(calibratedWhite: 1, alpha: 1) : NSColor.labelColor
                let waveOpacity: CGFloat = usesDetailedBars
                    ? (isDarkAppearance ? 0.64 : 0.58)
                    : (isDarkAppearance ? 0.43 : 0.37)
                let tint = waveColor.withAlphaComponent(waveOpacity).cgColor
                if nsView.waveformTintLayer.backgroundColor != tint {
                    nsView.waveformTintLayer.backgroundColor = tint
                }
                nsView.waveformMaskLayer.magnificationFilter = usesDetailedBars ? .nearest : .linear
                let newContentsRect = CGRect(
                    x: rawStartNorm,
                    y: 0,
                    width: max(0.000001, rawEndNorm - rawStartNorm),
                    height: 1
                )

                if !newContentsRect.equalTo(context.coordinator.lastAppliedContentsRect) {
                    let oldRect = context.coordinator.lastAppliedContentsRect
                    let now = CACurrentMediaTime()
                    let lastUpdate = context.coordinator.lastContentsRectUpdateTime
                    // A second step before the recenter finishes should follow
                    // input immediately, including any markers already moving.
                    let isContinuousViewportInteraction = lastUpdate > 0 && (now - lastUpdate) < 0.22
                    if isContinuousViewportInteraction {
                        nsView.waveformMaskLayer.removeAnimation(forKey: "viewportRecenter")
                        nsView.markerContainerLayer.removeAnimation(forKey: "viewportRecenterMarkers")
                    }
                    if oldRect != .null {
                        let deltaX = abs(newContentsRect.origin.x - oldRect.origin.x)
                        let deltaWidth = abs(newContentsRect.width - oldRect.width)
                        if (deltaX > 0.01 || deltaWidth > 0.01) && !isContinuousViewportInteraction {
                            let anim = CABasicAnimation(keyPath: "contentsRect")
                            anim.fromValue = oldRect
                            anim.toValue = newContentsRect
                            anim.duration = 0.20
                            anim.timingFunction = CAMediaTimingFunction(name: .easeOut)
                            anim.isRemovedOnCompletion = true
                            nsView.waveformMaskLayer.add(anim, forKey: "viewportRecenter")
                        }
                    }
                    nsView.waveformMaskLayer.contentsRect = newContentsRect
                    context.coordinator.lastAppliedContentsRect = newContentsRect

                    if oldRect != .null {
                        let deltaX = abs(newContentsRect.origin.x - oldRect.origin.x)
                        if deltaX > 0.01 && !isContinuousViewportInteraction {
                            let normWidth = max(0.000001, newContentsRect.width)
                            let markerScrollShiftX = CGFloat((newContentsRect.origin.x - oldRect.origin.x) / normWidth) * nsView.bounds.width
                            if markerScrollShiftX != 0 {
                                let markerPan = CABasicAnimation(keyPath: "sublayerTransform.translation.x")
                                markerPan.fromValue = markerScrollShiftX
                                markerPan.toValue = 0
                                markerPan.duration = 0.22
                                markerPan.timingFunction = CAMediaTimingFunction(name: .easeOut)
                                markerPan.isRemovedOnCompletion = true
                                nsView.markerContainerLayer.add(markerPan, forKey: "viewportRecenterMarkers")
                            }
                        }
                    }
                    context.coordinator.lastContentsRectUpdateTime = now
                }
            } else {
                nsView.waveformMaskLayer.contents = nil
            }
            context.coordinator.lastStaticTimelineSignature = staticTimelineSignature
        }

        let visibleDuration = max(0.0001, visibleEndSeconds - visibleStartSeconds)
        let width = nsView.bounds.width
        func xPosition(for seconds: Double) -> CGFloat {
            let local = seconds - visibleStartSeconds
            return CGFloat(local / visibleDuration) * timelineRect.width
        }
        let backingScale = nsView.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let pixel = CGFloat(1.0 / backingScale)
        func snapToPixel(_ value: CGFloat) -> CGFloat {
            (value / pixel).rounded() * pixel
        }

        let displayedPlayheadSeconds = nsView.dragPlayheadSeconds ?? playheadSeconds
        let playheadX = snapToPixel(xPosition(for: displayedPlayheadSeconds))
        let playheadWidth: CGFloat = isPlayheadCaptureFlashing ? 3.6 : 2.0
        nsView.playheadDisplayWidth = playheadWidth
        let isInterpolatingPlayback = nsView.dragPlayheadSeconds == nil && player.rate != 0
        let hostOwnsPlayheadDisplay = nsView.dragPlayheadSeconds != nil || isInterpolatingPlayback
        if nsView.dragPlayheadSeconds == nil {
            nsView.updatePlaybackAnchor(
                seconds: playheadSeconds,
                rate: player.rate,
                forceDisplaySync: !isInterpolatingPlayback
            )
        }
        nsView.updateLivePlaybackTimerState()
        let playheadHeight = timelineRect.height + 8
        let targetPlayheadFrame = CGRect(
            x: playheadX - (playheadWidth / 2.0),
            y: timelineRect.minY - 4,
            width: playheadWidth,
            height: playheadHeight
        )
        if !hostOwnsPlayheadDisplay, playheadJumpAnimationToken != context.coordinator.lastPlayheadJumpAnimationToken {
            let fromX = xPosition(for: playheadJumpFromSeconds)
            let toX = targetPlayheadFrame.midX
            if abs(toX - fromX) > 0.5 {
                let move = CABasicAnimation(keyPath: "position.x")
                move.fromValue = fromX
                move.toValue = toX
                move.duration = 0.22
                move.timingFunction = CAMediaTimingFunction(name: .easeOut)
                move.isRemovedOnCompletion = true
                nsView.playheadLayer.add(move, forKey: "playheadJump")
            }
        }
        context.coordinator.lastPlayheadJumpAnimationToken = playheadJumpAnimationToken

        if !hostOwnsPlayheadDisplay {
            nsView.playheadLayer.frame = targetPlayheadFrame
            let playheadVisible = playheadX >= -6 && playheadX <= (width + 6)
            nsView.playheadLayer.opacity = playheadVisible ? 1.0 : 0.0
        }
        nsView.playheadLayer.shadowColor = NSColor.systemRed.cgColor
        let targetShadowOpacity: Float = isPlayheadCaptureFlashing ? 0.9 : 0.0
        let targetShadowRadius: CGFloat = isPlayheadCaptureFlashing ? 6 : 0
        if isPlayheadCaptureFlashing != context.coordinator.lastPlayheadCaptureFlashing {
            let shadowOpacityAnim = CABasicAnimation(keyPath: "shadowOpacity")
            shadowOpacityAnim.fromValue = nsView.playheadLayer.presentation()?.shadowOpacity ?? nsView.playheadLayer.shadowOpacity
            shadowOpacityAnim.toValue = targetShadowOpacity
            shadowOpacityAnim.duration = isPlayheadCaptureFlashing ? 0.08 : 0.2
            shadowOpacityAnim.timingFunction = CAMediaTimingFunction(name: .easeOut)
            shadowOpacityAnim.isRemovedOnCompletion = true
            nsView.playheadLayer.add(shadowOpacityAnim, forKey: "playheadShadowOpacity")

            let shadowRadiusAnim = CABasicAnimation(keyPath: "shadowRadius")
            shadowRadiusAnim.fromValue = nsView.playheadLayer.presentation()?.shadowRadius ?? nsView.playheadLayer.shadowRadius
            shadowRadiusAnim.toValue = targetShadowRadius
            shadowRadiusAnim.duration = shadowOpacityAnim.duration
            shadowRadiusAnim.timingFunction = CAMediaTimingFunction(name: .easeOut)
            shadowRadiusAnim.isRemovedOnCompletion = true
            nsView.playheadLayer.add(shadowRadiusAnim, forKey: "playheadShadowRadius")
        }
        nsView.playheadLayer.shadowOpacity = targetShadowOpacity
        nsView.playheadLayer.shadowRadius = targetShadowRadius
        context.coordinator.lastPlayheadCaptureFlashing = isPlayheadCaptureFlashing

        if quickExportFlashToken != context.coordinator.lastQuickExportFlashToken {
            nsView.triggerSelectionFlash()
            context.coordinator.lastQuickExportFlashToken = quickExportFlashToken
        }

        if needsFullTimelineUpdate {
            let markerContainer = nsView.markerContainerLayer
            let visibleMarkers = captureMarkers.enumerated().filter { _, marker in
                marker.seconds >= visibleStartSeconds && marker.seconds <= visibleEndSeconds
            }
            let visibleSuggestions = suggestedMarkers.filter {
                let suggestionEnd = $0.endSeconds ?? $0.seconds
                return suggestionEnd >= visibleStartSeconds && $0.seconds <= visibleEndSeconds
            }
            var markerLayoutHasher = Hasher()
            markerLayoutHasher.combine(visibleMarkers.count)
            markerLayoutHasher.combine(visibleSuggestions.count)
            markerLayoutHasher.combine(highlightedMarkerID)
            markerLayoutHasher.combine(highlightedSuggestionID)
            markerLayoutHasher.combine(Int((nsView.bounds.width * backingScale).rounded()))
            markerLayoutHasher.combine(Int((nsView.bounds.height * backingScale).rounded()))
            for (_, marker) in visibleMarkers {
                markerLayoutHasher.combine(marker.id)
                markerLayoutHasher.combine(Int((snapToPixel(xPosition(for: marker.seconds)) * backingScale).rounded()))
            }
            for marker in visibleSuggestions {
                markerLayoutHasher.combine(marker.id)
                markerLayoutHasher.combine(suggestionLaneByID[marker.id])
                markerLayoutHasher.combine(Int((snapToPixel(xPosition(for: marker.seconds)) * backingScale).rounded()))
                markerLayoutHasher.combine(
                    marker.endSeconds.map {
                        Int((snapToPixel(xPosition(for: $0)) * backingScale).rounded())
                    }
                )
            }
            let markerLayoutSignature = markerLayoutHasher.finalize()

            if context.coordinator.lastMarkerLayoutSignature != markerLayoutSignature {
                let markerLayoutStart = CACurrentMediaTime()
                var markerHotspots: [WaveformRasterHostView.MarkerHotspot] = []
                var markerLayersByID: [UUID: CALayer] = [:]
                let permanentLayers = visibleMarkers.map { _, marker in
                    let markerX = snapToPixel(xPosition(for: marker.seconds))
                    markerHotspots.append(
                        .init(
                            id: marker.id,
                            seconds: marker.seconds,
                            x: markerX,
                            isSuggestion: false,
                            toolTip: nil
                        )
                    )
                    let isHighlighted = marker.id == highlightedMarkerID
                    let pinColor = NSColor.systemOrange.withAlphaComponent(isHighlighted ? 1.0 : 0.9)

                    let pin = CALayer()
                    pin.frame = CGRect(
                        x: markerX - (isHighlighted ? 4.5 : 4.0),
                        y: -2,
                        width: isHighlighted ? 9 : 8,
                        height: timelineRect.height + 6
                    )
                    pin.setValue(isHighlighted, forKey: "isHighlighted")
                    pin.isGeometryFlipped = true

                    let head = CALayer()
                    head.backgroundColor = pinColor.cgColor
                    head.frame = CGRect(x: 0, y: 0, width: isHighlighted ? 9 : 8, height: isHighlighted ? 9 : 8)
                    head.cornerRadius = head.bounds.width / 2
                    pin.addSublayer(head)

                    let stem = CALayer()
                    stem.backgroundColor = NSColor.systemOrange.withAlphaComponent(isHighlighted ? 0.96 : 0.8).cgColor
                    let stemWidth: CGFloat = isHighlighted ? 2.6 : 2.0
                    stem.frame = CGRect(x: (head.bounds.width - stemWidth) / 2.0, y: head.frame.maxY, width: stemWidth, height: timelineRect.height + 4)
                    pin.addSublayer(stem)

                    pin.shadowColor = NSColor.systemOrange.cgColor
                    pin.shadowOpacity = isHighlighted ? 0.6 : 0
                    pin.shadowRadius = isHighlighted ? 4 : 0
                    markerLayersByID[marker.id] = pin
                    return pin
                }
                let suggestionLayers = visibleSuggestions.map { marker in
                    let suggestionLane = suggestionLaneByID[marker.id] ?? 0
                    let rawMarkerX = snapToPixel(xPosition(for: marker.seconds))
                    let markerX = max(0, min(timelineRect.width, rawMarkerX))
                    let rangeEndX = marker.endSeconds.map {
                        max(0, min(timelineRect.width, snapToPixel(xPosition(for: $0))))
                    }
                    let rangeDescription = marker.endSeconds.map {
                        let start = formatDisplayTimecode(
                            marker.seconds,
                            style: timecodeDisplayStyle,
                            frameRate: timecodeFrameRate,
                            mediaDuration: totalDurationSeconds
                        )
                        let end = formatDisplayTimecode(
                            $0,
                            style: timecodeDisplayStyle,
                            frameRate: timecodeFrameRate,
                            mediaDuration: totalDurationSeconds
                        )
                        return "\(start) → \(end)"
                    }
                    let toolTip = [
                        rangeDescription,
                        marker.label,
                        marker.explanation
                    ].compactMap { $0 }.joined(separator: "\n")
                    let isHighlighted = marker.id == highlightedSuggestionID
                    let suggestionColor = NSColor.systemTeal
                    if let rangeEndX {
                        let startX = min(markerX, rangeEndX)
                        let width = max(4, abs(rangeEndX - markerX))
                        let rangeColor = suggestionColor
                        let container = CALayer()
                        container.frame = TimelineSuggestionLayout.annotationFrame(
                            timelineRect: timelineRect,
                            lane: suggestionLane,
                            startX: startX,
                            endX: startX + width
                        )
                        container.setValue(isHighlighted, forKey: "isHighlighted")
                        container.setValue(true, forKey: "isRangeSuggestion")

                        let line = CALayer()
                        line.frame = CGRect(x: 5, y: 5.5, width: width, height: 5)
                        line.backgroundColor = rangeColor.withAlphaComponent(
                            isHighlighted ? 0.95 : 0.72
                        ).cgColor
                        line.cornerRadius = 2.5
                        line.shadowColor = rangeColor.cgColor
                        line.shadowOpacity = isHighlighted ? 0.9 : 0.55
                        line.shadowRadius = isHighlighted ? 6 : 4
                        line.shadowOffset = .zero
                        container.addSublayer(line)

                        let endpointXs: [CGFloat] = [5, width + 5]
                        for endpointX in endpointXs {
                            let pin = CALayer()
                            pin.frame = CGRect(
                                x: endpointX - 4,
                                y: 3.5,
                                width: 8,
                                height: 8
                            )
                            pin.backgroundColor = rangeColor.withAlphaComponent(
                                isHighlighted ? 1.0 : 0.9
                            ).cgColor
                            pin.borderColor = NSColor.white.withAlphaComponent(
                                isHighlighted ? 0.8 : 0.48
                            ).cgColor
                            pin.borderWidth = 1
                            pin.cornerRadius = 4
                            pin.shadowColor = rangeColor.cgColor
                            pin.shadowOpacity = isHighlighted ? 0.9 : 0.6
                            pin.shadowRadius = isHighlighted ? 5 : 3
                            pin.shadowOffset = .zero
                            container.addSublayer(pin)

                            let stem = CALayer()
                            stem.frame = CGRect(
                                x: endpointX - 1,
                                y: 10.5,
                                width: 2,
                                height: 4
                            )
                            stem.backgroundColor = rangeColor.withAlphaComponent(
                                isHighlighted ? 1.0 : 0.78
                            ).cgColor
                            stem.cornerRadius = 1
                            container.addSublayer(stem)
                        }

                        container.shadowColor = rangeColor.cgColor
                        container.shadowOpacity = isHighlighted ? 0.35 : 0
                        container.shadowRadius = isHighlighted ? 7 : 0
                        let renderedHitRect = nsView.suggestionContainerLayer.convert(
                            TimelineSuggestionLayout.hitRect(for: container.frame),
                            to: nsView.layer ?? nsView.surfaceLayer
                        )
                        markerHotspots.append(
                            .init(
                                id: marker.id,
                                seconds: marker.seconds,
                                x: markerX,
                                isSuggestion: true,
                                toolTip: toolTip,
                                hitRect: renderedHitRect
                            )
                        )
                        markerLayersByID[marker.id] = container
                        return container
                    }

                    let annotationFrame = TimelineSuggestionLayout.annotationFrame(
                        timelineRect: timelineRect,
                        lane: suggestionLane,
                        startX: markerX
                    )
                    let headSize: CGFloat = isHighlighted ? 9 : 8
                    let headOriginY =
                        annotationFrame.minY +
                        ((TimelineSuggestionLayout.annotationHeight - headSize) / 2)
                    let pinTopY = timelineRect.minY - 2
                    let headLocalY = headOriginY - pinTopY

                    let pin = CALayer()
                    pin.frame = CGRect(
                        x: markerX - (headSize / 2),
                        y: pinTopY,
                        width: headSize,
                        height: headLocalY + headSize
                    )
                    pin.setValue(isHighlighted, forKey: "isHighlighted")

                    let stem = CALayer()
                    let stemWidth: CGFloat = isHighlighted ? 2.6 : 2.0
                    stem.frame = CGRect(
                        x: (headSize - stemWidth) / 2,
                        y: 0,
                        width: stemWidth,
                        height: headLocalY
                    )
                    stem.backgroundColor = suggestionColor.withAlphaComponent(
                        isHighlighted ? 0.96 : 0.8
                    ).cgColor
                    pin.addSublayer(stem)

                    let head = CALayer()
                    head.frame = CGRect(
                        x: 0,
                        y: headLocalY,
                        width: headSize,
                        height: headSize
                    )
                    head.backgroundColor = suggestionColor.withAlphaComponent(
                        isHighlighted ? 1.0 : 0.9
                    ).cgColor
                    head.cornerRadius = headSize / 2
                    pin.addSublayer(head)

                    pin.shadowColor = suggestionColor.cgColor
                    pin.shadowOpacity = isHighlighted ? 0.6 : 0
                    pin.shadowRadius = isHighlighted ? 4 : 0
                    let renderedHitRect = nsView.suggestionContainerLayer.convert(
                        TimelineSuggestionLayout.hitRect(for: annotationFrame),
                        to: nsView.layer ?? nsView.surfaceLayer
                    )
                    markerHotspots.append(
                        .init(
                            id: marker.id,
                            seconds: marker.seconds,
                            x: markerX,
                            isSuggestion: true,
                            toolTip: toolTip,
                            hitRect: renderedHitRect
                        )
                    )
                    markerLayersByID[marker.id] = pin
                    return pin
                }
                markerContainer.sublayers = permanentLayers
                nsView.suggestionContainerLayer.sublayers = suggestionLayers
                nsView.markerHotspots = markerHotspots
                nsView.markerLayersByID = markerLayersByID
                context.coordinator.lastMarkerLayoutSignature = markerLayoutSignature
                PlayheadDiagnostics.shared.noteMarkerLayout(duration: CACurrentMediaTime() - markerLayoutStart)
            }
            nsView.applyMarkerHoverState(animated: false)

            if highlightedMarkerID != context.coordinator.lastHighlightedMarkerID,
               let highlightedMarkerID,
               let visibleIndex = visibleMarkers.firstIndex(where: { $0.element.id == highlightedMarkerID }),
               let markerLayers = markerContainer.sublayers,
               visibleIndex >= 0, visibleIndex < markerLayers.count {
                let pinLayer = markerLayers[visibleIndex]
                let glow = CABasicAnimation(keyPath: "shadowOpacity")
                glow.fromValue = 0.0
                glow.toValue = 0.6
                glow.duration = 0.16
                glow.timingFunction = CAMediaTimingFunction(name: .easeOut)
                glow.isRemovedOnCompletion = true
                pinLayer.add(glow, forKey: "markerGlow")

                let pulse = CABasicAnimation(keyPath: "transform.scale")
                pulse.fromValue = 1.0
                pulse.toValue = 1.09
                pulse.duration = 0.10
                pulse.autoreverses = true
                pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                pulse.isRemovedOnCompletion = true
                pinLayer.add(pulse, forKey: "markerPulse")
            }
            context.coordinator.lastHighlightedMarkerID = highlightedMarkerID

            if highlightedSuggestionID != context.coordinator.lastHighlightedSuggestionID,
               let highlightedSuggestionID,
               let pinLayer = nsView.markerLayersByID[highlightedSuggestionID],
               (pinLayer.value(forKey: "isRangeSuggestion") as? Bool) != true {
                let glow = CABasicAnimation(keyPath: "shadowOpacity")
                glow.fromValue = 0.0
                glow.toValue = 0.6
                glow.duration = 0.16
                glow.timingFunction = CAMediaTimingFunction(name: .easeOut)
                glow.isRemovedOnCompletion = true
                pinLayer.add(glow, forKey: "markerGlow")

                let pulse = CABasicAnimation(keyPath: "transform.scale")
                pulse.fromValue = 1.0
                pulse.toValue = 1.09
                pulse.duration = 0.10
                pulse.autoreverses = true
                pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                pulse.isRemovedOnCompletion = true
                pinLayer.add(pulse, forKey: "markerPulse")
            }
            context.coordinator.lastHighlightedSuggestionID = highlightedSuggestionID
        }

        CATransaction.commit()
        PlayheadDiagnostics.shared.noteUpdateNSView(duration: CACurrentMediaTime() - diagnosticsStart, didFullTimelineUpdate: needsFullTimelineUpdate)
    }
}
