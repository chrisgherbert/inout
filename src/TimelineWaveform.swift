import Accelerate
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
