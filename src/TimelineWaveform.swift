import Accelerate
import CoreGraphics
import Foundation

final class WaveformGenerationController: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var isCancelled = false

    var cancellationRequested: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isCancelled
    }

    func install(_ process: Process) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !isCancelled else { return false }
        self.process = process
        return true
    }

    func finish(_ process: Process) {
        lock.lock()
        if self.process === process {
            self.process = nil
        }
        lock.unlock()
    }

    func terminateIfCancelled(_ process: Process) {
        lock.lock()
        let shouldTerminate = isCancelled
        lock.unlock()
        if shouldTerminate, process.isRunning {
            process.terminate()
        }
    }

    func cancel() {
        lock.lock()
        isCancelled = true
        let process = process
        self.process = nil
        lock.unlock()

        if process?.isRunning == true {
            process?.terminate()
        }
    }
}

func generateWaveformSamples(
    for url: URL,
    ffmpegURL: URL,
    sampleRate: Int,
    channelCount: Int,
    durationSeconds: Double,
    sampleCount: Int,
    controller: WaveformGenerationController
) -> [Double] {
    guard sampleCount > 0,
          durationSeconds.isFinite,
          durationSeconds > 0,
          sampleRate > 0, channelCount > 0,
          !controller.cancellationRequested else {
        return []
    }

    // Keep the original bandwidth and channels. Mixing before measuring can
    // hide a loud channel or even cancel opposite-polarity audio completely.
    let process = Process()
    let outputPipe = Pipe()
    process.qualityOfService = .utility
    process.executableURL = ffmpegURL
    process.arguments = [
        "-hide_banner",
        "-loglevel", "error",
        "-nostdin",
        "-i", url.path,
        "-map", "0:a:0",
        "-vn",
        "-sn",
        "-dn",
        "-ac", String(channelCount),
        "-ar", String(sampleRate),
        "-c:a", "pcm_f32le",
        "-f", "f32le",
        "pipe:1"
    ]
    process.standardOutput = outputPipe
    process.standardError = FileHandle.nullDevice

    guard controller.install(process) else { return [] }
    defer { controller.finish(process) }

    do {
        try process.run()
    } catch {
        return []
    }
    controller.terminateIfCancelled(process)

    let input = outputPipe.fileHandleForReading
    let expectedFrameCount = max(1, Int((durationSeconds * Double(sampleRate)).rounded(.up)))
    var peaks = Array(repeating: 0.0, count: sampleCount)
    var buffer = [Float](repeating: 0, count: 16_384)
    var sampleIndex = 0
    var pendingBytes = 0
    var failed = false
    buffer.withUnsafeMutableBytes { bytes in
        guard let base = bytes.baseAddress else { return }
        while true {
            let count = Darwin.read(input.fileDescriptor, base + pendingBytes, bytes.count - pendingBytes)
            if count < 0 && errno == EINTR { continue }
            if count < 0 {
                failed = true
                try? input.close()
                if process.isRunning { process.terminate() }
                break
            }
            if count == 0 { break }
            if controller.cancellationRequested { continue }

            let available = count + pendingBytes
            let floats = base.assumingMemoryBound(to: Float.self)
            let end = available / MemoryLayout<Float>.stride
            var offset = 0
            // Scan contiguous runs in each time bucket, including all channels
            // of a frame even when a read splits a frame across buffers.
            while offset < end {
                let frame = sampleIndex / channelCount
                let bucket = min(sampleCount - 1, frame * sampleCount / expectedFrameCount)
                let nextFrame = ((bucket + 1) * expectedFrameCount + sampleCount - 1) / sampleCount
                let length = bucket == sampleCount - 1
                    ? end - offset
                    : min(end - offset, nextFrame * channelCount - sampleIndex)
                var peak: Float = 0
                vDSP_maxmgv(floats + offset, 1, &peak, vDSP_Length(length))
                if peak.isFinite { peaks[bucket] = max(peaks[bucket], Double(peak)) }
                sampleIndex += length
                offset += length
            }
            pendingBytes = available % MemoryLayout<Float>.stride
            if pendingBytes > 0 { memmove(base, base + available - pendingBytes, pendingBytes) }
        }
    }
    process.waitUntilExit()
    guard !failed, !controller.cancellationRequested, process.terminationStatus == 0,
          sampleIndex > 0 else { return [] }
    return peaks
}

enum TimelineWaveform {
    // Reserve the very top of the alpha mask for full-scale peak indicators.
    static let maskHeight = 96
    static let tipHeight = 6

    // At high zoom a small, overlapping window can show every stored peak.
    // The middle half selects the window, leaving headroom for a moving viewport.
    enum Raster: Hashable {
        case overview(width: Int)
        case detail(Range<Int>, columnsPerPeak: Int)

        var isDetail: Bool {
            if case .detail = self { return true }
            return false
        }

        var hasSeparatedBars: Bool {
            guard case .detail(_, let columns) = self else { return false }
            return columns > 1
        }

