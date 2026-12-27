// The re-encoder (ROADMAP M8 step 2): a release-mode executable that decodes
// every valid PngSuite image and writes this library's re-encoding of it (as
// RGBA 8-bit, with and without Adam7, adaptive filters) to a scratch folder,
// so `make-fixtures.py --verify-encoder` can decode each file with pypng and
// record that the pixels match.

import Foundation
import PNG

guard CommandLine.arguments.count >= 3 else {
    FileHandle.standardError.write(Data("usage: png-reencode <pngsuite-dir> <out-dir>\n".utf8))
    exit(2)
}
let suiteDir = CommandLine.arguments[1]
let outDir = CommandLine.arguments[2]

let fm = FileManager.default
guard let names = try? fm.contentsOfDirectory(atPath: suiteDir) else {
    FileHandle.standardError.write(Data("cannot read \(suiteDir)\n".utf8))
    exit(2)
}
try? fm.createDirectory(atPath: outDir, withIntermediateDirectories: true)

var wrote = 0
var skipped = 0
for name in names.sorted() where name.hasSuffix(".png") {
    let path = suiteDir + "/" + name
    guard let data = fm.contents(atPath: path) else { skipped += 1; continue }
    let img: DecodedImage
    do {
        img = try decodePNG([UInt8](data))
    } catch {
        // Corrupt or unsupported: skip (the corrupt files are checked
        // separately, by the harness's corrupt table).
        skipped += 1
        continue
    }
    // Flatten the decoded RGBA into sample bytes.
    var samples = [UInt8]()
    samples.reserveCapacity(img.rgba8.count * img.width * 4)
    for row in img.rgba8 { samples.append(contentsOf: row) }
    let options = EncodeOptions(filter: .minimumSumOfAbsoluteDifferences)
    do {
        // Re-encode without Adam7.
        let plain = try encodePNG(samples: samples, width: img.width, height: img.height,
                                  colorType: 6, bitDepth: 8, interlace: 0,
                                  palette: nil, ancillary: [], options: options)
        try fm.createDirectory(atPath: outDir + "/plain", withIntermediateDirectories: true)
        try Data(plain).write(to: URL(fileURLWithPath: outDir + "/plain/" + name))
        // Re-encode with Adam7 (only when the image is big enough for the
        // passes to be meaningful; a tiny image's Adam7 passes would be empty).
        if img.width >= 8 && img.height >= 8 {
            let interlaced = try encodePNG(samples: samples, width: img.width, height: img.height,
                                           colorType: 6, bitDepth: 8, interlace: 1,
                                           palette: nil, ancillary: [], options: options)
            try fm.createDirectory(atPath: outDir + "/adam7", withIntermediateDirectories: true)
            try Data(interlaced).write(to: URL(fileURLWithPath: outDir + "/adam7/" + name))
        }
        wrote += 1
    } catch {
        FileHandle.standardError.write(Data("failed to re-encode \(name): \(error)\n".utf8))
        exit(1)
    }
}
print("re-encoded \(wrote) images, skipped \(skipped)")