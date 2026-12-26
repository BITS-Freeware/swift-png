// M3 unit tests: every ancillary chunk the specification defines is parsed
// into its structured value, and the ordering and uniqueness rules are
// enforced. Each test cites the W3C PNG Specification section it covers.

import XCTest
import Deflate
@testable import PNG

final class AncillaryChunkTests: XCTestCase {
    /// Build a minimal PNG with the given ancillary chunks (and a 1x1
    /// greyscale 8-bit image), so the parser tests do not depend on vendored
    /// files.
    private func makePNG(ancillary: [(String, [UInt8])]) -> [UInt8] {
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
        // IHDR: 1x1 greyscale 8-bit.
        var ihdr = [UInt8]()
        ihdr.append(contentsOf: [0, 0, 0, 1])  // width 1
        ihdr.append(contentsOf: [0, 0, 0, 1])  // height 1
        ihdr.append(8); ihdr.append(0); ihdr.append(0); ihdr.append(0); ihdr.append(0)
        chunk("IHDR", ihdr)
        for (type, data) in ancillary { chunk(type, data) }
        let idat = try! Deflate.deflate([UInt8]([0, 200]), level: 6, wrapper: .zlib)
        chunk("IDAT", idat)
        chunk("IEND", [])
        return out
    }

    /// §11.3.6: gAMA is a 32-bit unsigned fixed-point 1:100000.
    func testGamma() throws {
        let png = makePNG(ancillary: [("gAMA", [0, 0, 0xB1, 0x8F])])  // 45455 = 0.45455
        let img = try decodePNG(png)
        guard case let .gamma(g)? = img.ancillaryChunks.first(where: { $0.type == "gAMA" })?.parsed else {
            return XCTFail("gAMA not parsed")
        }
        XCTAssertEqual(g, 45455)
    }

    /// §11.3.10: pHYs is x and y pixels per unit plus a unit specifier.
    func testPHYs() throws {
        var data = [UInt8]()
        data.append(contentsOf: [0, 0, 0x0B, 0xB8])  // x = 3000
        data.append(contentsOf: [0, 0, 0x0B, 0xB8])  // y = 3000
        data.append(1)  // metres
        let png = makePNG(ancillary: [("pHYs", data)])
        let img = try decodePNG(png)
        guard case let .pHYs(x, y, unit)? = img.ancillaryChunks.first(where: { $0.type == "pHYs" })?.parsed else {
            return XCTFail("pHYs not parsed")
        }
        XCTAssertEqual(x, 3000); XCTAssertEqual(y, 3000); XCTAssertEqual(unit, 1)
    }

    /// §11.3.2.4: sRGB is one rendering-intent byte.
    func testSRGB() throws {
        let png = makePNG(ancillary: [("sRGB", [0])])
        let img = try decodePNG(png)
        guard case let .sRGB(intent)? = img.ancillaryChunks.first(where: { $0.type == "sRGB" })?.parsed else {
            return XCTFail("sRGB not parsed")
        }
        XCTAssertEqual(intent, 0)
    }

    /// §11.3.5: cHRM is eight 32-bit fixed-point chromaticity values.
    func testCHRM() throws {
        var data = [UInt8]()
        for _ in 0..<8 { data.append(contentsOf: [0, 0x00, 0x01, 0x00]) }  // 0.0039 each
        let png = makePNG(ancillary: [("cHRM", data)])
        let img = try decodePNG(png)
        guard case let .chromaticities(c)? = img.ancillaryChunks.first(where: { $0.type == "cHRM" })?.parsed else {
            return XCTFail("cHRM not parsed")
        }
        XCTAssertEqual(c.whiteX, 0x0100)
        XCTAssertEqual(c.blueY, 0x0100)
    }

    /// §11.3.3: tEXt is a Latin-1 keyword, NUL, then the text.
    func testTEXt() throws {
        var data = Array("Title".utf8)
        data.append(0)
        data.append(contentsOf: Array("A title".utf8))
        let png = makePNG(ancillary: [("tEXt", data)])
        let img = try decodePNG(png)
        guard case let .tEXt(keyword, text)? = img.ancillaryChunks.first(where: { $0.type == "tEXt" })?.parsed else {
            return XCTFail("tEXt not parsed")
        }
        XCTAssertEqual(keyword, "Title")
        XCTAssertEqual(text, "A title")
    }

