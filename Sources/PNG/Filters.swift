/// The PNG filter reconstruction (§9.2) and the row unfiltering of the five
/// filter types — M2.
///
/// Each scanline of a PNG image is prefixed by a filter-type byte and then
/// stored as filtered bytes: the difference between each byte and the byte
/// at the same position in the pixel before it (horizontal, Sub), the byte
/// one position up (Up), or the byte up-and-left (Average or Paeth). The
/// reconstruction walks the row left to right, undoing the filter.
///
/// The specification's text is under the W3C Document License and is never
/// copied here; the rules are written in this library's own words and cited
/// by section.

/// The five filter types (§9.2): None, Sub, Up, Average, Paeth.
public enum PNGFilter: UInt8, Sendable, CaseIterable {
    case none = 0
    case sub = 1
    case up = 2
    case average = 3
    case paeth = 4
}

/// Reconstruct one filtered scanline (§9.2).
///
/// - Parameters:
///   - filter: the filter type byte that prefixes the row.
///   - filtered: the row's bytes after the filter byte, length
///     `bpp * width` where `bpp` is the bytes-per-pixel of the color type at
///     the image's bit depth.
///   - previous: the previous reconstructed row, or nil for the first row.
///   - bpp: the bytes per complete pixel (the filter unit is one byte, but
///     Sub and Paeth work per byte, so bpp is only needed for Average and
///     Paeth's "a" neighbour).
/// - Returns: the reconstructed row.
///
/// Apply `filter` to one row (§9.2): produce the filtered bytes from the
/// original `row`, the row above `previous` (nil for the first row), and
/// `bpp`. This is the forward direction of `unfilterRow`, used by the encoder.
public func applyFilter(_ filter: PNGFilter, row: [UInt8], previous: [UInt8], bpp: Int) -> [UInt8] {
    let count = row.count
    var out = [UInt8](repeating: 0, count: count)
    switch filter {
    case .none:
        for i in 0..<count { out[i] = row[i] }
    case .sub:
        for i in 0..<count {
            let left = i >= bpp ? Int(row[i - bpp]) : 0
            out[i] = UInt8(bitPattern: Int8(truncatingIfNeeded: Int(row[i]) - left))
        }
    case .up:
        for i in 0..<count {
            let up = i < previous.count ? Int(previous[i]) : 0
            out[i] = UInt8(bitPattern: Int8(truncatingIfNeeded: Int(row[i]) - up))
        }
    case .average:
        for i in 0..<count {
            let left = i >= bpp ? Int(row[i - bpp]) : 0
            let up = i < previous.count ? Int(previous[i]) : 0
            out[i] = UInt8(bitPattern: Int8(truncatingIfNeeded: Int(row[i]) - (left + up) / 2))
        }
    case .paeth:
        for i in 0..<count {
            let a = i >= bpp ? Int(row[i - bpp]) : 0
            let b = i < previous.count ? Int(previous[i]) : 0
            let c = (i >= bpp && i < previous.count) ? Int(previous[i - bpp]) : 0
            out[i] = UInt8(bitPattern: Int8(truncatingIfNeeded: Int(row[i]) - paethPredictor(a: a, b: b, c: c)))
        }
    }
    return out
}

/// The reconstruction is per byte: for Sub and Paeth the neighbour is the
/// byte `bpp` positions back in the current row (the pixel to the left); for
/// Average it is the mean of the left and up bytes. The first row has no up
/// neighbour, so Up and Average treat it as zero and Paeth's "b" and "c" are
/// zero there.
public func unfilterRow(filter: PNGFilter,
                        filtered: [UInt8],
                        previous: [UInt8]?,
                        bpp: Int) -> [UInt8] {
    let count = filtered.count
    var out = [UInt8](repeating: 0, count: count)
    switch filter {
    case .none:
        for i in 0..<count { out[i] = filtered[i] }
    case .sub:
        for i in 0..<count {
            let left = i >= bpp ? Int(out[i - bpp]) : 0
            out[i] = filtered[i] &+ UInt8(bitPattern: Int8(truncatingIfNeeded: left))
        }
    case .up:
        for i in 0..<count {
            let up = previous != nil && i < previous!.count ? Int(previous![i]) : 0
            out[i] = filtered[i] &+ UInt8(bitPattern: Int8(truncatingIfNeeded: up))
        }
    case .average:
        for i in 0..<count {
            let left = i >= bpp ? Int(out[i - bpp]) : 0
            let up = previous != nil && i < previous!.count ? Int(previous![i]) : 0
            let avg = (left + up) / 2
            out[i] = filtered[i] &+ UInt8(bitPattern: Int8(truncatingIfNeeded: avg))
        }
    case .paeth:
        for i in 0..<count {
            let a = i >= bpp ? Int(out[i - bpp]) : 0
            let b = previous != nil && i < previous!.count ? Int(previous![i]) : 0
            let c = previous != nil && i >= bpp && i - bpp < previous!.count
                ? Int(previous![i - bpp]) : 0
            out[i] = filtered[i] &+ UInt8(bitPattern: Int8(truncatingIfNeeded: paethPredictor(a: a, b: b, c: c)))
        }
    }
    return out
}

/// The Paeth predictor (§9.2, A.2): choose whichever of a, b, c is closest
/// to a + b - c; ties go to a, then b.
public func paethPredictor(a: Int, b: Int, c: Int) -> Int {
    let p = a + b - c
    let pa = abs(p - a)
    let pb = abs(p - b)
    let pc = abs(p - c)
    if pa <= pb && pa <= pc { return a }
    if pb <= pc { return b }
    return c
}

/// The bytes per pixel of a color type at a bit depth, for the filter unit
/// (§9.2: the filter works per byte, but Average and Paeth need the pixel
/// stride). Sub-byte depths (1, 2, 4) have a bpp of 1 byte for the filter's
/// purposes because the samples are packed; the reconstruction is still per
/// byte.
public func bytesPerPixel(colorType: UInt8, bitDepth: UInt8) -> Int {
    let samples: Int
    switch colorType {
    case 0: samples = 1              // greyscale
    case 2: samples = 3              // truecolour
    case 3: samples = 1              // indexed (one palette index per pixel)
    case 4: samples = 2              // greyscale+alpha
    case 6: samples = 4              // truecolour+alpha
    default: samples = 1
    }
    // The filter unit is a byte; for sub-byte depths the samples are packed
    // into bytes, so the byte stride is 1 (the reconstruction is per byte).
    if bitDepth < 8 { return 1 }
    let bits = Int(samples) * Int(bitDepth)
    return (bits + 7) / 8
}