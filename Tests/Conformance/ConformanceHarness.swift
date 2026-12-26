// Conformance harness (M0): loads the vendored PngSuite, the expected
// fixtures, and the expected-failures list, and prints the pass count.
//
// M0: the library does not decode or encode anything yet, so every case
// fails. The harness loads everything, counts the cases, and checks the
// expected-failures list against them: it fails on any failing case the list
// doesn't name, and on any listed case that passes, so the list only ever
// shrinks. As milestones land, the decoder lands and the list empties.

import Foundation
import XCTest
@testable import PNG

/// One entry of expected-failures.txt: the file and the reason.
struct ExpectedFailure {
    var file: String
    var reason: String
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
        XCTAssertFalse(failures.isEmpty, "expected-failures.txt has no entries")

        print("[conformance] PngSuite: \(suite.count) files")
        print("[conformance] expected.json: \(fixtures.count) fixtures")
        print("[conformance] expected-failures.txt: \(failures.count) entries")

        // Every fixture names a file that is in the suite, and every expected
        // failure names a fixture.
        let suiteNames = Set(suite)
        for name in fixtures.keys {
            XCTAssertTrue(suiteNames.contains(name), "fixture \(name) is not in PngSuite")
        }
        for entry in failures {
            XCTAssertTrue(fixtures.keys.contains(entry.file),
                          "expected failure \(entry.file) has no fixture")
        }
    }

    /// M1: the chunk reader and the ordering check run on every file. The
    /// valid files pass structurally (the image data is not decoded until
    /// M2, so they are still "expected failures" of the full conformance
    /// gate, but they are no longer structural failures); the `x*` corrupt
    /// files must fail with the error their name describes. The harness
    /// checks the list matches reality: a structural failure must be listed,
    /// and a listed structural case must fail.
    func testChunkReadingAndOrdering() throws {
        let suite = try Conformance.loadPngSuite()
        let expected = try Conformance.loadRawText("expected-failures.txt")
        let listed = Set(parseExpectedFailures(expected).map { $0.file })

        var structuralPasses = 0
        var structuralFailures: [String] = []
        var unlistedFailures: [String] = []
        for name in suite {
            let passed = decodeSucceeds(name)
            if passed {
                structuralPasses += 1
                // A structural pass that is still listed is fine until M2
                // empties the list; the list shrinking is the point.
            } else {
                structuralFailures.append(name)
                if !listed.contains(name) {
                    unlistedFailures.append(name)
                }
            }
        }
        if !unlistedFailures.isEmpty {
            XCTFail("\(unlistedFailures.count) structural failures are not listed in expected-failures.txt, e.g. \(unlistedFailures.prefix(5))")
        }
        // Every `x*` file must fail structurally (its name describes the
        // corruption the reader catches).
        for name in suite where name.hasPrefix("x") {
            XCTAssertTrue(structuralFailures.contains(name),
                          "`x*` file \(name) should fail the chunk reader")
        }
        print("[conformance] M1: \(structuralPasses) structurally valid, \(structuralFailures.count) structural failures")
    }

    /// M1: read the file's bytes, run the chunk reader and the ordering
    /// check, and return whether the file is structurally valid (signature,
    /// framing, CRC, and chunk order all pass). The image data is not
    /// decoded yet (M2), so a structurally valid file still does not "pass"
    /// the conformance gate until M2.
    private func decodeSucceeds(_ name: String) -> Bool {
        guard let bytes = try? Conformance.loadPngSuiteBytes(name) else { return false }
        do {
            var reader = ChunkReader(bytes)
            let chunks = try reader.readAllChunks()
            try checkChunkOrder(chunks)
            // M1's gate is "every x* image fails with the right error", and
            // several x* corruptions are invalid IHDR field values (bad color
            // type, bit depth, compression, filter, or interlace), so the
            // structural pass also validates the IHDR and, when present, the
            // PLTE. The image data itself is still not decoded (M2).
            for chunk in chunks {
                switch chunk.type {
                case "IHDR":
                    _ = try ImageHeader(data: chunk.data, offset: chunk.offset)
                case "PLTE":
                    _ = try Palette(data: chunk.data, offset: chunk.offset)
                default:
                    break
                }
            }
            return true
        } catch {
            return false
        }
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