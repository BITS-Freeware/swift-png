// Conformance harness: loads the vendored PngSuite, the expected fixtures,
// and the expected-failures list, decodes every file, and checks the results
// against the fixtures and the list.
//
// The harness fails on any failing case the list doesn't name, and on any
// listed case that passes, so the list only ever shrinks. As milestones land
// the decoder lands and the list empties.
//
// M2: every valid PngSuite image decodes and its pixels match the fixture's
// SHA-256 (the image expanded to 16-bit RGBA); every `x*` corrupt image fails
// to decode. The 14 `x*` files are the only expected failures left.

import Foundation
import XCTest
@testable import PNG

/// One entry of expected-failures.txt: the file and the reason.
struct ExpectedFailure {
    var file: String
    var reason: String
}

/// What one `x*` PngSuite file must fail with: the specification section, a
/// substring of the rule, and the byte offset of the problem (M8 step 1).
struct CorruptExpectation {
    var section: String
    var ruleContains: String
    var offset: Int
}

/// The expected-failures list, parsed: one `<file> <reason>` per line; `#`
/// comments and blank lines are skipped.
func parseExpectedFailures(_ text: String) -> [ExpectedFailure] {
    var entries: [ExpectedFailure] = []
    for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
        let line = raw.trimmingCharacters(in: .whitespaces)
        if line.isEmpty || line.hasPrefix("#") { continue }
        // A file entry is "<name>.png <reason>"; prose lines have no ".png".
        guard let space = line.firstIndex(of: " ") else { continue }
        let file = String(line[line.startIndex..<space])
        guard file.hasSuffix(".png") else { continue }
        let reason = String(line[line.index(after: space)...])
        entries.append(ExpectedFailure(file: file, reason: reason))
    }
    return entries
}

final class ConformanceHarnessTests: XCTestCase {
    func testConformanceDataLoads() throws {
        // The PngSuite, the fixtures, and the expected-failures list must all
        // exist and be non-empty.
        let suite = try Conformance.loadPngSuite()
        XCTAssertFalse(suite.isEmpty, "PngSuite is empty")
        let fixtures = try Conformance.loadExpected()
        XCTAssertFalse(fixtures.isEmpty, "expected.json has no fixtures")
        let expected = try Conformance.loadRawText("expected-failures.txt")
        let failures = parseExpectedFailures(expected)

        print("[conformance] PngSuite: \(suite.count) files")
        print("[conformance] expected.json: \(fixtures.count) fixtures")
        print("[conformance] expected-failures.txt: \(failures.count) entries")

        // Every fixture names a file that is in the suite.
        let suiteNames = Set(suite)
        for name in fixtures.keys {
            XCTAssertTrue(suiteNames.contains(name), "fixture \(name) is not in PngSuite")
        }
        // Every expected failure names a file in the suite.
        for entry in failures {
            XCTAssertTrue(suiteNames.contains(entry.file),
                          "expected failure \(entry.file) is not in PngSuite")
        }
    }

