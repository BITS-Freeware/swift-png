/// The ancillary chunks of the PNG format (W3C PNG §11.3 and the newer
/// §11.5 additions), parsed, returned, and kept — M3.
///
/// Every ancillary chunk the specification defines is parsed into a structured
/// value; unknown ancillary chunks are kept as raw bytes; unknown critical
/// chunks are an error (enforced by the chunk-order check). The library applies
/// no color management: gAMA, cHRM, sRGB, iCCP, cICP, mDCv, and cLLi are parsed
/// and returned, and written back unchanged (ROADMAP M0).
///
/// The specification's text is under the W3C Document License and is never
/// copied here; the rules are written in this library's own words and cited by
/// section.

import Foundation

/// One ancillary chunk of a PNG image: its type, its raw data, and its parsed
/// value when the library knows the type. Unknown ancillary chunks carry their
/// raw bytes and a nil parsed value.
public struct AncillaryChunk: Sendable, Hashable {
    /// The chunk's four-byte type (§4.1.2).
    public let type: String
    /// The chunk's raw data (§4.1.3).
    public let data: [UInt8]
    /// The parsed value, or nil for an unknown ancillary chunk (kept as raw
    /// bytes) or a type the library does not parse yet.
    public let parsed: AncillaryChunkValue?
    /// The byte offset of the chunk's length field in the input.
    public let offset: Int

    public init(type: String, data: [UInt8], parsed: AncillaryChunkValue?, offset: Int) {
        self.type = type
        self.data = data
        self.parsed = parsed
        self.offset = offset
    }
}

/// The parsed value of an ancillary chunk. Each case carries the chunk's
/// structured content; the raw bytes stay on the `AncillaryChunk`.
public enum AncillaryChunkValue: Sendable, Hashable {
    /// bKGD (§11.3.4): the suggested background colour — a grey level, an
    /// RGB triple, or an indexed palette index.
    case backgroundColor(BackgroundValue)
    /// cHRM (§11.3.5): the chromaticities of red, green, blue, and white.
    case chromaticities(Chromaticities)
    /// cICP (§11.5.4): the coding-independent code points.
    case cICP([UInt8])
    /// eXIf (§11.5.2): the EXIf data.
    case eXIf([UInt8])
    /// gAMA (§11.3.6): the image gamma, a 32-bit unsigned fixed-point 1:100000.
    case gamma(UInt32)
    /// hIST (§11.3.7): the palette histogram, 16-bit entries per palette entry.
    case histogram([UInt16])
    /// iCCP (§11.3.8): the embedded ICC profile — name and compressed profile.
    case iCCP(name: String, profile: [UInt8])
    /// iTXt (§11.3.9): the international text — keyword, language, translated
    /// keyword, and text.
    case iTXt(keyword: String, languageTag: String, translatedKeyword: String, text: String)
    /// mDCv (§11.5.5): the master display colour volume.
    case mDCv([UInt8])
    /// cLLi (§11.5.6): the content light level information.
    case cLLi([UInt8])
    /// pHYs (§11.3.10): the physical pixel dimensions — x and y pixels per
    /// unit, and the unit specifier.
    case pHYs(x: UInt32, y: UInt32, unitSpecifier: UInt8)
    /// sBIT (§11.3.2.3): the significant bits of each sample.
    case sBIT([UInt8])
    /// sPLT (§11.3.11): the suggested palette — a palette name and entries.
    case sPLT(name: String, entries: [SPLTEntry])
    /// sRGB (§11.3.2.4): the sRGB rendering intent.
    case sRGB(UInt8)
    /// tEXt (§11.3.3): a Latin-1 keyword and text, NUL-separated.
    case tEXt(keyword: String, text: String)
    /// tIME (§11.3.12): the last-modification time.
    case tIME(year: UInt16, month: UInt8, day: UInt8, hour: UInt8, minute: UInt8, second: UInt8)
    /// zTXt (§11.3.13): a compressed Latin-1 keyword and text.
    case zTXt(keyword: String, compressionMethod: UInt8, languageTag: String, compressedText: [UInt8])
}

/// The bKGD background colour (§11.3.4): grey, RGB, or an indexed index.
public enum BackgroundValue: Sendable, Hashable {
    case greyscale(UInt16)
    case truecolour(r: UInt16, g: UInt16, b: UInt16)
    case indexedIndex(UInt8)
}

/// The cHRM chromaticities (§11.3.5): each value a 32-bit unsigned fixed-point
/// 1:100000.
public struct Chromaticities: Sendable, Hashable {
    public let whiteX: UInt32
    public let whiteY: UInt32
    public let redX: UInt32
    public let redY: UInt32
    public let greenX: UInt32
    public let greenY: UInt32
    public let blueX: UInt32
    public let blueY: UInt32

    public init(whiteX: UInt32, whiteY: UInt32, redX: UInt32, redY: UInt32,
                greenX: UInt32, greenY: UInt32, blueX: UInt32, blueY: UInt32) {
        self.whiteX = whiteX
        self.whiteY = whiteY
        self.redX = redX
        self.redY = redY
        self.greenX = greenX
        self.greenY = greenY
        self.blueX = blueX
        self.blueY = blueY
    }
}

