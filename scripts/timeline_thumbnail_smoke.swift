import CoreGraphics
import Foundation

@main
struct TimelineThumbnailSmoke {
    static func main() async throws {
        guard CommandLine.arguments.count == 2 else {
            throw SmokeFailure("Expected a synthetic video path.")
        }
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        let duration = 12.0

        let ahead = timelineThumbnailPrewarmRequests(
            display: 3...5, tileCount: 9, scrollDirection: 1
        ) { $0 == 7 ? nil : $0 }
        precondition(ahead == [6, 2, 1, 8, 0])
        let behind = timelineThumbnailPrewarmRequests(
            display: 2...4, tileCount: 6, scrollDirection: -1
        ) { $0 }
        precondition(behind == [1, 5, 0])
        var probes = 0
        let large = timelineThumbnailPrewarmRequests(
            display: 0...5, tileCount: 10_000, scrollDirection: 0
        ) { index in
            probes += 1
            return index < 10 ? nil : index
        }
        precondition(large == Array(10..<14) && probes == 8)
        let near = timelineThumbnailPrewarmRequests(
            display: 100...108, tileCount: 10_000, scrollDirection: 1
        ) { $0 }
        precondition(near.count == 16 && near.min() == 92 && near.max() == 116)

        async let first = generateTimelineThumbnailStripImage(
            fileURL: url,
            visibleStartSeconds: 0,
            visibleEndSeconds: 3,
            totalDurationSeconds: duration,
            pixelWidth: 800,
            pixelHeight: 96
        )
        async let second = generateTimelineThumbnailStripImage(
            fileURL: url,
            visibleStartSeconds: 3,
            visibleEndSeconds: 6,
            totalDurationSeconds: duration,
            pixelWidth: 800,
            pixelHeight: 96
        )
        async let third = generateTimelineThumbnailStripImage(
            fileURL: url,
            visibleStartSeconds: 6,
            visibleEndSeconds: 9,
            totalDurationSeconds: duration,
            pixelWidth: 800,
            pixelHeight: 96
        )

        let generated = await [first, second, third]
        guard generated.allSatisfy({ $0 != nil }) else {
            throw SmokeFailure("Concurrent thumbnail generation returned a missing strip.")
        }

        let image = generated[0]!
        let cost = image.bytesPerRow * image.height
        let cache = ThumbnailImageCache(byteLimit: cost * 2, countLimit: 10)
        cache.insert(image, forKey: "a")
        cache.insert(image, forKey: "b")
        precondition(cache.image(forKey: "a") != nil)
        cache.insert(image, forKey: "c")
        precondition(cache.contains("a") && !cache.contains("b") && cache.contains("c"))
        cache.insert(image, forKey: "a")
        precondition(cache.byteCount == 2 * cost)
        let tooSmall = ThumbnailImageCache(byteLimit: cost - 1, countLimit: 2)
        tooSmall.insert(image, forKey: "large")
        precondition(tooSmall.byteCount == 0)

        let session = TimelineThumbnailCache()
        session.prefetched.insert(image, forKey: "near")
        precondition(session.strip(forKey: "near") != nil)
        precondition(session.prefetched.byteCount == 0 && session.strips.byteCount == cost)
        for index in 0..<500 {
            session.prefetched.insert(image, forKey: String(index))
        }
        precondition(session.strips.contains("near") && session.prefetched.byteCount <= 4 * 1_024 * 1_024)
        precondition(!TimelineThumbnailCache().containsStrip("near"))

        // Alternate distant pans with incomplete zooms. A cache eviction alone
        // cannot reclaim images retained by the active CALayers.
        var displayed: [TimelineThumbnailTile] = []
        for step in 0..<1_000 {
            let start = Double((step / 3) * 10)
            let requests = (0..<9).map { offset in
                ThumbnailStripRequest(startSeconds: start + Double(offset), endSeconds: start + Double(offset + 1),
                                      pixelWidth: 800, pixelHeight: 96, cacheKey: "\(step)-\(offset)")
            }
            let ready = requests.prefix(step % 3 == 2 ? 9 : 4).map { $0.tile(image) }
            displayed = timelineThumbnailDisplayTiles(requests: requests, available: ready, previous: displayed)
            precondition(displayed.count <= 18 && displayed.allSatisfy { $0.startSeconds >= start })
            if ready.count == 9 { precondition(displayed.map(\.cacheKey) == requests.map(\.cacheKey)) }
        }

        let cancellationStart = ContinuousClock.now
        let cancellationTask = Task.detached {
            await generateTimelineThumbnailStripImage(
                fileURL: url,
                visibleStartSeconds: 0,
                visibleEndSeconds: duration,
                totalDurationSeconds: duration,
                pixelWidth: 16_000,
                pixelHeight: 180,
                shouldCancel: { Task.isCancelled }
            )
        }
        try? await Task.sleep(nanoseconds: 1_000_000)
        cancellationTask.cancel()
        let cancelledResult = await cancellationTask.value
        let cancellationElapsed = cancellationStart.duration(to: .now)
        guard cancelledResult == nil else {
            throw SmokeFailure("Cancelled thumbnail generation unexpectedly returned an image.")
        }
        guard cancellationElapsed < .seconds(2) else {
            throw SmokeFailure("Cancelled thumbnail generation did not finish promptly.")
        }

        let baseKey = timelineThumbnailStripCacheKey(
            for: url,
            visibleStartSeconds: 0,
            visibleEndSeconds: 3,
            pixelWidth: 800,
            pixelHeight: 96
        )
        let zoomedKey = timelineThumbnailStripCacheKey(
            for: url,
            visibleStartSeconds: 0,
            visibleEndSeconds: 1.5,
            pixelWidth: 800,
            pixelHeight: 96
        )
        guard baseKey != zoomedKey else {
            throw SmokeFailure("Different zoom ranges produced the same strip cache key.")
        }

        print("Timeline thumbnail smoke test passed.")
    }
}

private struct SmokeFailure: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) {
        self.description = description
    }
}
