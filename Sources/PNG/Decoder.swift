/// The image decoder (M2): the IDAT stream through swift-deflate, the row
/// reconstruction, the sample unpacking for every bit depth, the Adam7
/// deinterlacing, and the expansion to 8-bit or 16-bit RGBA.
///
/// The specification's text is under the W3C Document License and is never
/// copied here; the rules are written in this library's own words and cited
/// by section.

import Foundation
import Deflate

/// A decoded image: its geometry, its color type and bit depth, and its
/// pixels expanded to 8-bit or 16-bit RGBA (the ROADMAP's "helper that
/// expands any image to 8-bit or 16-bit RGBA").
public struct DecodedImage: Sendable {
    public let width: Int
    public let height: Int
    public let colorType: UInt8
    public let bitDepth: UInt8
    public let interlace: UInt8
    /// The pixels as 8-bit RGBA rows, width*4 bytes per row, height rows.
    /// (16-bit images are downscaled to 8-bit here; the 16-bit path is
    /// `decodedImage16`.)
    public let rgba8: [[UInt8]]
    /// The ancillary chunks, in file order, parsed and validated (M3). Each
    /// carries its raw bytes and, when the library knows the type, its parsed
    /// value; unknown ancillary chunks carry their raw bytes with a nil parsed
    /// value.
    public let ancillaryChunks: [AncillaryChunk]

    public init(width: Int, height: Int, colorType: UInt8, bitDepth: UInt8,
                interlace: UInt8, rgba8: [[UInt8]],
                ancillaryChunks: [AncillaryChunk] = []) {
        self.width = width
        self.height = height
        self.colorType = colorType
        self.bitDepth = bitDepth
        self.interlace = interlace
        self.rgba8 = rgba8
        self.ancillaryChunks = ancillaryChunks
    }
}

