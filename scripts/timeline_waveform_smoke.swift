import Foundation
import CoreGraphics

@main
struct TimelineWaveformSmoke {
    static func main() {
        let ffmpeg = URL(fileURLWithPath: CommandLine.arguments[1])
        let directory = URL(fileURLWithPath: CommandLine.arguments[2])
        func decode(_ name: String, controller: WaveformGenerationController = .init()) -> [Double] {
            generateWaveformSamples(
                for: directory.appendingPathComponent(name), ffmpegURL: ffmpeg,
                sampleRate: 48_000, channelCount: 2, durationSeconds: 1,
                sampleCount: 12_000, controller: controller
            )
        }

        let peaks = decode("peaks.wav")
        precondition(peaks.count == 12_000)
        let bars = TimelineWaveform.bars(samples: peaks, width: 4)
        precondition(bars == [0.25, 0, 1, 0.5])
        let quiet = TimelineWaveform.bars(samples: decode("quiet.wav"), width: 4)
        precondition(quiet.count == bars.count)
        for (a, b) in zip(bars, quiet) {
            precondition(abs(a * pow(10, -12.0 / 20) - b) < 0.00001)
        }
        // Adjacent peaks remain distinct, including formerly empty gap columns.
        let adjacent = [0.25, 1.0, 0.75, 0.5]
        precondition(TimelineWaveform.bars(samples: adjacent, width: 4) == adjacent)
        precondition(TimelineWaveform.bars(samples: adjacent, width: 2) == [1, 0.75])
        precondition(TimelineWaveform.bars(samples: [0.5], width: 3) == [0.5, 0.5, 0.5])

        let samples = (0..<240_000).map { Double($0) / 240_000 }
        typealias Raster = TimelineWaveform.Raster
        for zoom in [96.0, 128, 160] {
            let width = 1 / zoom
            var previous: Raster?
            for step in 0...1_000 {
                let x = (1 - width) * Double(step) / 1_000
                let view = CGRect(x: x, y: 0, width: width, height: 1)
                let raster = Raster.target(zoom: zoom, viewport: view, sampleCount: samples.count, pointWidth: 1200)
                guard case .detail(let range, 1) = raster,
                      let crop = raster.contentsRect(for: view, sampleCount: samples.count) else {
                    preconditionFailure("Missing detail window")
                }
                let origin = Double(range.lowerBound) + crop.minX * Double(range.count)
                precondition(abs(origin - x * Double(samples.count)) < 0.000001)
                precondition(abs(crop.width * Double(range.count) - width * Double(samples.count)) < 0.000001)
                if let previous, previous != raster {
                    precondition(previous.contentsRect(for: view, sampleCount: samples.count) != nil)
                }
                if previous != raster {
                    precondition(raster.peaks(from: samples).elementsEqual(samples[range]))
                }
                previous = raster
            }
            let start = CGRect(x: 0, y: 0, width: width, height: 1)
            precondition(previous?.contentsRect(for: start, sampleCount: samples.count) == nil)
            precondition(!Raster.target(zoom: zoom, viewport: start, sampleCount: 12_000, pointWidth: 120).isDetail)
        }

        // The same quarter-second viewport as a 95-second clip at maximum zoom.
        let closeUp = CGRect(x: 3.37 / 95.417, y: 0, width: 0.25 / 95.417, height: 1)
        let separated = Raster.target(zoom: 384, viewport: closeUp, sampleCount: 12_000, pointWidth: 1200)
        guard case .detail(let range, let columns) = separated else {
            preconditionFailure("Expected separate bars for wide peaks")
        }
        precondition(columns > 1 && columns % 2 == 1 && range.count * columns <= 8_192)
        var signal = [Double](repeating: 0, count: 12_000)
        signal[range.lowerBound + 1] = 1.25
        signal[range.lowerBound + 2] = 0.5
        let line = separated.peaks(from: signal)
        precondition(separated.hasSeparatedBars)
        for (index, sample) in signal[range].enumerated() {
            let start = index * columns
            let bar = line[start..<(start + columns)]
            precondition(bar.first == 0 && bar.last == 0)
            precondition(bar[start + columns / 2] == sample)
            precondition(bar.allSatisfy { $0 == 0 || $0 == sample })
            precondition(bar.filter { $0 != 0 }.count <= 11)
        }
        let shifted = Raster.detail((range.lowerBound + 1)..<(range.upperBound + 1), columnsPerPeak: columns)
        precondition(line.dropFirst(columns).elementsEqual(shifted.peaks(from: signal).dropLast(columns)))
        precondition(TimelineWaveform.mask(peaks: line)?.width == line.count)

        let tight = Raster.target(zoom: 384, viewport: closeUp, sampleCount: 12_000, pointWidth: 90)
        precondition(!tight.hasSeparatedBars)
        let spaced = Raster.target(zoom: 384, viewport: closeUp, sampleCount: 12_000, pointWidth: 100)
        precondition(spaced.hasSeparatedBars)

        let mask = TimelineWaveform.mask(peaks: [0, 0.25, 0.5, 0.999, 1, 1.1])!
        let data = mask.dataProvider!.data!
        let pixels = CFDataGetBytePtr(data)!
        func height(_ x: Int) -> Int {
            (0..<mask.height).filter { pixels[$0 * mask.bytesPerRow + x] > 0 }.count
        }
        let full = height(4)
        let body = full - TimelineWaveform.tipHeight
        precondition(full > 0 && height(0) == 0 && height(1) == body / 4 && height(2) == body / 2)
        precondition(height(3) <= body && height(5) == full)

        let cancelled = WaveformGenerationController()
        cancelled.cancel()
        precondition(decode("peaks.wav", controller: cancelled).isEmpty)
        print("Timeline waveform smoke test passed.")
    }
}
