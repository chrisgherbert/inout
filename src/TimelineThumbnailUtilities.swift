import AVFoundation
import CoreGraphics
import Foundation

// Walk outward from the padded display range. At equal distance prefer
// the direction of travel. Stay within two more viewports on each side,
// even if every nearby tile is cached, to avoid evicting the working set.
func timelineThumbnailPrewarmRequests<Request>(
    display: ClosedRange<Int>,
    tileCount: Int,
    scrollDirection: Int,
    uncachedRequest: (Int) -> Request?
) -> [Request] {
    var requests: [Request] = []
    for distance in 1...8 {
        let left = display.lowerBound - distance
        let right = display.upperBound + distance
        let first = scrollDirection > 0 ? right : left
        let second = scrollDirection > 0 ? left : right
        for index in [first, second] where index >= 0 && index < tileCount {
            if let request = uncachedRequest(index) {
                requests.append(request)
            }
        }
    }
    return requests
}

// Each source gets its own caches. An old decoder can finish after a source
// switch without repopulating the new source's cache, even at the same URL.
final class TimelineThumbnailCache: Sendable {
    let strips = ThumbnailImageCache(byteLimit: 24 * 1_024 * 1_024, countLimit: 384)
    let prefetched = ThumbnailImageCache(byteLimit: 4 * 1_024 * 1_024, countLimit: 16)
    let frames = ThumbnailImageCache(byteLimit: 16 * 1_024 * 1_024, countLimit: 192)

    func containsStrip(_ key: String) -> Bool {
        strips.contains(key) || prefetched.contains(key)
    }

    // Speculative decodes cannot displace strips the user actually visited.
    func strip(forKey key: String) -> CGImage? {
        if let image = strips.image(forKey: key) { return image }
        guard let image = prefetched.remove(key) else { return nil }
        strips.insert(image, forKey: key)
        return image
    }
}

// The UI and concurrent decoder tasks share immutable CGImages. All mutable
// state is protected by the lock. Costs include bitmap row padding.
final class ThumbnailImageCache: @unchecked Sendable {
    private let lock = NSLock()
    private let byteLimit: Int
    private let countLimit: Int
    private var images: [String: CGImage] = [:]
    private var order: [String] = []
    private var bytes = 0

    init(byteLimit: Int, countLimit: Int) {
        self.byteLimit = byteLimit
        self.countLimit = countLimit
    }

    var byteCount: Int { lock.withLock { bytes } }

    func contains(_ key: String) -> Bool {
        lock.withLock { images[key] != nil }
    }

    func image(forKey key: String) -> CGImage? {
        lock.withLock {
            guard let image = images[key] else { return nil }
            order.removeAll { $0 == key }
            order.append(key)
            return image
        }
    }

    func remove(_ key: String) -> CGImage? {
        lock.withLock {
            guard let image = images.removeValue(forKey: key) else { return nil }
            order.removeAll { $0 == key }
            bytes -= image.bytesPerRow * image.height
            return image
        }
    }

    func insert(_ image: CGImage, forKey key: String) {
        let cost = image.bytesPerRow * image.height
        lock.withLock {
            if let old = images.removeValue(forKey: key) {
                bytes -= old.bytesPerRow * old.height
                order.removeAll { $0 == key }
            }
            guard countLimit > 0, cost <= byteLimit else { return }
            while bytes + cost > byteLimit || order.count >= countLimit {
                let oldest = order.removeFirst()
                if let removed = images.removeValue(forKey: oldest) {
                    bytes -= removed.bytesPerRow * removed.height
                }
            }
            images[key] = image
            order.append(key)
            bytes += cost
        }
    }
}

struct ThumbnailStripRequest {
    let startSeconds: Double
    let endSeconds: Double
    let pixelWidth: Int
    let pixelHeight: Int
    let cacheKey: String
}

struct TimelineThumbnailTile {
    let cacheKey: String
    let image: CGImage
    let startSeconds: Double
    let endSeconds: Double
}

extension ThumbnailStripRequest {
    func tile(_ image: CGImage) -> TimelineThumbnailTile {
        TimelineThumbnailTile(cacheKey: cacheKey, image: image, startSeconds: startSeconds, endSeconds: endSeconds)
    }

    func render(_ url: URL, duration: Double, cache: TimelineThumbnailCache) async -> CGImage? {
        await generateTimelineThumbnailStripImage(
            fileURL: url, visibleStartSeconds: startSeconds, visibleEndSeconds: endSeconds,
            totalDurationSeconds: duration, pixelWidth: pixelWidth, pixelHeight: pixelHeight,
            frameCache: cache.frames, shouldCancel: { Task.isCancelled }
        )
    }
}