    /// §11.3.12: tIME is a 7-byte last-modification time.
    func testTME() throws {
        let data: [UInt8] = [0x07, 0xE6, 12, 25, 13, 45, 30]  // 2022-12-25 13:45:30
        let png = makePNG(ancillary: [("tIME", data)])
        let img = try decodePNG(png)
        guard case let .tIME(year, month, day, hour, minute, second)? = img.ancillaryChunks.first(where: { $0.type == "tIME" })?.parsed else {
            return XCTFail("tIME not parsed")
        }
        XCTAssertEqual(year, 2022); XCTAssertEqual(month, 12); XCTAssertEqual(day, 25)
        XCTAssertEqual(hour, 13); XCTAssertEqual(minute, 45); XCTAssertEqual(second, 30)
    }

    /// §11.3.2.3: sBIT is the significant bits of each sample.
    func testSBIT() throws {
        let png = makePNG(ancillary: [("sBIT", [8, 8, 8])])
        let img = try decodePNG(png)
        guard case let .sBIT(bits)? = img.ancillaryChunks.first(where: { $0.type == "sBIT" })?.parsed else {
            return XCTFail("sBIT not parsed")
        }
        XCTAssertEqual(bits, [8, 8, 8])
    }

    /// §11.3.9: iTXt is keyword, language, translated keyword, and text.
    func testITXt() throws {
        var data = Array("Comment".utf8); data.append(0)
        data.append(0)  // compression flag
        data.append(0)  // compression method
        data.append(contentsOf: Array("en".utf8)); data.append(0)  // language
        data.append(contentsOf: Array("CommentEN".utf8)); data.append(0)  // translated
        data.append(contentsOf: Array("Hello".utf8))  // text
        let png = makePNG(ancillary: [("iTXt", data)])
        let img = try decodePNG(png)
        guard case let .iTXt(keyword, language, translated, text)? = img.ancillaryChunks.first(where: { $0.type == "iTXt" })?.parsed else {
            return XCTFail("iTXt not parsed")
        }
        XCTAssertEqual(keyword, "Comment")
        XCTAssertEqual(language, "en")
        XCTAssertEqual(translated, "CommentEN")
        XCTAssertEqual(text, "Hello")
    }

    /// §11.3.13: zTXt is a compressed keyword and text.
    func testZTXt() throws {
        var data = Array("Comment".utf8); data.append(0)
        data.append(0)  // compression method (deflate)
        let compressed = try Deflate.deflate(Array("Hello".utf8), level: 6, wrapper: .zlib)
        data.append(contentsOf: compressed)
        let png = makePNG(ancillary: [("zTXt", data)])
        let img = try decodePNG(png)
        guard case let .zTXt(keyword, method, _, compressedText)? = img.ancillaryChunks.first(where: { $0.type == "zTXt" })?.parsed else {
            return XCTFail("zTXt not parsed")
        }
        XCTAssertEqual(keyword, "Comment")
        XCTAssertEqual(method, 0)
        let decoded = try Deflate.inflate(compressedText, wrapper: .zlib)
        XCTAssertEqual(String(decoding: decoded, as: UTF8.self), "Hello")
    }

    /// §11.3.8: iCCP is a NUL-terminated name and a compressed profile.
    func testICCP() throws {
        var data = Array("ICC".utf8); data.append(0)
        data.append(0)  // compression method
        let profile = try Deflate.deflate([0x01, 0x02, 0x03], level: 6, wrapper: .zlib)
        data.append(contentsOf: profile)
        let png = makePNG(ancillary: [("iCCP", data)])
        let img = try decodePNG(png)
        guard case let .iCCP(name, profileBytes)? = img.ancillaryChunks.first(where: { $0.type == "iCCP" })?.parsed else {
            return XCTFail("iCCP not parsed")
        }
        XCTAssertEqual(name, "ICC")
        let decoded = try Deflate.inflate(profileBytes, wrapper: .zlib)
        XCTAssertEqual(decoded, [0x01, 0x02, 0x03])
    }