/// Decode a PNG file's bytes into a `DecodedImage`. Throws `PNGError` for
/// malformed input and `DeflateError` for a corrupt zlib stream.
public func decodePNG(_ bytes: [UInt8], limits: Limits = .default) throws -> DecodedImage {
    // M1: the chunk reader and the ordering check.
    var reader = ChunkReader(bytes, limits: limits)
    let chunks = try reader.readAllChunks()
    try checkChunkOrder(chunks)

    // The IHDR.
    guard let ihdrChunk = chunks.first(where: { $0.type == "IHDR" }) else {
        throw PNGError.missingIHDR(offset: nil)
    }
    let header = try ImageHeader(data: ihdrChunk.data, offset: ihdrChunk.offset)

    // The geometry limits (ROADMAP M6: a 2^31 x 2^31 header must fail within
    // the configured limit, on top of the specification's own bound).
    guard Int(header.width) <= limits.maxWidth else {
        throw PNGError.limitExceeded(limit: "width", value: Int(header.width), offset: ihdrChunk.offset)
    }
    guard Int(header.height) <= limits.maxHeight else {
        throw PNGError.limitExceeded(limit: "height", value: Int(header.height), offset: ihdrChunk.offset)
    }
    guard Int(header.width) * Int(header.height) <= limits.maxPixels else {
        throw PNGError.limitExceeded(limit: "pixels", value: Int(header.width) * Int(header.height), offset: ihdrChunk.offset)
    }

    // M3: the ancillary chunks — parsed, validated for ordering and
    // uniqueness, and kept. Unknown ancillary chunks are kept as raw bytes;
    // unknown critical chunks are an error (checkChunkOrder rejects them).
    let ancillary = try parseAndValidateAncillary(chunks, header: header)

    // The PLTE, when the color type is indexed.
    var palette: [Palette.Entry]? = nil
    if header.colorType == 3 {
        guard let plte = chunks.first(where: { $0.type == "PLTE" }) else {
            throw PNGError.badPLTE(rule: "indexed colour without a PLTE", offset: ihdrChunk.offset)
        }
        palette = try Palette(data: plte.data, offset: plte.offset).entries
    }

    // The tRNS, when present (§11.3.2.2, §4.1.2.5): the alpha for each
    // palette index, or the greyscale/truecolour transparent colour. M2
    // parses it; the transparency is applied in the RGBA expansion.
    var trns: [UInt8]? = nil
    if let trnsChunk = chunks.first(where: { $0.type == "tRNS" }) {
        trns = trnsChunk.data
    }

    // The IDAT stream: concatenate every IDAT's data (§11.1), then inflate
    // the zlib stream through swift-deflate. The decompressed size limit
    // (ROADMAP M6: a zlib bomb must fail) is checked after inflation.
    let idatData = chunks.filter { $0.type == "IDAT" }.flatMap { $0.data }
    let raw = try Deflate.inflate(idatData, wrapper: .zlib)
    guard raw.count <= limits.maxDecompressedBytes else {
        throw PNGError.limitExceeded(limit: "decompressed bytes", value: raw.count, offset: nil)
    }

    // The scanlines: each row is a filter byte plus the filtered samples.
    let bpp = bytesPerPixel(colorType: header.colorType, bitDepth: header.bitDepth)
    let sppCount = samplesPerPixel(colorType: header.colorType)
    let rowBytes = rowByteCount(width: Int(header.width), colorType: header.colorType,
                                bitDepth: header.bitDepth)

    // Deinterlace: Adam7 splits the image into seven passes (§11.3). For
    // non-interlaced images there is one pass covering every row.
    let passes = interlacePassesWithRowBytes(interlace: header.interlaceMethod,
                                             width: Int(header.width), height: Int(header.height),
                                             colorType: header.colorType, bitDepth: header.bitDepth)

    // The reconstructed rows, indexed by (pass, row within pass). Each
    // Adam7 pass's scanline is narrower than a full-width one: its data is
    // `pass.rowByteCount` bytes after the filter byte, so the reconstruction
    // reads that many bytes per row, not the full-width rowBytes.
    var reconstructed: [[UInt8]] = []
    reconstructed.reserveCapacity(raw.count / 2)
    var offset = 0
    for pass in passes {
        var previous: [UInt8]? = nil
        for _ in 0..<pass.rowCount {
            guard offset + 1 + pass.rowByteCount <= raw.count else {
                throw PNGError.truncatedChunk(offset: offset)
            }
            let filterValue = raw[offset]
            guard let filter = PNGFilter(rawValue: filterValue) else {
                throw PNGError.badIHDRField(field: "filter type", value: Int(filterValue), offset: offset)
            }
            offset += 1
            let filtered = Array(raw[offset..<(offset + pass.rowByteCount)])
            offset += pass.rowByteCount
            let row = unfilterRow(filter: filter, filtered: filtered, previous: previous, bpp: bpp)
            reconstructed.append(row)
            previous = row
        }
    }

    // Place the reconstructed rows into the full image, undoing Adam7.
    // Each pass's row holds `columnCount` pixels; pixel i of the pass lands
    // at (xStart + i*xStep, yStart + row*yStep). The samples are sub-byte at
    // depths 1, 2, and 4, so a pixel does not align to a byte boundary: the
    // grid stores, per image row, the packed sample bytes, and each pass
    // pixel's samples are written bit by bit at their position. The grid is
    // sized in bytes for the full-width row at the image's bit depth.
    let bitsPerPixel = samplesPerPixel(colorType: header.colorType) * Int(header.bitDepth)
    let fullRowBytes = (Int(header.width) * bitsPerPixel + 7) / 8
    var grid = [[UInt8]](repeating: [UInt8](repeating: 0, count: fullRowBytes), count: Int(header.height))
    var ri = 0
    for pass in passes {
        for rowInPass in 0..<pass.rowCount {
            let row = reconstructed[ri]
            ri += 1
            for colInPass in 0..<pass.columnCount {
                let y = pass.yStart + rowInPass * pass.yStep
                let x = pass.xStart + colInPass * pass.xStep
                guard y < Int(header.height), x < Int(header.width) else { continue }
                // The pass pixel's samples start at bit `colInPass * bitsPerPixel`
                // of the pass row and run for `bitsPerPixel` bits.
                let srcBit = colInPass * bitsPerPixel
                let dstBit = x * bitsPerPixel
                writeBits(of: row, srcBit: srcBit, count: bitsPerPixel,
                          into: &grid[y], dstBit: dstBit)
            }
        }
    }

    // Expand to 8-bit RGBA.
    let rgba8 = try expandToRGBA8(grid: grid, header: header, palette: palette, trns: trns)
    return DecodedImage(width: Int(header.width), height: Int(header.height),
                        colorType: header.colorType, bitDepth: header.bitDepth,
                        interlace: header.interlaceMethod, rgba8: rgba8,
                        ancillaryChunks: ancillary)
}

