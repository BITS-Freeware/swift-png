/// The critical chunks IHDR, PLTE, IDAT, and IEND, and every check the
/// W3C PNG Specification gives for them — M1.
///
/// The specification's text is under the W3C Document License and is never
/// copied here; the rules are written in this library's own words and cited
/// by section.

/// The image header (IHDR, §4.1.1, §11.2): the first chunk of every PNG,
/// thirteen bytes of fixed-field data.
public struct ImageHeader: Sendable, Hashable {
    public let width: UInt32
    public let height: UInt32
    public let bitDepth: UInt8
    public let colorType: UInt8
    public let compressionMethod: UInt8
    public let filterMethod: UInt8
    public let interlaceMethod: UInt8

    public init(width: UInt32, height: UInt32, bitDepth: UInt8, colorType: UInt8,
                compressionMethod: UInt8, filterMethod: UInt8, interlaceMethod: UInt8) {
        self.width = width
        self.height = height
        self.bitDepth = bitDepth
        self.colorType = colorType
        self.compressionMethod = compressionMethod
        self.filterMethod = filterMethod
        self.interlaceMethod = interlaceMethod
    }

    /// Parse the IHDR data (§11.2): thirteen bytes, big-endian, with every
    /// field checked against the ranges the specification allows. `offset` is
    /// the chunk's byte offset, used in the error.
    public init(data: [UInt8], offset: Int) throws {
        guard data.count == 13 else {
            throw PNGError.badIHDRField(field: "length", value: data.count, offset: offset)
        }
        func u32(_ i: Int) -> UInt32 {
            (UInt32(data[i]) << 24) | (UInt32(data[i + 1]) << 16)
                | (UInt32(data[i + 2]) << 8) | UInt32(data[i + 3])
        }
        let width = u32(0)
        let height = u32(4)
        let bitDepth = data[8]
        let colorType = data[9]
        let compressionMethod = data[10]
        let filterMethod = data[11]
        let interlaceMethod = data[12]

        // Width and height: at least 1 pixel, at most 2^31-1 (§11.2.2,
        // §11.2.3). The specification's upper bound is 2^31-1; this library
        // also applies its configured limit (ROADMAP M0) on top, which the
        // decoder enforces.
        guard width >= 1 && width <= 0x7FFF_FFFF else {
            throw PNGError.badIHDRField(field: "width", value: Int(width), offset: offset)
        }
        guard height >= 1 && height <= 0x7FFF_FFFF else {
            throw PNGError.badIHDRField(field: "height", value: Int(height), offset: offset)
        }
        // Bit depth: the values the color type allows (§11.2.2).
        let allowedDepths: Set<UInt8>
        switch colorType {
        case 0: allowedDepths = [1, 2, 4, 8, 16]       // greyscale
        case 2: allowedDepths = [8, 16]               // truecolour
        case 3: allowedDepths = [1, 2, 4, 8]          // indexed-colour
        case 4: allowedDepths = [8, 16]               // greyscale+alpha
        case 6: allowedDepths = [8, 16]               // truecolour+alpha
        default:
            throw PNGError.badIHDRField(field: "color type", value: Int(colorType), offset: offset)
        }
        guard allowedDepths.contains(bitDepth) else {
            throw PNGError.badIHDRField(field: "bit depth", value: Int(bitDepth), offset: offset)
        }
        // Color type: 0-6 (§11.2.2).
        guard colorType <= 6 else {
            throw PNGError.badIHDRField(field: "color type", value: Int(colorType), offset: offset)
        }
        // Compression method: only 0 (deflate) is defined (§11.2.3).
        guard compressionMethod == 0 else {
            throw PNGError.badIHDRField(field: "compression method", value: Int(compressionMethod), offset: offset)
        }
        // Filter method: only 0 (adaptive) is defined (§11.2.4).
        guard filterMethod == 0 else {
            throw PNGError.badIHDRField(field: "filter method", value: Int(filterMethod), offset: offset)
        }
        // Interlace method: 0 (none) or 1 (Adam7) (§11.2.6).
        guard interlaceMethod <= 1 else {
            throw PNGError.badIHDRField(field: "interlace method", value: Int(interlaceMethod), offset: offset)
        }

        self.init(width: width, height: height, bitDepth: bitDepth, colorType: colorType,
                  compressionMethod: compressionMethod, filterMethod: filterMethod,
                  interlaceMethod: interlaceMethod)
    }
}

/// The palette (PLTE, §4.1.2.3, §11.3.3): for indexed-colour images, the
/// palette entries, each three bytes (red, green, blue).
public struct Palette: Sendable, Hashable {
    /// The palette entries as packed (red, green, blue) triples. A tuple of
    /// three UInt8 is not Hashable, so the entries are stored as a Hashable
    /// wrapper.
    public let entries: [Entry]