// Only keep old imagery where it fills a pending request. Cap that fallback
// at one additional display set, even across repeated unfinished zooms.
func timelineThumbnailDisplayTiles(
    requests: [ThumbnailStripRequest],
    available: [TimelineThumbnailTile],
    previous: [TimelineThumbnailTile]
) -> [TimelineThumbnailTile] {
    let ready = Set(available.map(\.cacheKey))
    let missing = requests.filter { !ready.contains($0.cacheKey) }
    guard !missing.isEmpty else { return available }
    let fallback = previous.filter { tile in
        !ready.contains(tile.cacheKey) && missing.contains {
            $0.endSeconds > tile.startSeconds && $0.startSeconds < tile.endSeconds
        }
    }
    return Array(fallback.suffix(requests.count)) + available
}

func timelineThumbnailStripCacheKey(
    for url: URL,
    visibleStartSeconds: Double,
    visibleEndSeconds: Double,
    pixelWidth: Int,
    pixelHeight: Int
) -> String {
    let startFrameBucket = Int((visibleStartSeconds * 30.0).rounded())
    let endFrameBucket = Int((visibleEndSeconds * 30.0).rounded())
    return "\(url.path)|\(startFrameBucket)|\(endFrameBucket)|\(pixelWidth)x\(pixelHeight)"
}

private func timelineThumbnailFrameCacheKey(
    for url: URL,
    requestedSeconds: Double,
    bucketSeconds: Double,
    decodeMaximumSize: CGSize
) -> String {
    let requestedMillis = Int((requestedSeconds * 1000.0).rounded())
    let bucketMillis = Int((max(1.0 / 120.0, bucketSeconds) * 1000.0).rounded())
    let widthBucket = Int((decodeMaximumSize.width / 8.0).rounded()) * 8
    let heightBucket = Int((decodeMaximumSize.height / 8.0).rounded()) * 8
    return "v2|\(url.path)|t\(requestedMillis)|b\(bucketMillis)|s\(widthBucket)x\(heightBucket)"
}

private func makeThumbnailGenerator(
    asset: AVAsset,
    maximumSize: CGSize,
    tolerance: CMTime
) -> AVAssetImageGenerator {
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = maximumSize
    generator.requestedTimeToleranceBefore = tolerance
    generator.requestedTimeToleranceAfter = tolerance
    return generator
}

private final class AsyncThumbnailCollectionState: @unchecked Sendable {
    private let lock = NSLock()
    private var images: [CGImage?]
    private var remaining: Int
    private var indexMap: [String: [Int]]
    private var completed = false
    private var continuation: CheckedContinuation<[CGImage?], Never>?

    init(requestTimes: [CMTime]) {
        self.images = Array(repeating: nil, count: requestTimes.count)
        self.remaining = requestTimes.count
        var builtIndexMap: [String: [Int]] = [:]
        builtIndexMap.reserveCapacity(requestTimes.count)
        for (index, time) in requestTimes.enumerated() {
            builtIndexMap[timelineThumbnailRequestTimeKey(time), default: []].append(index)
        }
        self.indexMap = builtIndexMap
    }

    func installContinuation(_ continuation: CheckedContinuation<[CGImage?], Never>) {
        lock.lock()
        if completed {
            let result = images
            lock.unlock()
            continuation.resume(returning: result)
            return
        }
        self.continuation = continuation
        lock.unlock()
    }

    func record(requestedTime: CMTime, image: CGImage?) {
        lock.lock()
        guard !completed else {
            lock.unlock()
            return
        }

        let key = timelineThumbnailRequestTimeKey(requestedTime)
        if var indices = indexMap[key], !indices.isEmpty {
            let index = indices.removeFirst()
            images[index] = image
            indexMap[key] = indices.isEmpty ? nil : indices
        }

        remaining -= 1
        if remaining <= 0 {
            completed = true
            let continuation = self.continuation
            self.continuation = nil
            let result = images
            lock.unlock()
            continuation?.resume(returning: result)
            return
        }
        lock.unlock()
    }

    func finish() {
        lock.lock()
        guard !completed else {
            lock.unlock()
            return
        }
        completed = true
        let continuation = self.continuation
        self.continuation = nil
        let result = images
        lock.unlock()
        continuation?.resume(returning: result)
    }
}

private func copyThumbnailImage(
    strictGenerator: AVAssetImageGenerator,
    fallbackGenerator: AVAssetImageGenerator,
    time: CMTime
) -> CGImage? {
    if let strict = try? strictGenerator.copyCGImage(at: time, actualTime: nil) {
        return strict
    }
    return try? fallbackGenerator.copyCGImage(at: time, actualTime: nil)
}