/// One sPLT palette entry (§11.3.11): a sample value and its colour.
public struct SPLTEntry: Sendable, Hashable {
    public let frequency: UInt16
    public let color: SPLTColor

    public init(frequency: UInt16, color: SPLTColor) {
        self.frequency = frequency
        self.color = color
    }
}

/// The colour of an sPLT entry (§11.3.11): grey, RGB, or an indexed index, at
/// the image's bit depth or 8/16 bits.
public enum SPLTColor: Sendable, Hashable {
    case greyscale(UInt16)
    case truecolour(r: UInt16, g: UInt16, b: UInt16)
    case indexedIndex(UInt8)
}

/// Parse one ancillary chunk into its structured value, or nil when the type is
/// unknown or the data does not fit the type's layout (the raw bytes are kept
/// either way). `colorType` and `bitDepth` come from the IHDR; several chunks'
/// layout depends on them.
public func parseAncillaryChunk(_ type: String, data: [UInt8],
                                colorType: UInt8, bitDepth: UInt8) -> AncillaryChunkValue? {
    switch type {
    case "bKGD":
        return parseBKGD(data, colorType: colorType, bitDepth: bitDepth).map { .backgroundColor($0) }
    case "cHRM":
        return parseCHRM(data).map { .chromaticities($0) }
    case "cICP":
        return .cICP(data)
    case "eXIf":
        return .eXIf(data)
    case "gAMA":
        return data.count == 4 ? .gamma(readU32(data, 0)) : nil
    case "hIST":
        return parseHIST(data).map { .histogram($0) }
    case "iCCP":
        return parseICCP(data)
    case "iTXt":
        return parseITXt(data)
    case "mDCv":
        return .mDCv(data)
    case "cLLi":
        return .cLLi(data)
    case "pHYs":
        return data.count == 9 ? .pHYs(x: readU32(data, 0), y: readU32(data, 4), unitSpecifier: data[8]) : nil
    case "sBIT":
        return .sBIT(data)
    case "sPLT":
        return parseSPLT(data, colorType: colorType, bitDepth: bitDepth)
    case "sRGB":
        return data.count == 1 ? .sRGB(data[0]) : nil
    case "tEXt":
        return parseTEXt(data)
    case "tIME":
        return data.count == 7 ? .tIME(year: readU16(data, 0), month: data[2], day: data[3],
                                       hour: data[4], minute: data[5], second: data[6]) : nil
    case "zTXt":
        return parseZTXt(data)
    default:
        return nil  // unknown ancillary chunk: kept as raw bytes
    }
}

/// Read a big-endian UInt32 at `offset`.
func readU32(_ data: [UInt8], _ offset: Int) -> UInt32 {
    (UInt32(data[offset]) << 24) | (UInt32(data[offset + 1]) << 16)
        | (UInt32(data[offset + 2]) << 8) | UInt32(data[offset + 3])
}

/// Read a big-endian UInt16 at `offset`.
func readU16(_ data: [UInt8], _ offset: Int) -> UInt16 {
    (UInt16(data[offset]) << 8) | UInt16(data[offset + 1])
}

/// bKGD (§11.3.4): one or two samples at the image's bit depth — grey (one
/// sample), RGB (three samples), or an indexed index (one byte). The samples
/// are 16-bit (two bytes) for 16-bit images and 8-bit (one byte) otherwise;
/// the indexed type's sub-byte depths still use one byte per index.
func parseBKGD(_ data: [UInt8], colorType: UInt8, bitDepth: UInt8) -> BackgroundValue? {
    let bytesPerSample: Int = bitDepth == 16 ? 2 : 1
    switch colorType {
    case 0:  // greyscale: one sample
        guard data.count == bytesPerSample else { return nil }
        return .greyscale(readSample(data, 0, bytesPerSample))
    case 2:  // truecolour: three samples
        guard data.count == bytesPerSample * 3 else { return nil }
        return .truecolour(r: readSample(data, 0, bytesPerSample),
                           g: readSample(data, bytesPerSample, bytesPerSample),
                           b: readSample(data, bytesPerSample * 2, bytesPerSample))
    case 3:  // indexed: one byte
        guard data.count == 1 else { return nil }
        return .indexedIndex(data[0])
    default:
        return nil
    }
}

/// Read a sample of `bytes` bytes (big-endian) at `offset`.
func readSample(_ data: [UInt8], _ offset: Int, _ bytes: Int) -> UInt16 {
    if bytes == 2 { return readU16(data, offset) }
    return UInt16(data[offset])
}

/// cHRM (§11.3.5): eight 32-bit unsigned fixed-point values.
func parseCHRM(_ data: [UInt8]) -> Chromaticities? {
    guard data.count == 32 else { return nil }
    return Chromaticities(
        whiteX: readU32(data, 0), whiteY: readU32(data, 4),
        redX: readU32(data, 8), redY: readU32(data, 12),
        greenX: readU32(data, 16), greenY: readU32(data, 20),
        blueX: readU32(data, 24), blueY: readU32(data, 28))
}