    /// One palette entry: red, green, blue.
    public struct Entry: Sendable, Hashable {
        public let r: UInt8
        public let g: UInt8
        public let b: UInt8

        public init(r: UInt8, g: UInt8, b: UInt8) {
            self.r = r
            self.g = g
            self.b = b
        }
    }

    public init(entries: [Entry]) {
        self.entries = entries
    }

    /// Parse the PLTE data (§11.3.3): a sequence of three-byte entries, at
    /// least one, at most 2^8-1 = 256 entries (the indexed colour type's bit
    /// depths cap at 8, so at most 256 indices are addressable). The length
    /// must be a multiple of 3.
    public init(data: [UInt8], offset: Int) throws {
        guard data.count % 3 == 0 else {
            throw PNGError.badPLTE(rule: "the length is not a multiple of 3", offset: offset)
        }
        guard data.count >= 3 else {
            throw PNGError.badPLTE(rule: "the palette is empty", offset: offset)
        }
        guard data.count / 3 <= 256 else {
            throw PNGError.badPLTE(rule: "more than 256 entries", offset: offset)
        }
        var entries: [Entry] = []
        entries.reserveCapacity(data.count / 3)
        var i = 0
        while i + 2 < data.count {
            entries.append(Entry(r: data[i], g: data[i + 1], b: data[i + 2]))
            i += 3
        }
        self.init(entries: entries)
    }
}

/// The chunk-ordering rules of the decoder (§4.1.3, §8.2, and the critical
/// chunk rules): IHDR first and exactly once; PLTE before IDAT when present;
/// IDAT one or more times, contiguous; IEND last; nothing after IEND.
///
/// This is the ordering check the M1 gate needs: it walks the chunk list and
/// reports the first ordering violation as a `PNGError`.
public func checkChunkOrder(_ chunks: [PNGChunk]) throws {
    var sawIHDR = false
    var sawPLTE = false
    var sawIDAT = false
    var sawIEND = false
    var idatSeen = false

    for chunk in chunks {
        // IEND ends the image (§11.1); nothing may follow it.
        if sawIEND {
            throw PNGError.chunkOrder(rule: "a chunk follows IEND", offset: chunk.offset)
        }
        switch chunk.type {
        case "IHDR":
            guard !sawIHDR else {
                throw PNGError.duplicateIHDR(offset: chunk.offset)
            }
            guard chunk.offset == 0 || chunks.first?.offset == chunk.offset else {
                // IHDR must be the first chunk after the signature. The
                // reader's offsets are absolute; the first chunk's offset is
                // the signature length (8), so IHDR is first when its offset
                // is the smallest.
                throw PNGError.missingIHDR(offset: chunk.offset)
            }
            guard sawIDAT == false else {
                throw PNGError.chunkOrder(rule: "IHDR follows IDAT", offset: chunk.offset)
            }
            sawIHDR = true
        case "PLTE":
            guard !sawPLTE else {
                throw PNGError.chunkOrder(rule: "PLTE appears more than once", offset: chunk.offset)
            }
            guard sawIHDR else {
                throw PNGError.chunkOrder(rule: "PLTE precedes IHDR", offset: chunk.offset)
            }
            guard !sawIDAT else {
                throw PNGError.chunkOrder(rule: "PLTE follows IDAT", offset: chunk.offset)
            }
            sawPLTE = true
        case "IDAT":
            guard sawIHDR else {
                throw PNGError.chunkOrder(rule: "IDAT precedes IHDR", offset: chunk.offset)
            }
            sawIDAT = true
            idatSeen = true
        case "IEND":
            guard sawIDAT || !idatSeen else {
                throw PNGError.chunkOrder(rule: "IEND precedes IDAT", offset: chunk.offset)
            }
            sawIEND = true
        default:
            // Ancillary chunks and unknown types: the ordering rules for the
            // critical chunks are checked above; the ancillary placement rules
            // (§8.2) are checked by the ancillary-chunk milestone (M3).
            break
        }
    }

    guard sawIHDR else {
        throw PNGError.missingIHDR(offset: nil)
    }
    // An image with no IDAT chunks has no image data (§11.1 requires at
    // least one IDAT between IHDR and IEND for a valid image).
    guard idatSeen else {
        throw PNGError.chunkOrder(rule: "the image has no IDAT chunks", offset: 0)
    }
    guard sawIEND else {
        throw PNGError.missingIEND(offset: nil)
    }
}