/// The ancillary chunk types the specification defines (§11.3 and §11.5), and
/// the critical chunk types (§4.5.3): a chunk whose first type byte is
/// uppercase is critical, lowercase is ancillary.
let knownCriticalChunks: Set<String> = ["IHDR", "PLTE", "IDAT", "IEND"]

/// Parse the ancillary chunks and validate their ordering and uniqueness
/// rules (M3). Returns them in file order. Throws `PNGError` for a duplicate
/// of a unique chunk or an ordering violation; unknown ancillary chunks are
/// kept with a nil parsed value, and unknown critical chunks are rejected by
/// `checkChunkOrder` before this runs.
func parseAndValidateAncillary(_ chunks: [PNGChunk], header: ImageHeader) throws -> [AncillaryChunk] {
    // The chunks that may appear at most once (§11.3.2: each of these is
    // unique in a valid file).
    let uniqueChunks: Set<String> = [
        "bKGD", "cHRM", "cICP", "gAMA", "hIST", "iCCP", "mDCv", "cLLi",
        "pHYs", "sBIT", "sRGB", "tRNS", "acTL", "fcTL",
    ]
    // The chunks that must precede the first IDAT (§11.3.2: the palette and
    // colour chunks come before the image data). The text chunks (tEXt, iTXt,
    // zTXt), eXIf, and the newer cICP/mDCv/cLLi may appear anywhere after the
    // IHDR, so they are not restricted here.
    let beforeIDAT: Set<String> = [
        "bKGD", "cHRM", "gAMA", "hIST", "iCCP", "pHYs", "sBIT", "sPLT", "sRGB", "tIME",
    ]
    var seen = Set<String>()
    var idatSeen = false
    var result: [AncillaryChunk] = []
    for chunk in chunks {
        // Critical chunks are handled by checkChunkOrder; skip them here.
        if knownCriticalChunks.contains(chunk.type) {
            if chunk.type == "IDAT" { idatSeen = true }
            continue
        }
        // tRNS is critical-adjacent (it is ancillary but special); handle it
        // as an ancillary chunk that must be unique and precede IDAT.
        if chunk.type == "tRNS" {
            guard !seen.contains("tRNS") else {
                throw PNGError.chunkOrder(rule: "tRNS appears more than once", offset: chunk.offset)
            }
            guard !idatSeen else {
                throw PNGError.chunkOrder(rule: "tRNS follows IDAT", offset: chunk.offset)
            }
            seen.insert("tRNS")
            result.append(AncillaryChunk(type: "tRNS", data: chunk.data,
                                         parsed: nil, offset: chunk.offset))
            continue
        }
        // Unknown critical chunks are an error (§5.6); checkChunkOrder already
        // rejected them, but guard here too.
        if isCriticalChunkType(chunk.type) {
            throw PNGError.unknownCriticalChunk(type: chunk.type, offset: chunk.offset)
        }
        // Uniqueness.
        if uniqueChunks.contains(chunk.type) {
            guard !seen.contains(chunk.type) else {
                throw PNGError.chunkOrder(rule: "\(chunk.type) appears more than once", offset: chunk.offset)
            }
            seen.insert(chunk.type)
        }
        // Ordering: the colour and text chunks precede the first IDAT.
        if beforeIDAT.contains(chunk.type) {
            guard !idatSeen else {
                throw PNGError.chunkOrder(rule: "\(chunk.type) follows IDAT", offset: chunk.offset)
            }
        }
        let parsed = parseAncillaryChunk(chunk.type, data: chunk.data,
                                         colorType: header.colorType, bitDepth: header.bitDepth)
        result.append(AncillaryChunk(type: chunk.type, data: chunk.data,
                                     parsed: parsed, offset: chunk.offset))
    }
    return result
}

