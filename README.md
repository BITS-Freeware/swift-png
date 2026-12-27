# swift-png

PNG and APNG for Swift, the same on every platform: decoding and encoding every color type, bit depth, and interlace method exactly as the W3C PNG Specification (Third Edition) defines them, held to PngSuite. Built on swift-deflate, with no other dependencies. Works on macOS, iOS, and Linux.

Status: 0.1.2. See `ROADMAP.md` and `STATUS.md`. License: MIT.

## Install

Add the package to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/BITS-Freeware/swift-png.git", from: "0.1.2"),
]
```

and add `"PNG"` to your target's dependencies.

## API guide

### Decoding

`decodePNG` takes a PNG file's bytes and returns a `DecodedImage` with the geometry, the color type and bit depth, and the pixels expanded to 8-bit RGBA (one `[UInt8]` row per image row, `width * 4` bytes each):

```swift
import PNG

let data = try Data(contentsOf: url)
let image = try decodePNG([UInt8](data))
print(image.width, image.height, image.colorType, image.bitDepth)
// The pixels: image.rgba8[y][x * 4 ... x * 4 + 3] is the RGBA of pixel (x, y).
```

Malformed input always throws a `PNGError` with the byte offset and the rule it breaks — never a crash or a hang. The configurable `Limits` (width, height, total pixels, chunk count, chunk data length, decompressed bytes) bound the work a single file does:

```swift
let image = try decodePNG([UInt8](data), limits: Limits(maxPixels: 100_000_000))
```

### Encoding

`encodePNG` takes sample bytes and the IHDR geometry and returns PNG bytes. The filter strategy is none, a fixed filter, or the minimum-sum-of-absolute-differences heuristic; the zlib level is passed to swift-deflate; the output is deterministic — the same input and options always give the same bytes:

```swift
let options = EncodeOptions(filter: .minimumSumOfAbsoluteDifferences, zlibLevel: 6)
let png = try encodePNG(samples: samples, width: w, height: h,
                        colorType: 6, bitDepth: 8, interlace: 0,
                        palette: nil, ancillary: [], options: options)
```

Every color type (greyscale, truecolour, indexed, greyscale+alpha, truecolour+alpha) and bit depth (1, 2, 4, 8, 16), with or without Adam7 interlacing, round-trips through the encoder and the decoder.

### APNG

`decodeAPNG` decodes an APNG animation into its activation control, its default image, and its frames; `compositeAPNG` composites the frames onto a canvas by their dispose and blend operations (with straight alpha) and returns the fully composited canvases:

```swift
let anim = try decodeAPNG([UInt8](data))
let canvases = compositeAPNG(anim)   // one canvas per frame
```

`encodeAPNG` writes an animation back deterministically.

### Errors

Every failure is a `PNGError` carrying the rule it breaks, the byte offset, and the specification section, so a caller can tell a malformed file from a limit the configuration sets:

```swift
do {
    _ = try decodePNG([UInt8](data))
} catch let error as PNGError {
    print(error)  // "PNG error at byte 41 (§11.2): ..."
}
```