        static func target(zoom: Double, viewport: CGRect, sampleCount: Int, pointWidth: CGFloat) -> Raster {
            let visible = viewport.width * Double(sampleCount)
            let spacing = pointWidth / max(1, visible)
            let needsDetail = zoom >= 96 && sampleCount > 98_304
            if (needsDetail || spacing >= 3), visible <= 4_096, sampleCount >= 4 {
                // Keep each window within 8192 pixels, including the pan margin.
                // Odd widths place each measured peak exactly on a pixel center.
                let minimumWindow = max(4, Int(ceil(visible / 2)) * 4)
                let maxRadius = (8_192 / minimumWindow - 1) / 2
                let radius = spacing >= 3 ? min(maxRadius, Int(spacing.rounded())) : 0
                let columns = 2 * radius + 1
                let window = min(sampleCount, (8_192 / columns / 4) * 4)
                let center = Int(viewport.midX * Double(sampleCount))
                let stride = window / 2
                let start = min(sampleCount - window, max(0, center / stride * stride - window / 4))
                return .detail(start..<(start + window), columnsPerPeak: columns)
            }
            return .overview(width: Int(min(98_304, max(4_096, (1_024 * zoom).rounded()))))
        }

        func contentsRect(for viewport: CGRect, sampleCount: Int) -> CGRect? {
            guard case .detail(let range, _) = self else { return viewport }
            let start = viewport.minX * Double(sampleCount) - Double(range.lowerBound)
            let end = viewport.maxX * Double(sampleCount) - Double(range.lowerBound)
            let width = Double(range.count)
            guard start >= -0.000001, end <= width + 0.000001 else { return nil }
            return CGRect(x: max(0, start) / width, y: 0, width: (end - start) / width, height: 1)
        }

        func peaks(from samples: [Double]) -> [Double] {
            switch self {
            case .overview(let width): return TimelineWaveform.bars(samples: samples, width: width)
            case .detail(let range, let columns):
                guard columns > 1 else { return Array(samples[range]) }
                // Center a single vertical line on each measured peak. Use
                // roughly half the interval, capped at 11 raster pixels so
                // even the widest intervals stay visually distinct.
                let halfWidth = min(5, (columns - 1) / 4)
                var result = [Double](repeating: 0, count: range.count * columns)
                for i in range {
                    if Task.isCancelled { return [] }
                    let center = (i - range.lowerBound) * columns + columns / 2
                    for x in (center - halfWidth)...(center + halfWidth) {
                        result[x] = samples[i]
                    }
                }
                return result
            }
        }
    }

    static func bars(samples: [Double], width: Int) -> [Double] {
        guard !samples.isEmpty, width > 0 else { return [] }
        var result = [Double](repeating: 0, count: width)
        for x in 0..<width {
            if x.isMultiple(of: 1024), Task.isCancelled { return [] }
            let start = x * samples.count / width
            let end = max(start + 1, (x + 1) * samples.count / width)
            var peak = samples[start]
            var i = start + 1
            while i < end {
                peak = max(peak, samples[i])
                i += 1
            }
            result[x] = peak
        }
        return result
    }

    static func mask(peaks: [Double]) -> CGImage? {
        let width = peaks.count
        let baseline = 2
        let fullHeight = maskHeight - baseline
        let bodyHeight = Double(fullHeight - tipHeight)
        guard width > 0, let context = CGContext(
            data: nil, width: width, height: maskHeight, bitsPerComponent: 8,
            bytesPerRow: width, space: nil, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.alphaOnly.rawValue)
        ), let output = context.data else { return nil }

        // Quantize once, keeping the tip reserved for samples at or above full scale.
        var heights = [UInt8](repeating: 0, count: width)
        for x in peaks.indices {
            if x.isMultiple(of: 1024), Task.isCancelled { return nil }
            let peak = peaks[x]
            guard peak > 0 else { continue }
            heights[x] = peak >= 1 ? UInt8(fullHeight) : UInt8((peak * bodyHeight).rounded())
        }

        // Fill a whole row at a time. Each successive row admits one more
        // height into the lookup table, avoiding a drawing call per column.
        var alpha = [UInt8](repeating: 0, count: 256)
        let success = heights.withUnsafeMutableBytes { bytes in
            var input = vImage_Buffer(data: bytes.baseAddress, height: 1,
                                      width: vImagePixelCount(width), rowBytes: width)
            for row in 0..<fullHeight {
                if Task.isCancelled { return false }
                alpha[fullHeight - row] = 255
                var dest = vImage_Buffer(data: output + row * width, height: 1,
                                         width: input.width, rowBytes: width)
                guard vImageTableLookUp_Planar8(&input, &dest, alpha, vImage_Flags(kvImageDoNotTile)) == kvImageNoError
                else { return false }
            }
            return true
        }
        guard success else { return nil }
        memset(output + fullHeight * width, 0, baseline * width)
        return context.makeImage()
    }
}
