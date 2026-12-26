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

    /// M0: the library does not decode yet, so every case fails and every
    /// failure is listed. The harness checks the list matches reality: a
    /// failing case must be listed, and a listed case must fail.
    func testEveryCaseFailsAndIsListed() throws {
        let suite = try Conformance.loadPngSuite()
        let expected = try Conformance.loadRawText("expected-failures.txt")
        let listed = Set(parseExpectedFailures(expected).map { $0.file })

        var failed = 0
        var unlistedFailures: [String] = []
        for name in suite {
            // M0: decoding is not implemented, so every file fails.
            let passed = decodeSucceeds(name)
            if passed {
                // A case that passes must not be listed (the list only
                // shrinks); in M0 nothing passes, so this never fires.
                XCTFail("\(name) passes but is not expected to")
            } else {
                failed += 1
                if !listed.contains(name) {
                    unlistedFailures.append(name)
                }
            }
        }
        // A listed case that passes would be an unexpected pass; in M0 every
        // case fails, so every listed case is accounted for.
        let unlistedListed = listed.subtracting(Set(suite))
        for name in unlistedListed {
            XCTFail("expected-failures.txt lists \(name), which is not in PngSuite")
        }
        if !unlistedFailures.isEmpty {
            XCTFail("\(unlistedFailures.count) failing cases are not listed in expected-failures.txt, e.g. \(unlistedFailures.prefix(5))")
        }
        print("[conformance] M0: \(failed) cases fail, all listed")
        XCTAssertEqual(failed, suite.count, "every case should fail in M0")
    }

    /// M0 placeholder: decoding is not implemented, so this always returns
    /// false. Replaced by the real decoder call as the milestones land.
    private func decodeSucceeds(_ name: String) -> Bool {
        return false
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