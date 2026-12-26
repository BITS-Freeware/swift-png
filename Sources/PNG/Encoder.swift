/// PNG encoding (M4): every color type and bit depth, with or without Adam7,
/// filter choice per row, and the zlib level passed to swift-deflate.
///
/// The encoder writes chunks in the specification's order (§11.3.2: IHDR,
/// then the palette and colour chunks, then IDAT, then IEND), splits IDAT at a
/// chosen size, and writes every ancillary chunk back unchanged. The output is
/// deterministic: the same input and options always give the same bytes.
///
/// The specification's text is under the W3C Document License and is never
/// copied here; the rules are written in this library's own words and cited by
/// section.

import Foundation
import Deflate

/// The filter strategy for each scanline (§9.2): none, a fixed filter, or the
/// minimum-sum-of-absolute-differences heuristic (§10.1).
public enum FilterStrategy: Sendable, Hashable {
    /// Always use the None filter (§9.2).
    case none
    /// Use one fixed filter for every row (§9.2).
    case fixed(PNGFilter)
    /// Choose the filter whose sum of absolute differences is smallest (§10.1).
    case minimumSumOfAbsoluteDifferences
}

/// The encoder's options.
public struct EncodeOptions: Sendable {
    /// The filter strategy (§9.2, §10.1).
    public var filter: FilterStrategy
    /// The zlib compression level passed to swift-deflate (0...9).
    public var zlibLevel: Int32
    /// The size, in bytes, at which the IDAT stream is split (§11.2).
    public var idatChunkSize: Int

    public init(filter: FilterStrategy = .minimumSumOfAbsoluteDifferences,
                zlibLevel: Int32 = 6,
                idatChunkSize: Int = 8192) {
        self.filter = filter
        self.zlibLevel = zlibLevel
        self.idatChunkSize = idatChunkSize
    }
}

/// Encode an image's samples to PNG bytes. `samples` are the image's sample
/// bytes (one byte per sample for depths 1/2/4/8, two for 16), `width` and
/// `height` the image's size, `colorType` and `bitDepth` the IHDR values, and
/// `interlace` the interlace method. `palette` is the PLTE for indexed images.
/// `ancillary` are the ancillary chunks to write back unchanged, in order.
public func encodePNG(samples: [UInt8], width: Int, height: Int,
                      colorType: UInt8, bitDepth: UInt8, interlace: UInt8,
                      palette: [Palette.Entry]?, ancillary: [AncillaryChunk],
                      options: EncodeOptions) throws -> [UInt8] {
    guard width > 0, height > 0 else { throw PNGError.badIHDRField(field: "width/height", value: 0, offset: 0) }
    guard interlace == 0 || interlace == 1 else { throw PNGError.badIHDRField(field: "interlace", value: Int(interlace), offset: 0) }

    // The bytes per sample and the samples per pixel.
    let bytesPerSample = bitDepth >= 16 ? 2 : 1
    let samplesPerPixel = samplesPerPixel(colorType: colorType)
    guard !samples.isEmpty else { throw PNGError(rule: "the image has no sample data", offset: nil, section: "11.2") }

    // Build the scanlines: each row is prefixed with its filter byte.
    let filtered = try buildFilteredRows(samples: samples, width: width, height: height,
                                         colorType: colorType, bitDepth: bitDepth,
                                         interlace: interlace, options: options)

    // Compress the filtered data with the chosen zlib level.
    let compressed = try Deflate.deflate(filtered, level: Int(options.zlibLevel), wrapper: .zlib)

    // Assemble the file: signature, IHDR, PLTE (indexed), the ancillary
    // chunks, IDAT (split), IEND — in the specification's order (§11.3.2).
    var out = [UInt8]()
    out.append(contentsOf: pngSignature)
    appendChunk(&out, type: "IHDR", data: ihdrData(width: width, height: height,
                                                   colorType: colorType, bitDepth: bitDepth,
                                                   interlace: interlace))
    if colorType == 3 {
        guard let palette else { throw PNGError.badPLTE(rule: "the indexed image has no PLTE", offset: 0) }
        appendChunk(&out, type: "PLTE", data: paletteData(palette))
    }
    // The ancillary chunks, in the order they were given.
    for chunk in ancillary {
        appendChunk(&out, type: chunk.type, data: chunk.data)
    }
    // IDAT, split at the chosen size (§11.2).
    var offset = 0
    while offset < compressed.count {
        let end = min(offset + options.idatChunkSize, compressed.count)
        appendChunk(&out, type: "IDAT", data: Array(compressed[offset..<end]))
        offset = end
    }
    appendChunk(&out, type: "IEND", data: [])
    return out
}