private func timelineThumbnailRequestTimeKey(_ time: CMTime) -> String {
    "\(time.value)|\(time.timescale)|\(time.epoch)|\(time.flags.rawValue)"
}

private func copyThumbnailImagesAsynchronously(
    generator: AVAssetImageGenerator,
    requestTimes: [CMTime],
    shouldCancel: @escaping @Sendable () -> Bool
) async -> [CGImage?] {
    guard !requestTimes.isEmpty else { return [] }
    let requestedValues = requestTimes.map { NSValue(time: $0) }
    let state = AsyncThumbnailCollectionState(requestTimes: requestTimes)

    return await withTaskCancellationHandler {
        await withCheckedContinuation { continuation in
            state.installContinuation(continuation)
            if shouldCancel() {
                generator.cancelAllCGImageGeneration()
                state.finish()
                return
            }

            generator.generateCGImagesAsynchronously(forTimes: requestedValues) { requestedTime, image, _, _, _ in
                state.record(requestedTime: requestedTime, image: image)
            }
        }
    } onCancel: {
        generator.cancelAllCGImageGeneration()
        state.finish()
    }
}

private func estimatedVideoAspectRatio(for asset: AVAsset) -> CGFloat {
    guard let track = asset.tracks(withMediaType: .video).first else { return 16.0 / 9.0 }
    let size = track.naturalSize.applying(track.preferredTransform)
    let width = abs(size.width)
    let height = abs(size.height)
    guard width > 0, height > 0 else { return 16.0 / 9.0 }
    return width / height
}

private func aspectFillRect(for image: CGImage, in destinationRect: CGRect) -> CGRect {
    let imageSize = CGSize(width: image.width, height: image.height)
    guard imageSize.width > 0, imageSize.height > 0, destinationRect.width > 0, destinationRect.height > 0 else {
        return destinationRect
    }

    let scale = max(destinationRect.width / imageSize.width, destinationRect.height / imageSize.height)
    let scaledSize = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
    return CGRect(
        x: destinationRect.midX - (scaledSize.width / 2.0),
        y: destinationRect.midY - (scaledSize.height / 2.0),
        width: scaledSize.width,
        height: scaledSize.height
    )
}

private func thumbnailDecodeMaximumSize(
    aspectRatio: CGFloat,
    tileWidth: CGFloat,
    pixelHeight: Int
) -> CGSize {
    let destinationHeight = max(1, CGFloat(pixelHeight))
    let overscan: CGFloat = 1.12

    // Decode close to the final on-screen size, while leaving modest headroom
    // for aspect-fill cropping and small quality losses during scaling.
    let targetHeight = destinationHeight * overscan
    let targetWidth = max(tileWidth, targetHeight * max(0.4, aspectRatio))

    return CGSize(width: ceil(targetWidth), height: ceil(targetHeight))
}