/// hIST (§11.3.7): 16-bit histogram entries, two bytes each.
func parseHIST(_ data: [UInt8]) -> [UInt16]? {
    guard data.count % 2 == 0 else { return nil }
    var out: [UInt16] = []
    out.reserveCapacity(data.count / 2)
    var i = 0
    while i + 1 < data.count {
        out.append(readU16(data, i))
        i += 2
    }
    return out
}

/// iCCP (§11.3.8): a NUL-terminated keyword, a compression method byte, and
/// the compressed profile.
func parseICCP(_ data: [UInt8]) -> AncillaryChunkValue? {
    guard let nul = data.firstIndex(of: 0), nul > 0 else { return nil }
    let name = String(decoding: data[data.startIndex..<nul], as: UTF8.self)
    guard nul + 1 < data.count else { return nil }
    // data[nul + 1] is the compression method (always 0, deflate); the rest
    // is the compressed profile.
    let profile = Array(data[(nul + 2)...])
    return .iCCP(name: name, profile: profile)
}

/// iTXt (§11.3.9): keyword NUL, compression flag, compression method, language
/// tag NUL, translated keyword NUL, then the (possibly compressed) text.
func parseITXt(_ data: [UInt8]) -> AncillaryChunkValue? {
    guard let kNul = data.firstIndex(of: 0), kNul > 0 else { return nil }
    let keyword = String(decoding: data[data.startIndex..<kNul], as: UTF8.self)
    var i = data.index(after: kNul)
    guard i < data.count else { return nil }
    let compressionFlag = data[i]; i = data.index(after: i)
    guard i < data.count else { return nil }
    let compressionMethod = data[i]; i = data.index(after: i)
    // Language tag, NUL-terminated.
    guard let lNul = data[i...].firstIndex(of: 0) else { return nil }
    let languageTag = String(decoding: data[i..<lNul], as: UTF8.self)
    i = data.index(after: lNul)
    // Translated keyword, NUL-terminated.
    guard let tNul = data[i...].firstIndex(of: 0) else { return nil }
    let translatedKeyword = String(decoding: data[i..<tNul], as: UTF8.self)
    i = data.index(after: tNul)
    // The text: UTF-8 when compressionFlag is 0, otherwise zlib-compressed
    // UTF-8. The library keeps the raw bytes either way.
    let text = String(decoding: data[i...], as: UTF8.self)
    _ = compressionFlag
    _ = compressionMethod
    return .iTXt(keyword: keyword, languageTag: languageTag,
                 translatedKeyword: translatedKeyword, text: text)
}

/// sPLT (§11.3.11): a palette name, a sample type, and the entries.
func parseSPLT(_ data: [UInt8], colorType: UInt8, bitDepth: UInt8) -> AncillaryChunkValue? {
    guard let nul = data.firstIndex(of: 0), nul > 0 else { return nil }
    let name = String(decoding: data[data.startIndex..<nul], as: UTF8.self)
    var i = data.index(after: nul)
    guard i < data.count else { return nil }
    let sampleType = data[i]; i = data.index(after: i)
    // The entries follow: each is frequency (2 bytes) + colour. The colour's
    // width depends on the sample type and bit depth.
    var entries: [SPLTEntry] = []
    while i + 2 <= data.count {
        let frequency = readU16(data, i); i += 2
        guard i < data.count else { break }
        switch sampleType {
        case 0:  // greyscale: one byte
            guard i < data.count else { break }
            entries.append(SPLTEntry(frequency: frequency, color: .greyscale(UInt16(data[i]))))
            i += 1
        case 2:  // truecolour: three bytes
            guard i + 2 < data.count else { break }
            entries.append(SPLTEntry(frequency: frequency,
                                     color: .truecolour(r: UInt16(data[i]), g: UInt16(data[i + 1]), b: UInt16(data[i + 2]))))
            i += 3
        case 3:  // indexed: one byte
            guard i < data.count else { break }
            entries.append(SPLTEntry(frequency: frequency, color: .indexedIndex(data[i])))
            i += 1
        default:
            i += 1
        }
    }
    return .sPLT(name: name, entries: entries)
}

/// tEXt (§11.3.3): a Latin-1 keyword, NUL, then the text.
func parseTEXt(_ data: [UInt8]) -> AncillaryChunkValue? {
    guard let nul = data.firstIndex(of: 0) else { return nil }
    let keyword = String(decoding: data[data.startIndex..<nul], as: UTF8.self)
    let text = String(decoding: data[data.index(after: nul)...], as: UTF8.self)
    return .tEXt(keyword: keyword, text: text)
}

/// zTXt (§11.3.13): keyword NUL, compression method, then the compressed text.
func parseZTXt(_ data: [UInt8]) -> AncillaryChunkValue? {
    guard let nul = data.firstIndex(of: 0), nul > 0 else { return nil }
    let keyword = String(decoding: data[data.startIndex..<nul], as: UTF8.self)
    guard nul + 1 < data.count else { return nil }
    let compressionMethod = data[nul + 1]
    let compressed = Array(data[(nul + 2)...])
    return .zTXt(keyword: keyword, compressionMethod: compressionMethod,
                 languageTag: "", compressedText: compressed)
}