/// The number of samples per pixel of a color type (§11.2.2).
func samplesPerPixel(colorType: UInt8) -> Int {
    switch colorType {
    case 0: return 1
    case 2: return 3
    case 3: return 1
    case 4: return 2
    case 6: return 4
    default: return 1
    }
}

/// Copy `count` bits starting at bit `srcBit` of `source` (big-endian bit
/// order within each byte, the PNG sample order) into `dest` at bit `dstBit`,
/// leaving the other bits of `dest` untouched. Used to place an Adam7 pass
/// pixel, whose samples may straddle byte boundaries, into the full-width
/// packed row.
func writeBits(of source: [UInt8], srcBit: Int, count: Int,
               into dest: inout [UInt8], dstBit: Int) {
    for b in 0..<count {
        let sb = srcBit + b
        let db = dstBit + b
        let srcByte = sb / 8
        guard srcByte < source.count else { return }
        let srcBitInByte = 7 - (sb % 8)  // PNG samples are big-endian in the byte
        let bit = (source[srcByte] >> UInt8(srcBitInByte)) & 1
        let dstByte = db / 8
        guard dstByte < dest.count else { return }
        let dstBitInByte = 7 - (db % 8)
        if bit == 1 {
            dest[dstByte] |= UInt8(1) << UInt8(dstBitInByte)
        } else {
            dest[dstByte] &= ~(UInt8(1) << UInt8(dstBitInByte))
        }
    }
}

/// The number of bytes of filtered samples in one scanline (§9.2: the
/// filter byte is separate; this is the data after it).
func rowByteCount(width: Int, colorType: UInt8, bitDepth: UInt8) -> Int {
    let spp = samplesPerPixel(colorType: colorType)
    let bits = width * spp * Int(bitDepth)
    return (bits + 7) / 8
}

/// One Adam7 pass (§11.3): the starting sample, the step, and the number of
/// rows and columns.
struct InterlacePass {
    let xStart: Int
    let yStart: Int
    let xStep: Int
    let yStep: Int
    let rowCount: Int
    let columnCount: Int

    /// The number of bytes of filtered samples in one scanline of this pass
    /// (§9.2, §11.3): the pass's columns each hold one pixel, so the row is
    /// `columnCount` pixels wide. `rowByteCount` is computed by the caller
    /// from the image's color type and bit depth and stored here so the
    /// reconstruction and the placement agree.
    var rowByteCount: Int = 0
}