func generateTimelineThumbnailStripImage(
    fileURL: URL,
    visibleStartSeconds: Double,
    visibleEndSeconds: Double,
    totalDurationSeconds: Double,
    pixelWidth: Int,
    pixelHeight: Int,
    frameCache: ThumbnailImageCache? = nil,
    shouldCancel: @escaping @Sendable () -> Bool = { false }
) async -> CGImage? {
    guard pixelWidth > 0, pixelHeight > 0, totalDurationSeconds > 0 else { return nil }

    let safeVisibleStart = max(0, min(visibleStartSeconds, totalDurationSeconds))
    let safeVisibleEnd = max(safeVisibleStart, min(visibleEndSeconds, totalDurationSeconds))
    let visibleDuration = max(0.001, safeVisibleEnd - safeVisibleStart)
    let asset = AVURLAsset(url: fileURL)
    let aspectRatio = estimatedVideoAspectRatio(for: asset)
    let preferredTileWidth = max(CGFloat(pixelHeight) * max(0.85, min(aspectRatio, 2.4)), 28)
    let baseTileCount = max(4, Int(round(CGFloat(pixelWidth) / preferredTileWidth)))
    let zoomRatio = max(1.0, totalDurationSeconds / visibleDuration)
    let zoomDensityBoost = min(1.18, max(1.0, pow(zoomRatio, 0.08)))
    let maxTileCountForComfort = max(4, Int(floor(CGFloat(pixelWidth) / max(20, preferredTileWidth * 0.88))))
    let tileCount = min(maxTileCountForComfort, max(4, Int(ceil(CGFloat(baseTileCount) * zoomDensityBoost))))
    let tileWidth = CGFloat(pixelWidth) / CGFloat(max(1, tileCount))
    let outputWidth = pixelWidth
    let toleranceSeconds = max(1.0 / 30.0, min(0.45, (visibleDuration / Double(tileCount)) * 0.35))
    let tolerance = CMTime(seconds: toleranceSeconds, preferredTimescale: 600)
    let decodeMaximumSize = thumbnailDecodeMaximumSize(
        aspectRatio: aspectRatio,
        tileWidth: tileWidth,
        pixelHeight: pixelHeight
    )
    let frameReuseBucketSeconds = max(
        1.0 / 24.0,
        min(0.5, (visibleDuration / Double(tileCount)) * 0.45)
    )
    let strictGenerator = makeThumbnailGenerator(
        asset: asset,
        maximumSize: decodeMaximumSize,
        tolerance: tolerance
    )
    let fallbackGenerator = makeThumbnailGenerator(
        asset: asset,
        maximumSize: decodeMaximumSize,
        tolerance: .positiveInfinity
    )

    defer {
        strictGenerator.cancelAllCGImageGeneration()
        fallbackGenerator.cancelAllCGImageGeneration()
    }

    let safeEndTime = max(0, totalDurationSeconds - (1.0 / 600.0))
    var images: [CGImage?] = Array(repeating: nil, count: tileCount)
    var uncachedTimes: [CMTime] = []
    var uncachedIndices: [Int] = []
    uncachedTimes.reserveCapacity(tileCount)
    uncachedIndices.reserveCapacity(tileCount)

    for index in 0..<tileCount {
        if shouldCancel() {
            return nil
        }

        let fraction = (Double(index) + 0.5) / Double(tileCount)
        let requestedSeconds = safeVisibleStart + (visibleDuration * fraction)
        let clampedSeconds = max(0, min(requestedSeconds, safeEndTime))
        // Use the same quantized timestamp for lookup and insertion.
        let requestTime = CMTime(seconds: clampedSeconds, preferredTimescale: 600)
        let frameCacheKey = timelineThumbnailFrameCacheKey(
            for: fileURL,
            requestedSeconds: CMTimeGetSeconds(requestTime),
            bucketSeconds: frameReuseBucketSeconds,
            decodeMaximumSize: decodeMaximumSize
        )

        if let cached = frameCache?.image(forKey: frameCacheKey) {
            images[index] = cached
            continue
        }

        uncachedTimes.append(requestTime)
        uncachedIndices.append(index)
    }

    if !uncachedTimes.isEmpty {
        let strictImages = await copyThumbnailImagesAsynchronously(
            generator: strictGenerator,
            requestTimes: uncachedTimes,
            shouldCancel: shouldCancel
        )

        guard !shouldCancel() else { return nil }
        for (batchIndex, image) in strictImages.enumerated() {
            guard batchIndex < uncachedIndices.count else { continue }
            let targetIndex = uncachedIndices[batchIndex]
            let requestedTime = uncachedTimes[batchIndex]
            let requestedSeconds = CMTimeGetSeconds(requestedTime)
            let frameCacheKey = timelineThumbnailFrameCacheKey(
                for: fileURL,
                requestedSeconds: requestedSeconds,
                bucketSeconds: frameReuseBucketSeconds,
                decodeMaximumSize: decodeMaximumSize
            )

            if let image {
                frameCache?.insert(image, forKey: frameCacheKey)
                images[targetIndex] = image
            }
        }

        for batchIndex in strictImages.indices {
            if shouldCancel() {
                return nil
            }

            guard batchIndex < uncachedIndices.count else { continue }
            let targetIndex = uncachedIndices[batchIndex]
            guard images[targetIndex] == nil else { continue }

            let requestedTime = uncachedTimes[batchIndex]
            let requestedSeconds = CMTimeGetSeconds(requestedTime)
            let frameCacheKey = timelineThumbnailFrameCacheKey(
                for: fileURL,
                requestedSeconds: requestedSeconds,
                bucketSeconds: frameReuseBucketSeconds,
                decodeMaximumSize: decodeMaximumSize
            )

            let image = try? fallbackGenerator.copyCGImage(at: requestedTime, actualTime: nil)
            if let image {
                frameCache?.insert(image, forKey: frameCacheKey)
                images[targetIndex] = image
            }
        }
    }

    guard images.contains(where: { $0 != nil }) else { return nil }

    let bytesPerPixel = 4
    let bytesPerRow = outputWidth * bytesPerPixel
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

    guard let context = CGContext(
        data: nil,
        width: outputWidth,
        height: pixelHeight,
        bitsPerComponent: 8,
        bytesPerRow: bytesPerRow,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    ) else {
        return nil
    }

    context.setFillColor(red: 0.07, green: 0.075, blue: 0.085, alpha: 1.0)
    context.fill(CGRect(x: 0, y: 0, width: outputWidth, height: pixelHeight))

    for (index, image) in images.enumerated() {
        let minX = CGFloat(index) * tileWidth
        let maxX = index == tileCount - 1 ? CGFloat(outputWidth) : (CGFloat(index + 1) * tileWidth)
        let cellRect = CGRect(x: minX, y: 0, width: max(1, maxX - minX), height: CGFloat(pixelHeight))

        if let image {
            context.saveGState()
            context.clip(to: cellRect)
            context.draw(image, in: aspectFillRect(for: image, in: cellRect))
            context.restoreGState()
        }

        if index < (tileCount - 1) {
            context.setFillColor(red: 1, green: 1, blue: 1, alpha: 0.09)
            context.fill(CGRect(x: maxX - 1, y: 0, width: 1, height: CGFloat(pixelHeight)))
        }
    }

    let gradientColors = [
        CGColor(red: 0, green: 0, blue: 0, alpha: 0.16),
        CGColor(red: 0, green: 0, blue: 0, alpha: 0.0),
        CGColor(red: 0, green: 0, blue: 0, alpha: 0.18)
    ] as CFArray
    let locations: [CGFloat] = [0.0, 0.45, 1.0]
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: gradientColors, locations: locations) {
        context.drawLinearGradient(
            gradient,
            start: CGPoint(x: 0, y: CGFloat(pixelHeight)),
            end: CGPoint(x: 0, y: 0),
            options: []
        )
    }

    return context.makeImage()
}

