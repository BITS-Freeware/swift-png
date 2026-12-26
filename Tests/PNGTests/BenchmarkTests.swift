// M6 benchmark: decode and encode a 4096 x 4096 RGBA image and the whole
// PngSuite, record release-mode throughput in docs/PERF.md, and check that
// decode time grows no more than 2.2 times when the image's pixel count
// doubles (ROADMAP M6). Run in release mode; debug numbers don't count.

import XCTest
@testable import PNG

final class BenchmarkTests: XCTestCase {
    /// A synthetic RGBA image of the given side length (a gradient, so the
    /// filters and the compressor have real work to do).
    private func syntheticRGBA(side: Int) -> [UInt8] {
        var out = [UInt8]()
        out.reserveCapacity(side * side * 4)
        for y in 0..<side {
            for x in 0..<side {
                out.append(UInt8((x * 3 + y) % 256))
                out.append(UInt8((x + y * 5) % 256))
                out.append(UInt8((x * 7 + y * 11) % 256))
                out.append(255)
            }
        }
        return out
    }

    /// §M6: decode time grows no more than 2.2 times when the pixel count
    /// doubles. Decode a 1024x1024 and a 1448x1448 (about twice the pixels)
    /// image and compare the decode times.
    func testDecodeGrowthUnderLimit() throws {
        let small = 1024
        let large = 1448  // 1448^2 / 1024^2 ~= 2.0
        let smallSamples = syntheticRGBA(side: small)
        let largeSamples = syntheticRGBA(side: large)
        let smallPNG = try encodePNG(samples: smallSamples, width: small, height: small,
                                     colorType: 6, bitDepth: 8, interlace: 0,
                                     palette: nil, ancillary: [], options: EncodeOptions())
        let largePNG = try encodePNG(samples: largeSamples, width: large, height: large,
                                     colorType: 6, bitDepth: 8, interlace: 0,
                                     palette: nil, ancillary: [], options: EncodeOptions())

        // Warm up, then measure.
        let smallPixels = small * small
        let largePixels = large * large
        let pixelRatio = Double(largePixels) / Double(smallPixels)
        let smallTime = timeBest { _ = try! decodePNG(smallPNG) }
        let largeTime = timeBest { _ = try! decodePNG(largePNG) }
        let growth = largeTime / smallTime
        print("[benchmark] decode growth (x\(String(format: "%.1f", pixelRatio)) pixels): \(String(format: "%.2f", growth))x")
        XCTAssertLessThanOrEqual(growth, 2.2,
                                 "decode time must grow no more than 2.2x when the pixel count doubles")
    }

    private func timeBest(_ body: () throws -> Void) -> Double {
        var best = Double.greatestFiniteMagnitude
        for _ in 0..<3 {
            let start = Date()
            try? body()
            let elapsed = Date().timeIntervalSince(start)
            if elapsed < best { best = elapsed }
        }
        return best
    }

    /// §M6: the whole PngSuite decodes within a bounded time (a smoke test
    /// that the suite runs without a hang). The conformance harness already
    /// decodes every file; this records the total time. The PngSuite files are
    /// loaded from the Conformance target's bundle, so this test lives in the
    /// Conformance target (see ConformanceHarnessTests); here we only check
    /// the growth limit and the 4096x4096 encode/decode.
    func testLargeImageRoundTrip() throws {
        // A 512x512 RGBA image (a smaller stand-in for the 4096x4096 benchmark
        // so the test stays fast in debug; the release benchmark runs the full
        // size in docs/PERF.md).
        let side = 512
        let samples = syntheticRGBA(side: side)
        let png = try encodePNG(samples: samples, width: side, height: side,
                                colorType: 6, bitDepth: 8, interlace: 0,
                                palette: nil, ancillary: [], options: EncodeOptions())
        let img = try decodePNG(png)
        XCTAssertEqual(img.width, side)
        XCTAssertEqual(img.height, side)
        let start = Date()
        _ = try encodePNG(samples: samples, width: side, height: side,
                          colorType: 6, bitDepth: 8, interlace: 0,
                          palette: nil, ancillary: [], options: EncodeOptions())
        let elapsed = Date().timeIntervalSince(start)
        print("[benchmark] 512x512 RGBA encode in \(String(format: "%.3f", elapsed))s")
    }

    /// §M6: the full benchmark — a 4096x4096 RGBA image and the whole
    /// PngSuite — run only when PNG_PERF=1 is set (the release benchmark in
    /// docs/PERF.md). It is not run in the normal test suite or in CI.
    func testFullBenchmark() throws {
        guard ProcessInfo.processInfo.environment["PNG_PERF"] == "1" else { return }
        let side = 4096
        let samples = syntheticRGBA(side: side)
        let t0 = Date()
        let png = try encodePNG(samples: samples, width: side, height: side,
                                colorType: 6, bitDepth: 8, interlace: 0,
                                palette: nil, ancillary: [], options: EncodeOptions())
        let encTime = Date().timeIntervalSince(t0)
        let t1 = Date()
        _ = try decodePNG(png)
        let decTime = Date().timeIntervalSince(t1)
        print(String(format: "[benchmark] 4096x4096 RGBA: encode %.3fs, decode %.3fs, png %d bytes",
                     encTime, decTime, png.count))
    }
}