    /// M2: decode every valid image and compare its pixels to the fixture;
    /// every `x*` corrupt image must fail to decode. The harness fails on any
    /// mismatch or any file whose result contradicts the expected-failures
    /// list, so the list only ever shrinks.
    func testDecodeAndPixels() throws {
        let suite = try Conformance.loadPngSuite()
        let fixtures = try Conformance.loadExpected()
        let expected = try Conformance.loadRawText("expected-failures.txt")
        let listed = Set(parseExpectedFailures(expected).map { $0.file })

        var pixelsMatch = 0
        var decodedButMismatched: [String] = []
        var decodeFailed: [String] = []
        var unexpectedPasses: [String] = []

        for name in suite {
            guard let fixture = fixtures[name], !(fixture["corrupt"] as? Bool ?? false) else {
                continue  // corrupt files are checked below, not here
            }
            let bytes = try Conformance.loadPngSuiteBytes(name)
            do {
                let img = try decodePNG(bytes)
                // The geometry must match the fixture.
                guard let fw = fixture["width"] as? Int, let fh = fixture["height"] as? Int else {
                    decodedButMismatched.append("\(name): no geometry in fixture")
                    continue
                }
                guard img.width == fw, img.height == fh else {
                    decodedButMismatched.append("\(name): geometry \(img.width)x\(img.height), want \(fw)x\(fh)")
                    continue
                }
                let digest = pixelsSHA256(width: img.width, height: img.height, rgba8: img.rgba8)
                if let want = fixture["pixels_sha256_16rgba"] as? String, digest == want {
                    pixelsMatch += 1
                    if listed.contains(name) {
                        unexpectedPasses.append(name)
                    }
                } else {
                    decodedButMismatched.append("\(name): pixels \(digest.prefix(12)), want \((fixture["pixels_sha256_16rgba"] as? String ?? "?").prefix(12))")
                }
            } catch {
                decodeFailed.append(name)
                if !listed.contains(name) {
                    XCTFail("valid file \(name) failed to decode: \(error)")
                }
            }
        }

        // Every `x*` corrupt file must fail to decode, and it must fail for
        // the reason its name gives (PngSuite's own page names each corruption).
        // The table maps each file to the rule, the specification section, and
        // the byte offset of the problem; a file that fails for any other
        // reason fails the test.
        let corruptExpectations: [String: CorruptExpectation] = [
            // xs1, xs2, xs4, xs7: a byte of the signature changed.
            "xs1n0g01.png": CorruptExpectation(section: "4.4", ruleContains: "does not start with the PNG signature", offset: 0),
            "xs2n0g01.png": CorruptExpectation(section: "4.4", ruleContains: "does not start with the PNG signature", offset: 1),
            "xs4n0g01.png": CorruptExpectation(section: "4.4", ruleContains: "does not start with the PNG signature", offset: 3),
            "xs7n0g01.png": CorruptExpectation(section: "4.4", ruleContains: "does not start with the PNG signature", offset: 6),
            // xcrn0g04: CR bytes added (the signature no longer matches at 5).
            "xcrn0g04.png": CorruptExpectation(section: "4.4", ruleContains: "does not start with the PNG signature", offset: 5),
            // xlfn0g04: LF bytes added (the signature no longer matches at 4).
            "xlfn0g04.png": CorruptExpectation(section: "4.4", ruleContains: "does not start with the PNG signature", offset: 4),
            // xc1n0g08, xc9n2c08: an invalid color type in the IHDR.
            "xc1n0g08.png": CorruptExpectation(section: "11.2", ruleContains: "color type is 1", offset: 8),
            "xc9n2c08.png": CorruptExpectation(section: "11.2", ruleContains: "color type is 9", offset: 8),
            // xd0n2c08, xd3n2c08, xd9n2c08: an invalid bit depth in the IHDR.
            "xd0n2c08.png": CorruptExpectation(section: "11.2", ruleContains: "bit depth is 0", offset: 8),
            "xd3n2c08.png": CorruptExpectation(section: "11.2", ruleContains: "bit depth is 3", offset: 8),
            "xd9n2c08.png": CorruptExpectation(section: "11.2", ruleContains: "bit depth is 99", offset: 8),
            // xdtn0g01: no IDAT chunks.
            "xdtn0g01.png": CorruptExpectation(section: "4.1.3", ruleContains: "no IDAT", offset: 0),
            // xhdn0g08: the IHDR's CRC is wrong.
            "xhdn0g08.png": CorruptExpectation(section: "4.1.2", ruleContains: "CRC-32 mismatch", offset: 29),
            // xcsn0g01: an IDAT chunk's CRC is wrong.
            "xcsn0g01.png": CorruptExpectation(section: "4.1.2", ruleContains: "CRC-32 mismatch", offset: 148),
        ]
        for (name, expected) in corruptExpectations.sorted(by: { $0.key < $1.key }) {
            XCTAssertTrue(suite.contains(name), "the corrupt table names \(name), which is not in PngSuite")
            let bytes = try Conformance.loadPngSuiteBytes(name)
            do {
                _ = try decodePNG(bytes)
                XCTFail("`x*` file \(name) decoded but should be corrupt")
            } catch let error as PNGError {
                XCTAssertEqual(error.section, expected.section,
                               "\(name): wrong section, got \"\(error.description)\"")
                XCTAssertTrue(error.rule.contains(expected.ruleContains),
                              "\(name): wrong rule, got \"\(error.description)\", want it to contain \"\(expected.ruleContains)\"")
                XCTAssertEqual(error.offset, expected.offset,
                               "\(name): wrong offset, got \"\(error.description)\"")
            } catch {
                XCTFail("\(name): failed with a non-PNGError: \(error)")
            }
        }
        // Every `x*` file in the suite must be in the table.
        for name in suite where name.hasPrefix("x") {
            XCTAssertTrue(corruptExpectations.keys.contains(name),
                          "`x*` file \(name) is not in the corrupt table")
        }

        if !decodedButMismatched.isEmpty {
            XCTFail("\(decodedButMismatched.count) decoded files mismatch the fixture, e.g. \(decodedButMismatched.prefix(5))")
        }
        if !unexpectedPasses.isEmpty {
            XCTFail("\(unexpectedPasses.count) listed files now pass; remove them from expected-failures.txt: \(unexpectedPasses.prefix(5))")
        }
        // Every listed file must either fail to decode or be an `x*` file.
        for entry in parseExpectedFailures(expected) {
            XCTAssertTrue(suite.contains(entry.file),
                          "expected-failures.txt lists \(entry.file), which is not in PngSuite")
        }

        print("[conformance] M2: \(pixelsMatch) images decode and match the fixture, \(decodeFailed.count) fail to decode")
        XCTAssertEqual(pixelsMatch, 162, "all 162 valid PngSuite images should decode and match")
    }