func mergeTimelineThumbnailStripImages(
    baseImage: CGImage,
    baseStartSeconds: Double,
    baseEndSeconds: Double,
    leadingImage: CGImage?,
    leadingStartSeconds: Double?,
    leadingEndSeconds: Double?,
    trailingImage: CGImage?,
    trailingStartSeconds: Double?,
    trailingEndSeconds: Double?
) -> (image: CGImage, startSeconds: Double, endSeconds: Double)? {
    let baseDuration = max(0.0001, baseEndSeconds - baseStartSeconds)
    let pixelsPerSecond = CGFloat(baseImage.width) / CGFloat(baseDuration)

    let mergedStart = min(baseStartSeconds, leadingStartSeconds ?? baseStartSeconds)
    let mergedEnd = max(baseEndSeconds, trailingEndSeconds ?? baseEndSeconds)
    let mergedDuration = max(0.0001, mergedEnd - mergedStart)
    let outputWidth = max(1, Int(round(CGFloat(mergedDuration) * pixelsPerSecond)))
    let outputHeight = max(
        baseImage.height,
        leadingImage?.height ?? 0,
        trailingImage?.height ?? 0
    )

    let bytesPerPixel = 4
    let bytesPerRow = outputWidth * bytesPerPixel
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

    guard let context = CGContext(
        data: nil,
        width: outputWidth,
        height: outputHeight,
        bitsPerComponent: 8,
        bytesPerRow: bytesPerRow,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    ) else {
        return nil
    }

    context.setFillColor(red: 0.07, green: 0.075, blue: 0.085, alpha: 1.0)
    context.fill(CGRect(x: 0, y: 0, width: outputWidth, height: outputHeight))

    func draw(_ image: CGImage, startSeconds: Double, endSeconds: Double) {
        let duration = max(0.0001, endSeconds - startSeconds)
        let x = CGFloat(startSeconds - mergedStart) * pixelsPerSecond
        let width = CGFloat(duration) * pixelsPerSecond
        context.draw(
            image,
            in: CGRect(
                x: x.rounded(),
                y: 0,
                width: max(1, width.rounded()),
                height: CGFloat(outputHeight)
            )
        )
    }

    if let leadingImage, let leadingStartSeconds, let leadingEndSeconds {
        draw(leadingImage, startSeconds: leadingStartSeconds, endSeconds: leadingEndSeconds)
    }
    draw(baseImage, startSeconds: baseStartSeconds, endSeconds: baseEndSeconds)
    if let trailingImage, let trailingStartSeconds, let trailingEndSeconds {
        draw(trailingImage, startSeconds: trailingStartSeconds, endSeconds: trailingEndSeconds)
    }

    guard let mergedImage = context.makeImage() else { return nil }
    return (mergedImage, mergedStart, mergedEnd)
}
