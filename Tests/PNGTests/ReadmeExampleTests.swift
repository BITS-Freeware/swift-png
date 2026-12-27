// The README's API guide, verified against the real API (ROADMAP M7): every
// example in README.md must compile and run against the library's actual
// public interface. Each test mirrors one README snippet.

import XCTest
import Foundation
import Deflate
@testable import PNG

final class ReadmeExampleTests: XCTestCase {
    /// The decoding example: decodePNG returns a DecodedImage with the
    /// geometry and the 8-bit RGBA pixels.
    func testDecodingExample() throws {
        // Build a small PNG to decode (the README reads from a URL; here the
        // bytes come from the encoder).
        let samples = [UInt8](repeating: 128, count: 2 * 2 * 4)
        let png = try encodePNG(samples: samples, width: 2, height: 2,
                                colorType: 6, bitDepth: 8, interlace: 0,
                                palette: nil, ancillary: [], options: EncodeOptions())
        let image = try decodePNG(png)
        XCTAssertEqual(image.width, 2)
        XCTAssertEqual(image.height, 2)
        XCTAssertEqual(image.colorType, 6)
        XCTAssertEqual(image.bitDepth, 8)
        // The pixels: image.rgba8[y][x * 4 ... x * 4 + 3] is the RGBA.
        XCTAssertEqual(image.rgba8[0][0], 128)
        XCTAssertEqual(image.rgba8[0][3], 128)
    }

    /// The limits example: decodePNG takes a Limits.
    func testLimitsExample() throws {
        let samples = [UInt8](repeating: 128, count: 2 * 2 * 4)
        let png = try encodePNG(samples: samples, width: 2, height: 2,
                                colorType: 6, bitDepth: 8, interlace: 0,
                                palette: nil, ancillary: [], options: EncodeOptions())
        let image = try decodePNG(png, limits: Limits(maxPixels: 100_000_000))
        XCTAssertEqual(image.width, 2)
    }

    /// The encoding example: encodePNG takes sample bytes, the geometry, and
    /// EncodeOptions, and returns PNG bytes.
    func testEncodingExample() throws {
        let samples = [UInt8](repeating: 200, count: 3 * 3 * 4)
        let w = 3, h = 3
        let options = EncodeOptions(filter: .minimumSumOfAbsoluteDifferences, zlibLevel: 6)
        let png = try encodePNG(samples: samples, width: w, height: h,
                                colorType: 6, bitDepth: 8, interlace: 0,
                                palette: nil, ancillary: [], options: options)
        XCTAssertFalse(png.isEmpty)
        // The output starts with the PNG signature.
        XCTAssertEqual(Array(png.prefix(8)), pngSignature)
    }

    /// The APNG example: decodeAPNG and compositeAPNG.
    func testAPNGExample() throws {
        // Build a minimal APNG (default image only, no frames).
        let samples = [UInt8](repeating: 255, count: 2 * 2 * 4)
        let defaultPNG = try encodePNG(samples: samples, width: 2, height: 2,
                                       colorType: 6, bitDepth: 8, interlace: 0,
                                       palette: nil, ancillary: [], options: EncodeOptions())
        // Wrap it as an APNG by adding an acTL chunk (the test helper builds
        // the chunks by hand, as the APNG tests do).
        let apng = try makeMinimalAPNG(defaultSamples: samples, width: 2, height: 2)
        let anim = try decodeAPNG(apng)
        let canvases = compositeAPNG(anim)
        XCTAssertEqual(canvases.count, 1)  // the default canvas, no frames
        XCTAssertEqual(canvases[0].width, 2)
        _ = defaultPNG
    }

    /// The errors example: a PNGError carries the rule, offset, and section.
    func testErrorExample() throws {
        // A truncated file: the signature is there but the IHDR is missing.
        let bad: [UInt8] = Array(pngSignature)
        do {
            _ = try decodePNG(bad)
            XCTFail("a file with no IHDR must throw")
        } catch let error as PNGError {
            XCTAssertFalse(error.rule.isEmpty)
            XCTAssertFalse(error.section.isEmpty)
            // The description includes the offset and the section.
            XCTAssertTrue(error.description.contains("§"))
        }
    }

    /// Build a minimal valid APNG (a default image, no frames) for the APNG
    /// example.
    private func makeMinimalAPNG(defaultSamples: [UInt8], width: UInt32, height: UInt32) throws -> [UInt8] {
        var out = [UInt8]()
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
        func u32(_ v: UInt32) -> [UInt8] {
            [UInt8((v >> 24) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)]
        }
        out.append(contentsOf: pngSignature)
        var ihdr = u32(width) + u32(height)
        ihdr.append(8); ihdr.append(6); ihdr.append(0); ihdr.append(0); ihdr.append(0)
        chunk("IHDR", ihdr)
        chunk("acTL", u32(1) + u32(0))  // one frame, play forever
        // The default image is the animation's first frame: its fcTL
        // (sequence 0) comes before the IDAT.
        let fc0 = u32(0) + u32(width) + u32(height) + u32(0) + u32(0)
            + [0, 0, 0, 1, 0, 0]
        chunk("fcTL", fc0)
        let filtered = try buildFilteredRows(samples: defaultSamples, width: Int(width),
                                             height: Int(height), colorType: 6, bitDepth: 8,
                                             interlace: 0, options: EncodeOptions())
        let idat = try Deflate.deflate(filtered, level: 6, wrapper: .zlib)
        chunk("IDAT", idat)
        chunk("IEND", [])
        return out
    }
}