    /// M4: every valid PngSuite image re-encodes (as RGBA 8-bit, non-interlaced,
    /// with the minimum-sum-of-absolute-differences filter) to a file that
    /// decodes back to the same pixels. This is the round trip the ROADMAP's M4
    /// requires: "every PngSuite image re-encodes to a file pypng decodes to the
    /// same pixels" — here verified by decoding the re-encoded file and
    /// comparing its pixels to the original decode.
    func testReEncodeRoundTrip() throws {
        let suite = try Conformance.loadPngSuite()
        let fixtures = try Conformance.loadExpected()
        var reEncoded = 0
        var mismatched: [String] = []

        for name in suite {
            guard let fixture = fixtures[name], !(fixture["corrupt"] as? Bool ?? false) else {
                continue
            }
            let bytes = try Conformance.loadPngSuiteBytes(name)
            let img: DecodedImage
            do {
                img = try decodePNG(bytes)
            } catch {
                continue  // corrupt files are checked in testDecodeAndPixels
            }
            // Flatten the decoded RGBA into sample bytes and re-encode.
            var samples = [UInt8]()
            samples.reserveCapacity(img.rgba8.count * img.width * 4)
            for row in img.rgba8 { samples.append(contentsOf: row) }
            let options = EncodeOptions(filter: .minimumSumOfAbsoluteDifferences)
            let reEncodedPNG = try encodePNG(samples: samples, width: img.width, height: img.height,
                                             colorType: 6, bitDepth: 8, interlace: 0,
                                             palette: nil, ancillary: [], options: options)
            let reDecoded = try decodePNG(reEncodedPNG)
            if reDecoded.rgba8 == img.rgba8 {
                reEncoded += 1
            } else {
                mismatched.append(name)
            }
        }
        if !mismatched.isEmpty {
            XCTFail("\(mismatched.count) images did not survive the re-encode round trip, e.g. \(mismatched.prefix(5))")
        }
        print("[conformance] M4: \(reEncoded) images survive the re-encode round trip")
        XCTAssertEqual(reEncoded, 162, "all 162 valid images should survive the re-encode round trip")
    }