/// The Adam7 passes of an image (§11.3): seven passes with the starting
/// coordinates and steps the specification fixes, each with the number of
/// rows and columns it covers for this image's geometry.
func interlacePasses(interlace: UInt8, width: Int, height: Int) -> [InterlacePass] {
    guard interlace == 1 else {
        // Non-interlaced: one pass covering every row.
        return [InterlacePass(xStart: 0, yStart: 0, xStep: 1, yStep: 1,
                              rowCount: height, columnCount: width)]
    }
    // The seven passes' starting coordinates and steps (§11.3).
    let starts = [(0, 0, 8, 8), (4, 0, 8, 8), (0, 4, 4, 8), (2, 0, 4, 4),
                  (0, 2, 2, 4), (1, 0, 2, 2), (0, 1, 1, 2)]
    var passes: [InterlacePass] = []
    for (x0, y0, dx, dy) in starts {
        var rows = 0
        var y = y0
        while y < height { rows += 1; y += dy }
        var cols = 0
        var x = x0
        while x < width { cols += 1; x += dx }
        // A pass with no columns contributes no rows: the encoder writes no
        // scanlines for an empty pass (§11.3), so reading rowCount rows of
        // zero-byte data would consume filter bytes that are not there.
        if cols == 0 { rows = 0 }
        passes.append(InterlacePass(xStart: x0, yStart: y0, xStep: dx, yStep: dy,
                                    rowCount: rows, columnCount: cols))
    }
    return passes
}

/// The seven Adam7 passes with each pass's scanline byte count filled in
/// (§11.3, §9.2): the pass's row holds `columnCount` pixels, so its data is
/// `rowByteCount(width: columnCount, ...)` bytes after the filter byte.
func interlacePassesWithRowBytes(interlace: UInt8, width: Int, height: Int,
                                 colorType: UInt8, bitDepth: UInt8) -> [InterlacePass] {
    var passes = interlacePasses(interlace: interlace, width: width, height: height)
    for i in passes.indices {
        passes[i].rowByteCount = rowByteCount(width: passes[i].columnCount,
                                              colorType: colorType, bitDepth: bitDepth)
    }
    return passes
}

extension InterlacePass {
    /// The number of columns per row for a pass (used by the placeholder).
    func columnsPerRow(maxColumns: Int) -> Int { min(columnCount, maxColumns) }
}