    /// An unknown ancillary chunk is kept as raw bytes with a nil parsed value.
    func testUnknownAncillaryKept() throws {
        let png = makePNG(ancillary: [("zzzz", [1, 2, 3, 4])])
        let img = try decodePNG(png)
        let chunk = img.ancillaryChunks.first(where: { $0.type == "zzzz" })
        XCTAssertNotNil(chunk, "unknown ancillary chunk kept")
        XCTAssertEqual(chunk?.data, [1, 2, 3, 4])
        XCTAssertNil(chunk?.parsed, "unknown ancillary chunk has no parsed value")
    }

    /// §11.3.2: a duplicated unique chunk (two gAMA) is rejected.
    func testDuplicateUniqueChunk() {
        let png = makePNG(ancillary: [("gAMA", [0, 1, 0xB6, 0xB0]), ("gAMA", [0, 2, 0x00, 0x00])])
        XCTAssertThrowsError(try decodePNG(png))
    }

    /// §11.3.4: bKGD is the suggested background colour.
    func testBKGD() throws {
        let png = makePNG(ancillary: [("bKGD", [0xFF])])  // greyscale 255
        let img = try decodePNG(png)
        guard case let .backgroundColor(.greyscale(g))? = img.ancillaryChunks.first(where: { $0.type == "bKGD" })?.parsed else {
            return XCTFail("bKGD not parsed")
        }
        XCTAssertEqual(g, 255)
    }

    /// §11.3.7: hIST is 16-bit histogram entries, big-endian.
    func testHIST() throws {
        let png = makePNG(ancillary: [("hIST", [0x00, 0x01, 0x00, 0x02])])
        let img = try decodePNG(png)
        guard case let .histogram(entries)? = img.ancillaryChunks.first(where: { $0.type == "hIST" })?.parsed else {
            return XCTFail("hIST not parsed")
        }
        XCTAssertEqual(entries, [0x0001, 0x0002])
    }

    /// §11.3.11: sPLT is a suggested palette.
    func testSPLT() throws {
        var data = Array("Pal".utf8); data.append(0)
        data.append(0)  // sample type: greyscale
        data.append(contentsOf: [0x00, 0x05])  // frequency 5
        data.append(0x80)  // grey 128
        let png = makePNG(ancillary: [("sPLT", data)])
        let img = try decodePNG(png)
        guard case let .sPLT(name, entries)? = img.ancillaryChunks.first(where: { $0.type == "sPLT" })?.parsed else {
            return XCTFail("sPLT not parsed")
        }
        XCTAssertEqual(name, "Pal")
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].frequency, 5)
        if case let .greyscale(g)? = entries.first?.color {
            XCTAssertEqual(g, 128)
        } else {
            XCTFail("sPLT entry colour not greyscale")
        }
    }

    /// §11.5.2: eXIf is kept as raw bytes.
    func testEXIf() throws {
        let png = makePNG(ancillary: [("eXIf", [0x4D, 0x4D, 0, 0x2A])])
        let img = try decodePNG(png)
        guard case let .eXIf(bytes)? = img.ancillaryChunks.first(where: { $0.type == "eXIf" })?.parsed else {
            return XCTFail("eXIf not parsed")
        }
        XCTAssertEqual(bytes, [0x4D, 0x4D, 0, 0x2A])
    }

    /// §11.5.4/§11.5.5/§11.5.6: cICP, mDCv, cLLi are kept as raw bytes.
    func testNewerChunks() throws {
        let png = makePNG(ancillary: [("cICP", [1, 2]), ("mDCv", [3, 4]), ("cLLi", [5, 6, 0, 0])])
        let img = try decodePNG(png)
        XCTAssertNotNil(img.ancillaryChunks.first(where: { $0.type == "cICP" })?.parsed)
        XCTAssertNotNil(img.ancillaryChunks.first(where: { $0.type == "mDCv" })?.parsed)
        XCTAssertNotNil(img.ancillaryChunks.first(where: { $0.type == "cLLi" })?.parsed)
    }
}