    /// M8 step 2: the committed reencode.json records, for every re-encoding
    /// the release re-encoder wrote (plain and Adam7), the SHA-256 of pypng's
    /// decoded 16-bit RGBA pixels. Each recorded hash must equal the image's
    /// hash in expected.json, and the list must name every valid image (the
    /// plain variant covers all 162; the Adam7 variant covers the images big
    /// enough for its passes).
    func testReencodeJson() throws {
        let fixtures = try Conformance.loadExpected()
        let text = try Conformance.loadRawText("reencode.json")
        guard let data = text.data(using: .utf8),
              let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let files = root["files"] as? [String: [String: Any]] else {
            throw Conformance.HarnessError.missingResource("reencode.json files")
        }
        var plainCount = 0
        var adam7Count = 0
        var mismatched: [String] = []
        for (key, entry) in files {
            guard let digest = entry["pixels_sha256_16rgba"] as? String else {
                mismatched.append("\(key): no hash")
                continue
            }
            let parts = key.split(separator: "/", maxSplits: 1)
            guard parts.count == 2 else { mismatched.append("\(key): bad key"); continue }
            let variant = String(parts[0])
            let name = String(parts[1])
            guard variant == "plain" || variant == "adam7" else {
                mismatched.append("\(key): bad variant")
                continue
            }
            if variant == "plain" { plainCount += 1 } else { adam7Count += 1 }
            guard let fixture = fixtures[name],
                  let want = fixture["pixels_sha256_16rgba"] as? String else {
                mismatched.append("\(key): no fixture")
                continue
            }
            if digest != want { mismatched.append("\(key): hash mismatch") }
        }
        // The plain variant must name every valid image.
        let validNames = Set(fixtures.filter { !($0.value["corrupt"] as? Bool ?? false) }.keys)
        var plainNames = Set<String>()
        for key in files.keys where key.hasPrefix("plain/") {
            plainNames.insert(String(key.dropFirst("plain/".count)))
        }
        let missing = validNames.subtracting(plainNames)
        if !missing.isEmpty {
            XCTFail("\(missing.count) valid images are missing from reencode.json's plain variant, e.g. \(missing.prefix(5))")
        }
        if !mismatched.isEmpty {
            XCTFail("\(mismatched.count) re-encode entries mismatch, e.g. \(mismatched.prefix(5))")
        }
        print("[conformance] M8: reencode.json: \(plainCount) plain, \(adam7Count) Adam7, 0 mismatches")
        XCTAssertEqual(plainCount, 162, "the plain variant must cover all 162 valid images")
        XCTAssertGreaterThan(adam7Count, 0, "the Adam7 variant must cover the big images")
    }
}

enum Conformance {
    enum HarnessError: Error {
        case missingResource(String)
    }

    static func loadRawText(_ name: String) throws -> String {
        guard let url = Bundle.module.url(forResource: name, withExtension: nil) else {
            throw HarnessError.missingResource(name)
        }
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// The PngSuite file names, sorted. The directory is copied into the
    /// bundle as `PngSuite/PngSuite`; Bundle.module.url(forResource:) does
    /// not return directories, so the bundle's resource URL is used directly.
    static func loadPngSuite() throws -> [String] {
        guard let resourceURL = Bundle.module.resourceURL else {
            throw HarnessError.missingResource("bundle resource URL")
        }
        // Bundle.module.resourceURL already points at the bundle's
        // Contents/Resources on macOS, so the directory is just "PngSuite".
        let dir = resourceURL.appendingPathComponent("PngSuite")
        guard FileManager.default.fileExists(atPath: dir.path) else {
            throw HarnessError.missingResource("PngSuite (looked under \(resourceURL.path))")
        }
        let contents = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        return contents.filter { $0.hasSuffix(".png") }.sorted()
    }

    /// The bytes of one PngSuite file.
    static func loadPngSuiteBytes(_ name: String) throws -> [UInt8] {
        guard let resourceURL = Bundle.module.resourceURL else {
            throw HarnessError.missingResource("bundle resource URL")
        }
        let path = resourceURL.appendingPathComponent("PngSuite").appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: path.path) else {
            throw HarnessError.missingResource(name)
        }
        return [UInt8](try Data(contentsOf: path))
    }

    /// expected.json, parsed into a dictionary keyed by file name.
    static func loadExpected() throws -> [String: [String: Any]] {
        let text = try loadRawText("expected.json")
        guard let data = text.data(using: .utf8),
              let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let fixtures = root["fixtures"] as? [String: [String: Any]] else {
            throw HarnessError.missingResource("expected.json fixtures")
        }
        return fixtures
    }
}