// M6 unit tests: each limit has a test that a hostile file fails within it
// (ROADMAP M6). The hostile files are a 2^31 x 2^31 header, a zlib bomb, a
// million tiny chunks, and a huge iTXt.

import XCTest
import Deflate
@testable import PNG

final class LimitsTests: XCTestCase {
    /// Build a minimal PNG with the given IHDR geometry (the data is a valid
    /// zlib stream of the right size, so only the geometry limit fires).
    private func makePNG(width: UInt32, height: UInt32, bitDepth: UInt8 = 8,
                         colorType: UInt8 = 0) -> [UInt8] {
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
        out.append(contentsOf: pngSignature)
        var ihdr = [UInt8]()
        for shift in [24, 16, 8, 0] { ihdr.append(UInt8((width >> UInt32(shift)) & 0xFF)) }
        for shift in [24, 16, 8, 0] { ihdr.append(UInt8((height >> UInt32(shift)) & 0xFF)) }
        ihdr.append(bitDepth); ihdr.append(colorType); ihdr.append(0); ihdr.append(0); ihdr.append(0)
        chunk("IHDR", ihdr)
        let idat = try! Deflate.deflate([UInt8](repeating: 0, count: 16), level: 6, wrapper: .zlib)
        chunk("IDAT", idat)
        chunk("IEND", [])
        return out
    }

    /// §11.2.2: a 2^31 x 2^31 header fails within the width limit.
    func testHugeHeaderFails() {
        let png = makePNG(width: 0x7FFF_FFFF, height: 0x7FFF_FFFF)
        XCTAssertThrowsError(try decodePNG(png), "a 2^31 x 2^31 header must fail within the limit")
    }

    /// §11.2.3: a width over the limit fails.
    func testWidthOverLimit() {
        let png = makePNG(width: 2_000_000, height: 1)
        XCTAssertThrowsError(try decodePNG(png, limits: Limits(maxWidth: 1_000_000)),
                             "a width over the limit must fail")
    }

    /// §11.2.3: a height over the limit fails.
    func testHeightOverLimit() {
        let png = makePNG(width: 1, height: 2_000_000)
        XCTAssertThrowsError(try decodePNG(png, limits: Limits(maxHeight: 1_000_000)),
                             "a height over the limit must fail")
    }

    /// §11.2: the total pixels over the limit fail.
    func testPixelsOverLimit() {
        let png = makePNG(width: 2_000, height: 2_000)  // 4 million pixels
        XCTAssertThrowsError(try decodePNG(png, limits: Limits(maxPixels: 1_000_000)),
                             "the total pixels over the limit must fail")
    }

    /// §4.1.1.1: a huge chunk (a huge iTXt) fails within the chunk data length
    /// limit.
    func testHugeChunkFails() {
        // Build a PNG whose iTXt chunk declares a huge length.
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
        out.append(contentsOf: pngSignature)
        var ihdr = [UInt8]()
        ihdr.append(contentsOf: [0, 0, 0, 1, 0, 0, 0, 1, 8, 0, 0, 0, 0])
        chunk("IHDR", ihdr)
        // A chunk with a declared length over the limit (the data is short,
        // but the length check fires before the data read).
        var hugeLength = [UInt8]()
        let huge: UInt32 = 0x7FFF_FFFF
        hugeLength.append(UInt8((huge >> 24) & 0xFF)); hugeLength.append(UInt8((huge >> 16) & 0xFF))
        hugeLength.append(UInt8((huge >> 8) & 0xFF)); hugeLength.append(UInt8(huge & 0xFF))
        hugeLength.append(contentsOf: Array("iTXt".utf8))
        out.append(contentsOf: hugeLength)
        XCTAssertThrowsError(try decodePNG(out, limits: Limits(maxChunkDataLength: 1_000_000)),
                             "a huge chunk must fail within the chunk data length limit")
    }

    /// §4.1: a million tiny chunks fail within the chunk count limit.
    func testManyChunksFails() {
        // Build a PNG with many tiny (empty) unknown ancillary chunks.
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
        out.append(contentsOf: pngSignature)
        var ihdr = [UInt8]()
        ihdr.append(contentsOf: [0, 0, 0, 1, 0, 0, 0, 1, 8, 0, 0, 0, 0])
        chunk("IHDR", ihdr)
        // 200 tiny unknown ancillary chunks (over a small limit). Each uses a
        // distinct lowercase type so it is ancillary and unknown.
        let types = ["aaaa", "aaab", "aaac", "aaba", "aabb", "aabc", "aacb", "aacc"]
        for i in 0..<200 {
            let type = types[i % types.count]
            out.append(contentsOf: [0, 0, 0, 0])  // zero-length data
            out.append(contentsOf: Array(type.utf8))
            let crc = chunkCRC(type: type, data: [])
            out.append(UInt8((crc >> 24) & 0xFF)); out.append(UInt8((crc >> 16) & 0xFF))
            out.append(UInt8((crc >> 8) & 0xFF)); out.append(UInt8(crc & 0xFF))
        }
        let idat = try! Deflate.deflate([UInt8]([0, 0]), level: 6, wrapper: .zlib)
        chunk("IDAT", idat)
        chunk("IEND", [])
        XCTAssertThrowsError(try decodePNG(out, limits: Limits(maxChunks: 100)),
                             "a million tiny chunks must fail within the chunk count limit")
    }

    /// §11.1: a zlib bomb fails within the decompressed size limit. A small
    /// compressed stream that inflates to more than the limit.
    func testZlibBombFails() throws {
        // A zlib stream that inflates to a large buffer of zeros: highly
        // compressible, so it is small on disk but large in memory.
        let large = [UInt8](repeating: 0, count: 2_000_000)
        let compressed = try Deflate.deflate(large, level: 9, wrapper: .zlib)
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
        out.append(contentsOf: pngSignature)
        var ihdr = [UInt8]()
        ihdr.append(contentsOf: [0, 0, 0, 1, 0, 0, 0, 1, 8, 0, 0, 0, 0])
        chunk("IHDR", ihdr)
        chunk("IDAT", compressed)
        chunk("IEND", [])
        XCTAssertThrowsError(try decodePNG(out, limits: Limits(maxDecompressedBytes: 1_000_000)),
                             "a zlib bomb must fail within the decompressed size limit")
    }
}