/// Expand the reconstructed rows to 8-bit RGBA (§11.2.2, §11.3.2.2, §11.3.3,
/// §4.1.2.5): unpack the sub-byte samples, apply the palette for indexed
/// colour, apply tRNS, and widen every channel to 8 bits.
func expandToRGBA8(grid: [[UInt8]], header: ImageHeader,
                   palette: [Palette.Entry]?, trns: [UInt8]?) throws -> [[UInt8]] {
    let width = Int(header.width)
    let height = Int(header.height)
    let spp = samplesPerPixel(colorType: header.colorType)
    var out = [[UInt8]](repeating: [UInt8](repeating: 0, count: width * 4), count: height)

    for y in 0..<height {
        let row = grid[y]
        // The samples of this row, unpacked to 16-bit values.
        var samples: [Int] = []
        samples.reserveCapacity(width * spp)
        switch header.bitDepth {
        case 1, 2, 4:
            // Sub-byte samples (§11.2.2). For indexed colour the samples are
            // palette indices and are kept as-is (0..mask); for every other
            // colour type they are scaled to the 8-bit range by replicating
            // their high bits, so a 1-bit value of 1 becomes 255, a 2-bit
            // value of 1 becomes 85, a 4-bit value of 1 becomes 17.
            let bits = Int(header.bitDepth)
            let mask = (1 << bits) - 1
            let perByte = 8 / bits
            let indexed = header.colorType == 3
            for byte in row {
                for k in 0..<perByte {
                    let v = (Int(byte) >> (bits * (perByte - 1 - k))) & mask
                    if indexed {
                        samples.append(v)
                    } else {
                        samples.append(v * 255 / mask)
                    }
                }
            }
        case 8:
            samples = row.map { Int($0) }
        case 16:
            // Big-endian 16-bit samples; keep the high byte for 8-bit output.
            var i = 0
            while i + 1 < row.count {
                samples.append((Int(row[i]) << 8) | Int(row[i + 1]))
                i += 2
            }
        default:
            throw PNGError.badIHDRField(field: "bit depth", value: Int(header.bitDepth), offset: 0)
        }

        for x in 0..<width {
            var r = 0, g = 0, b = 0, a = 255
            switch header.colorType {
            case 0:  // greyscale
                let v = sample8(samples, x * spp, header.bitDepth)
                r = v; g = v; b = v
            case 2:  // truecolour
                r = sample8(samples, x * spp + 0, header.bitDepth)
                g = sample8(samples, x * spp + 1, header.bitDepth)
                b = sample8(samples, x * spp + 2, header.bitDepth)
            case 3:  // indexed
                let idx = samples[x]
                if let pal = palette, idx < pal.count {
                    r = Int(pal[idx].r); g = Int(pal[idx].g); b = Int(pal[idx].b)
                }
                // tRNS for indexed: the alpha of palette entry idx.
                if let trns, header.colorType == 3, idx < trns.count {
                    a = Int(trns[idx])
                }
            case 4:  // greyscale+alpha
                let v = sample8(samples, x * spp + 0, header.bitDepth)
                r = v; g = v; b = v
                a = sample8(samples, x * spp + 1, header.bitDepth)
            case 6:  // truecolour+alpha
                r = sample8(samples, x * spp + 0, header.bitDepth)
                g = sample8(samples, x * spp + 1, header.bitDepth)
                b = sample8(samples, x * spp + 2, header.bitDepth)
                a = sample8(samples, x * spp + 3, header.bitDepth)
            default:
                break
            }
            // tRNS for greyscale/truecolour: a matching colour is transparent.
            // The tRNS channels are read as 16-bit big-endian (two octets per
            // channel) whatever the image's bit depth is, and compared against
            // the pixel's sample at the image's native bit depth (pypng's
            // rule: maxval = 2^bitdepth - 1). So the comparison is native-to-
            // native: an 8-bit pixel's 0..255 sample against the tRNS reading,
            // a 16-bit pixel's 0..65535 sample against it, and a sub-byte
            // pixel's raw 0..mask index against it.
            if (header.colorType == 0 || header.colorType == 2), let trns {
                let channelCount = header.colorType == 0 ? 1 : 3
                if trns.count >= 2 * channelCount {
                    func trnsValue16(_ channel: Int) -> Int {
                        (Int(trns[channel * 2]) << 8) | Int(trns[channel * 2 + 1])
                    }
                    // The pixel's sample at the image's native bit depth. The
                    // `samples` array holds sub-byte values scaled to 0..255
                    // and 8/16-bit values natively, so the sub-byte case is
                    // un-scaled back to the raw index.
                    func nativeSample(_ index: Int) -> Int {
                        guard index < samples.count else { return -1 }
                        let v = samples[index]
                        switch header.bitDepth {
                        case 1, 2, 4:
                            let mask = (1 << Int(header.bitDepth)) - 1
                            // The unpacking stored v * 255 / mask; invert it.
                            return v * mask / 255
                        default:
                            return v
                        }
                    }
                    var match = true
                    for channel in 0..<channelCount {
                        if nativeSample(x * spp + channel) != trnsValue16(channel) { match = false; break }
                    }
                    if match { a = 0 }
                }
            }
            out[y][x * 4 + 0] = UInt8(clamping: r)
            out[y][x * 4 + 1] = UInt8(clamping: g)
            out[y][x * 4 + 2] = UInt8(clamping: b)
            out[y][x * 4 + 3] = UInt8(clamping: a)
        }
    }
    return out
}

/// One sample at `index`, widened to 8 bits. For 16-bit samples the value is
/// mapped by rounding the division by 257 (the proper 16-to-8-bit conversion:
/// a 16-bit value of 34560 maps to 134, not the 135 that truncating the high
/// byte gives); for sub-byte samples the unpacking already scaled them to
/// 0..255, so the value is returned as-is.
func sample8(_ samples: [Int], _ index: Int, _ bitDepth: UInt8) -> Int {
    guard index < samples.count else { return 0 }
    let v = samples[index]
    if bitDepth == 16 { return (v * 255 + 32768) / 65535 }
    return v
}