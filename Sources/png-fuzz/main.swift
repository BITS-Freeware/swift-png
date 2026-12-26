// The fuzz driver (ROADMAP M6): decode one PNG file and report whether it
// succeeded, failed cleanly, or crashed. The fuzz harness (scripts/fuzz.py)
// runs this over a corpus of mutated files; a crash or a hang is a failure.

import Foundation
import PNG

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: png-fuzz <file>\n".utf8))
    exit(2)
}
let path = CommandLine.arguments[1]
guard let data = FileManager.default.contents(atPath: path) else {
    FileHandle.standardError.write(Data("cannot read \(path)\n".utf8))
    exit(2)
}
do {
    _ = try decodePNG([UInt8](data))
    exit(0)  // decoded cleanly
} catch is PNGError {
    exit(0)  // a clean PNG error is not a crash
} catch {
    exit(0)  // a Deflate error is not a crash
}