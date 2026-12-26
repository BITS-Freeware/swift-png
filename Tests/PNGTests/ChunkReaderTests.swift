// M1 unit tests: the chunk reader (signature, framing, CRC-32), the
// chunk-naming rules, the IHDR and PLTE checks, and the chunk-ordering
// rules. Every test cites the W3C PNG Specification section it covers.

import XCTest
@testable import PNG

final class ChunkReaderTests: XCTestCase {
    /// A minimal valid PNG: signature, IHDR, IDAT (empty), IEND. The CRCs
    /// are computed by the library's own crc32 so the test checks the reader
    /// against the specification's rule, not against a hardcoded value.
    private func makePNG(chunks: [(String, [UInt8])]) -> [UInt8] {
        var out = Array(pngSignature)
        for (type, data) in chunks {
            var length = UInt32(data.count)
            out.append(UInt8((length >> 24) & 0xFF))
            out.append(UInt8((length >> 16) & 0xFF))
            out.append(UInt8((length >> 8) & 0xFF))
            out.append(UInt8(length & 0xFF))
            out.append(contentsOf: Array(type.utf8))
            out.append(contentsOf: data)
            let crc = chunkCRC(type: type, data: data)
            out.append(UInt8((crc >> 24) & 0xFF))
            out.append(UInt8((crc >> 16) & 0xFF))
            out.append(UInt8((crc >> 8) & 0xFF))
            out.append(UInt8(crc & 0xFF))
        }
        return out
    }

    /// §4.4: the signature check.
    func testSignature() throws {
        var reader = ChunkReader(Array(pngSignature))
        try reader.checkSignature()
        // A bad signature fails at the first differing byte.
        var bad = Array(pngSignature)
        bad[3] = 0x00
        var badReader = ChunkReader(bad)
        XCTAssertThrowsError(try badReader.checkSignature()) { error in
            guard let e = error as? PNGError else { return XCTFail("not a PNGError") }
            XCTAssertEqual(e.offset, 3)
            XCTAssertEqual(e.section, "4.4")
        }
    }

    /// §4.1, §4.1.2, §5.4: the framing and the CRC.
    func testChunkFramingAndCRC() throws {
        let ihdrData: [UInt8] = [
            0, 0, 0, 1,   // width 1
            0, 0, 0, 1,   // height 1
            8,            // bit depth
            0,            // color type (greyscale)
            0,            // compression
            0,            // filter
            0,            // interlace
        ]
        let bytes = makePNG(chunks: [("IHDR", ihdrData), ("IEND", [])])
        var reader = ChunkReader(bytes)
        let chunks = try reader.readAllChunks()
        XCTAssertEqual(chunks.count, 2)
        XCTAssertEqual(chunks[0].type, "IHDR")
        XCTAssertEqual(chunks[0].data, ihdrData)
        XCTAssertEqual(chunks[1].type, "IEND")
        // The offsets: IHDR starts at 8 (after the signature).
        XCTAssertEqual(chunks[0].offset, 8)
    }

    /// §4.1.2, §5.4: a corrupt CRC fails with the stored and computed values.
    func testBadCRC() {
        let ihdrData: [UInt8] = [0, 0, 0, 1, 0, 0, 0, 1, 8, 0, 0, 0, 0]
        var bytes = makePNG(chunks: [("IHDR", ihdrData)])
        // Corrupt the CRC of the IHDR (the last four bytes).
        let crcIndex = bytes.count - 4
        bytes[crcIndex] ^= 0xFF
        var badReader = ChunkReader(bytes)
        XCTAssertThrowsError(try badReader.readAllChunks()) { error in
            guard let e = error as? PNGError else { return XCTFail("not a PNGError") }
            XCTAssertEqual(e.section, "4.1.2")
            XCTAssertTrue(e.rule.contains("CRC-32 mismatch"))
        }
    }

    /// §4.1: a chunk truncated mid-way fails.
    func testTruncatedChunk() {
        let ihdrData: [UInt8] = [0, 0, 0, 1, 0, 0, 0, 1, 8, 0, 0, 0, 0]
        var bytes = makePNG(chunks: [("IHDR", ihdrData)])
        bytes.removeLast()  // cut the CRC
        var truncReader = ChunkReader(bytes)
        XCTAssertThrowsError(try truncReader.readAllChunks()) { error in
            guard let e = error as? PNGError else { return XCTFail("not a PNGError") }
            XCTAssertEqual(e.section, "4.1")
        }
    }

    /// §4.5.3, §4.1.2: the chunk-naming rules (critical vs ancillary by the
    /// first byte's case).
    func testChunkNaming() {
        XCTAssertTrue(isCriticalChunkType("IHDR"))
        XCTAssertTrue(isCriticalChunkType("PLTE"))
        XCTAssertTrue(isCriticalChunkType("IDAT"))
        XCTAssertTrue(isCriticalChunkType("IEND"))
        XCTAssertFalse(isCriticalChunkType("gAMA"))
        XCTAssertFalse(isCriticalChunkType("tEXt"))
        XCTAssertFalse(isCriticalChunkType("sRGB"))
        XCTAssertFalse(isCriticalChunkType("iCCP"))
    }

