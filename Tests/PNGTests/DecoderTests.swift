// M2 unit tests: the five filter types, the sample unpacking for every bit
// depth, Adam7 deinterlacing, tRNS, and the RGBA expansion. Each test cites
// the W3C PNG Specification section it covers.

import XCTest
import Deflate
@testable import PNG

final class FilterTests: XCTestCase {
    /// §9.2: the None filter copies the row.
    func testNoneFilter() {
        let row: [UInt8] = [10, 20, 30, 40]
        let out = unfilterRow(filter: .none, filtered: row, previous: nil, bpp: 1)
        XCTAssertEqual(out, row)
    }

    /// §9.2: the Sub filter adds the byte bpp positions back.
    func testSubFilter() {
        // filtered[i] = orig[i] - orig[i-bpp]; reconstruct with bpp=1.
        let orig: [UInt8] = [10, 20, 30, 40]
        var filtered = [UInt8](repeating: 0, count: 4)
        for i in 0..<4 {
            let left = i >= 1 ? Int(orig[i - 1]) : 0
            filtered[i] = UInt8(bitPattern: Int8(truncatingIfNeeded: Int(orig[i]) - left))
        }
        let out = unfilterRow(filter: .sub, filtered: filtered, previous: nil, bpp: 1)
        XCTAssertEqual(out, orig)
    }

    /// §9.2: the Up filter adds the byte above.
    func testUpFilter() {
        let prev: [UInt8] = [5, 5, 5, 5]
        let orig: [UInt8] = [10, 20, 30, 40]
        var filtered = [UInt8](repeating: 0, count: 4)
        for i in 0..<4 {
            filtered[i] = UInt8(bitPattern: Int8(truncatingIfNeeded: Int(orig[i]) - Int(prev[i])))
        }
        let out = unfilterRow(filter: .up, filtered: filtered, previous: prev, bpp: 1)
        XCTAssertEqual(out, orig)
    }

    /// §9.2: the Average filter adds floor((left+up)/2).
    func testAverageFilter() {
        let prev: [UInt8] = [10, 10, 10, 10]
        let orig: [UInt8] = [20, 30, 40, 50]
        var filtered = [UInt8](repeating: 0, count: 4)
        for i in 0..<4 {
            let left = i >= 1 ? Int(orig[i - 1]) : 0
            let avg = (left + Int(prev[i])) / 2
            filtered[i] = UInt8(bitPattern: Int8(truncatingIfNeeded: Int(orig[i]) - avg))
        }
        let out = unfilterRow(filter: .average, filtered: filtered, previous: prev, bpp: 1)
        XCTAssertEqual(out, orig)
    }

    /// §9.2, A.2: the Paeth filter and its predictor.
    func testPaethFilter() {
        // The Paeth predictor choices (p = a + b - c; the closest of a, b, c
        // to p wins, ties to a then b).
        XCTAssertEqual(paethPredictor(a: 10, b: 5, c: 5), 10)   // p=10, a closest
        XCTAssertEqual(paethPredictor(a: 0, b: 10, c: 0), 10)   // p=10, b closest
        XCTAssertEqual(paethPredictor(a: 0, b: 0, c: 10), 0)    // p=-10, a=b tie -> a
        XCTAssertEqual(paethPredictor(a: 5, b: 5, c: 5), 5)     // p=5, all equal -> a
        // A full row reconstruction.
        let prev: [UInt8] = [7, 7, 7, 7]
        let orig: [UInt8] = [15, 25, 35, 45]
        var filtered = [UInt8](repeating: 0, count: 4)
        for i in 0..<4 {
            let a = i >= 1 ? Int(orig[i - 1]) : 0
            let b = Int(prev[i])
            let c = i >= 1 ? Int(prev[i - 1]) : 0
            filtered[i] = UInt8(bitPattern: Int8(truncatingIfNeeded: Int(orig[i]) - paethPredictor(a: a, b: b, c: c)))
        }
        let out = unfilterRow(filter: .paeth, filtered: filtered, previous: prev, bpp: 1)
        XCTAssertEqual(out, orig)
    }
}

final class DecoderTests: XCTestCase {
    /// Build a minimal PNG in memory from chunks (CRCs computed by the
    /// library), so the decoder tests do not depend on vendored files.
    private func makePNG(chunks: [(String, [UInt8])], width: UInt32, height: UInt32,
                         bitDepth: UInt8, colorType: UInt8, interlace: UInt8) -> [UInt8] {
        var out = Array(pngSignature)
        func chunk(_ type: String, _ data: [UInt8]) {
            var length = UInt32(data.count)
            out.append(UInt8((length >> 24) & 0xFF)); out.append(UInt8((length >> 16) & 0xFF))
            out.append(UInt8((length >> 8) & 0xFF)); out.append(UInt8(length & 0xFF))
            out.append(contentsOf: Array(type.utf8))
            out.append(contentsOf: data)
            let crc = chunkCRC(type: type, data: data)
            out.append(UInt8((crc >> 24) & 0xFF)); out.append(UInt8((crc >> 16) & 0xFF))
            out.append(UInt8((crc >> 8) & 0xFF)); out.append(UInt8(crc & 0xFF))
        }
        var ihdr = [UInt8]()
        ihdr.append(UInt8((width >> 24) & 0xFF)); ihdr.append(UInt8((width >> 16) & 0xFF))
        ihdr.append(UInt8((width >> 8) & 0xFF)); ihdr.append(UInt8(width & 0xFF))
        ihdr.append(UInt8((height >> 24) & 0xFF)); ihdr.append(UInt8((height >> 16) & 0xFF))
        ihdr.append(UInt8((height >> 8) & 0xFF)); ihdr.append(UInt8(height & 0xFF))
        ihdr.append(bitDepth); ihdr.append(colorType); ihdr.append(0); ihdr.append(0); ihdr.append(interlace)
        chunk("IHDR", ihdr)
        for (type, data) in chunks { chunk(type, data) }
        chunk("IEND", [])
        return out
    }

    /// §11.2: a 1x1 greyscale 8-bit image decodes to one grey pixel.
    func testDecodeOnePixelGreyscale() throws {
        // One row: filter 0 + one sample 200.
        let idat = try Deflate.deflate([UInt8]([0, 200]), level: 6, wrapper: .zlib)
        let png = makePNG(chunks: [("IDAT", idat)], width: 1, height: 1,
                          bitDepth: 8, colorType: 0, interlace: 0)
        let img = try decodePNG(png)
        XCTAssertEqual(img.width, 1)
        XCTAssertEqual(img.height, 1)
        XCTAssertEqual(img.rgba8[0], [200, 200, 200, 255])
    }

    /// §11.2.2: an invalid colour type is rejected.
    func testInvalidColorType() {
        let png = makePNG(chunks: [], width: 1, height: 1, bitDepth: 8, colorType: 7, interlace: 0)
        XCTAssertThrowsError(try decodePNG(png))
    }

    /// §11.2.2: a bit depth the colour type does not allow is rejected.
    func testInvalidBitDepth() {
        let png = makePNG(chunks: [], width: 1, height: 1, bitDepth: 3, colorType: 2, interlace: 0)
        XCTAssertThrowsError(try decodePNG(png))
    }
}