/// Append one chunk: length, type, data, CRC (§4.1).
func appendChunk(_ out: inout [UInt8], type: String, data: [UInt8]) {
    var length = UInt32(data.count)
    out.append(UInt8((length >> 24) & 0xFF)); out.append(UInt8((length >> 16) & 0xFF))
    out.append(UInt8((length >> 8) & 0xFF)); out.append(UInt8(length & 0xFF))
    out.append(contentsOf: Array(type.utf8))
    out.append(contentsOf: data)
    let crc = chunkCRC(type: type, data: data)
    out.append(UInt8((crc >> 24) & 0xFF)); out.append(UInt8((crc >> 16) & 0xFF))
    out.append(UInt8((crc >> 8) & 0xFF)); out.append(UInt8(crc & 0xFF))
}

/// The IHDR data (§11.3.1): width, height, bit depth, color type, compression,
/// filter, and interlace.
func ihdrData(width: Int, height: Int, colorType: UInt8, bitDepth: UInt8, interlace: UInt8) -> [UInt8] {
    var data = [UInt8]()
    for shift in [24, 16, 8, 0] {
        data.append(UInt8((UInt32(width) >> UInt32(shift)) & 0xFF))
    }
    for shift in [24, 16, 8, 0] {
        data.append(UInt8((UInt32(height) >> UInt32(shift)) & 0xFF))
    }
    data.append(bitDepth)
    data.append(colorType)
    data.append(0)  // compression method
    data.append(0)  // filter method
    data.append(interlace)
    return data
}

/// The PLTE data (§11.3.3): the palette entries as RGB triples.
func paletteData(_ palette: [Palette.Entry]) -> [UInt8] {
    var data = [UInt8]()
    for entry in palette {
        data.append(entry.r)
        data.append(entry.g)
        data.append(entry.b)
    }
    return data
}

/// Build the filtered scanlines: each row is prefixed with its filter byte,
/// chosen by the strategy (§9.2, §10.1). For Adam7, each pass's rows are
/// filtered separately (§11.3).
func buildFilteredRows(samples: [UInt8], width: Int, height: Int,
                       colorType: UInt8, bitDepth: UInt8, interlace: UInt8,
                       options: EncodeOptions) throws -> [UInt8] {
    let bpp = bytesPerPixel(colorType: colorType, bitDepth: bitDepth)
    guard bpp > 0 else { throw PNGError.badIHDRField(field: "colorType", value: Int(colorType), offset: 0) }

    var out = [UInt8]()
    let passes = interlacePasses(interlace: interlace, width: width, height: height)
    for pass in passes {
        if pass.columnCount == 0 || pass.rowCount == 0 { continue }
        let stride = pass.columnCount * bpp
        var previous = [UInt8](repeating: 0, count: stride)
        for y in 0..<pass.rowCount {
            // Gather this pass's row from the sample data: the pass's pixel
            // (x, y) is the image's sample (xStart + x*xStep, yStart + y*yStep).
            var row = [UInt8]()
            row.reserveCapacity(stride)
            for x in 0..<pass.columnCount {
                let srcX = pass.xStart + x * pass.xStep
                let srcY = pass.yStart + y * pass.yStep
                let srcStart = (srcY * width + srcX) * bpp
                for b in 0..<bpp {
                    row.append(srcStart + b < samples.count ? samples[srcStart + b] : 0)
                }
            }
            let filter = chooseFilter(row: row, previous: previous, bpp: bpp, strategy: options.filter)
            out.append(filter.rawValue)
            out.append(contentsOf: applyFilter(filter, row: row, previous: previous, bpp: bpp))
            previous = row
        }
    }
    return out
}

/// Choose the filter for a row by the strategy (§9.2, §10.1).
func chooseFilter(row: [UInt8], previous: [UInt8], bpp: Int, strategy: FilterStrategy) -> PNGFilter {
    switch strategy {
    case .none:
        return .none
    case let .fixed(f):
        return f
    case .minimumSumOfAbsoluteDifferences:
        // The filter whose sum of absolute differences is smallest (§10.1).
        var best: PNGFilter = .none
        var bestSum = Int.max
        for filter in [PNGFilter.none, .sub, .up, .average, .paeth] {
            let filtered = applyFilter(filter, row: row, previous: previous, bpp: bpp)
            let sum = filtered.reduce(0) { $0 + Int($1) }
            if sum < bestSum {
                bestSum = sum
                best = filter
            }
        }
        return best
    }
}