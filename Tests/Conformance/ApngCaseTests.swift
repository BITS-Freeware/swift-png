// M8 step 3: the APNG conformance cases (decision 0002). Each case is an APNG
// file plus the expected canvas after every frame, worked out independently of
// this library by scripts/make-apng-cases.py. compositeAPNG must match every
// canvas; the error cases must fail to decode.

import XCTest
@testable import PNG

final class ApngCaseTests: XCTestCase {
    /// Load the committed apng-cases.json.
    private func loadCases() throws -> [String: [String: Any]] {
        let text = try Conformance.loadRawText("apng-cases.json")
        guard let data = text.data(using: .utf8),
              let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cases = root["cases"] as? [String: [String: Any]] else {
            throw Conformance.HarnessError.missingResource("apng-cases.json cases")
        }
        return cases
    }

    /// The bytes of one APNG case file.
    private func loadCaseBytes(_ name: String) throws -> [UInt8] {
        guard let resourceURL = Bundle.module.resourceURL else {
            throw Conformance.HarnessError.missingResource("bundle resource URL")
        }
        let path = resourceURL.appendingPathComponent("ApngCases").appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: path.path) else {
            throw Conformance.HarnessError.missingResource(name)
        }
        return [UInt8](try Data(contentsOf: path))
    }

    /// The valid cases: compositeAPNG's canvases must match the recorded
    /// SHA-256 of the 8-bit RGBA canvas after every frame.
    func testCompositeCanvases() throws {
        let cases = try loadCases()
        var checked = 0
        for (name, entry) in cases {
            guard entry["error"] == nil,
                  let file = entry["file"] as? String,
                  let hashes = entry["canvases_sha256"] as? [String],
                  let cw = entry["canvas_width"] as? Int,
                  let chh = entry["canvas_height"] as? Int else {
                continue  // error cases are checked in testErrorCases
            }
            let bytes = try loadCaseBytes(file)
            let anim = try decodeAPNG(bytes)
            let canvases = compositeAPNG(anim)
            // compositeAPNG returns the default canvas first, then one canvas
            // per frame; the canvas after frame i is canvases[i + 1].
            XCTAssertEqual(canvases.count, hashes.count + 1,
                           "\(name): \(canvases.count) canvases, want \(hashes.count) + the default")
            for (i, hash) in hashes.enumerated() {
                let canvas = canvases[i + 1]
                // The script records the SHA-256 of the plain 8-bit RGBA
                // canvas (decision 0002), so hash it the same way here.
                let digest = sha256Hex(canvas.rgba8.flatMap { $0 })
                XCTAssertEqual(digest, hash, "\(name): canvas after frame \(i) mismatch")
                XCTAssertEqual(canvas.width, cw)
                XCTAssertEqual(canvas.height, chh)
            }
            checked += 1
        }
        print("[conformance] M8 APNG: \(checked) composite cases match the recorded canvases")
        XCTAssertGreaterThanOrEqual(checked, 5, "the composite cases must all be checked")
    }

    /// The error cases: each must fail to decode.
    func testErrorCases() throws {
        let cases = try loadCases()
        var checked = 0
        for (name, entry) in cases {
            guard let file = entry["file"] as? String,
                  entry["error"] != nil else { continue }
            let bytes = try loadCaseBytes(file)
            XCTAssertThrowsError(try decodeAPNG(bytes), "\(name): must fail to decode")
            checked += 1
        }
        print("[conformance] M8 APNG: \(checked) error cases fail to decode")
        XCTAssertGreaterThanOrEqual(checked, 3, "the error cases must all be checked")
    }
}