    /// §5.4: the CRC-32 matches the known value for "IEND" with no data.
    func testCRC32KnownValue() {
        // The CRC-32 of the bytes "IEND" (the type of the empty IEND chunk)
        // is a fixed value the specification's algorithm produces.
        let crc = chunkCRC(type: "IEND", data: [])
        // Compute it independently with the reference algorithm.
        var table = [UInt32](repeating: 0, count: 256)
        for i in 0..<256 {
            var c = UInt32(i)
            for _ in 0..<8 {
                c = (c & 1) == 1 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
            }
            table[i] = c
        }
        var crcRef: UInt32 = 0xFFFFFFFF
        for b in Array("IEND".utf8) {
            crcRef = table[Int((crcRef ^ UInt32(b)) & 0xFF)] ^ (crcRef >> 8)
        }
        crcRef ^= 0xFFFFFFFF
        XCTAssertEqual(crc, crcRef)
    }
}

final class CriticalChunkTests: XCTestCase {
    /// §11.2: the IHDR parses and every field is checked.
    func testIHDR() throws {
        let good: [UInt8] = [0, 0, 0, 10, 0, 0, 0, 20, 8, 2, 0, 0, 0]
        let header = try ImageHeader(data: good, offset: 8)
        XCTAssertEqual(header.width, 10)
        XCTAssertEqual(header.height, 20)
        XCTAssertEqual(header.bitDepth, 8)
        XCTAssertEqual(header.colorType, 2)
        XCTAssertEqual(header.interlaceMethod, 0)

        // Width 0 fails (§11.2.2).
        XCTAssertThrowsError(try ImageHeader(data: [0, 0, 0, 0, 0, 0, 0, 1, 8, 2, 0, 0, 0], offset: 8))
        // Bit depth 3 for truecolour fails (§11.2.2).
        XCTAssertThrowsError(try ImageHeader(data: [0, 0, 0, 1, 0, 0, 0, 1, 3, 2, 0, 0, 0], offset: 8))
        // Color type 7 fails (§11.2.2).
        XCTAssertThrowsError(try ImageHeader(data: [0, 0, 0, 1, 0, 0, 0, 1, 8, 7, 0, 0, 0], offset: 8))
        // Compression method 1 fails (§11.2.3).
        XCTAssertThrowsError(try ImageHeader(data: [0, 0, 0, 1, 0, 0, 0, 1, 8, 2, 1, 0, 0], offset: 8))
        // Filter method 1 fails (§11.2.4).
        XCTAssertThrowsError(try ImageHeader(data: [0, 0, 0, 1, 0, 0, 0, 1, 8, 2, 0, 1, 0], offset: 8))
        // Interlace 2 fails (§11.2.6).
        XCTAssertThrowsError(try ImageHeader(data: [0, 0, 0, 1, 0, 0, 0, 1, 8, 2, 0, 0, 2], offset: 8))
        // Wrong length fails.
        XCTAssertThrowsError(try ImageHeader(data: [0, 0, 0, 1], offset: 8))
    }

    /// §11.3.3: the PLTE parses and its length is checked.
    func testPLTE() throws {
        let good: [UInt8] = [255, 0, 0, 0, 255, 0, 0, 0, 255]
        let palette = try Palette(data: good, offset: 8)
        XCTAssertEqual(palette.entries.count, 3)
        XCTAssertEqual(palette.entries[0].r, 255)
        XCTAssertEqual(palette.entries[1].g, 255)
        XCTAssertEqual(palette.entries[2].b, 255)

        // Length not a multiple of 3 fails.
        XCTAssertThrowsError(try Palette(data: [1, 2, 3, 4], offset: 8))
        // Empty fails.
        XCTAssertThrowsError(try Palette(data: [], offset: 8))
        // More than 256 entries fails.
        let tooMany = [UInt8](repeating: 0, count: 257 * 3)
        XCTAssertThrowsError(try Palette(data: tooMany, offset: 8))
    }

    /// §4.1.3, §8.2: the ordering rules.
    func testChunkOrder() throws {
        func chunk(_ type: String, _ offset: Int) -> PNGChunk {
            PNGChunk(type: type, data: [], offset: offset)
        }
        // A valid order: IHDR, PLTE, IDAT, IEND.
        try checkChunkOrder([chunk("IHDR", 8), chunk("PLTE", 30), chunk("IDAT", 50), chunk("IEND", 70)])
        // Missing IHDR.
        XCTAssertThrowsError(try checkChunkOrder([chunk("IDAT", 8), chunk("IEND", 50)]))
        // Missing IEND.
        XCTAssertThrowsError(try checkChunkOrder([chunk("IHDR", 8), chunk("IDAT", 30)]))
        // Duplicate IHDR.
        XCTAssertThrowsError(try checkChunkOrder([chunk("IHDR", 8), chunk("IHDR", 30), chunk("IEND", 50)]))
        // IDAT before IHDR.
        XCTAssertThrowsError(try checkChunkOrder([chunk("IDAT", 8), chunk("IHDR", 30), chunk("IEND", 50)]))
        // PLTE after IDAT.
        XCTAssertThrowsError(try checkChunkOrder([chunk("IHDR", 8), chunk("IDAT", 30), chunk("PLTE", 50), chunk("IEND", 70)]))
        // Chunk after IEND.
        XCTAssertThrowsError(try checkChunkOrder([chunk("IHDR", 8), chunk("IEND", 30), chunk("tEXt", 50)]))
    }
}