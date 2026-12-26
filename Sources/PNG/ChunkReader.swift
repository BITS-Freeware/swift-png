/// The chunk reader (W3C PNG §4.1, §4.2, §5): the signature, the chunk
/// framing (length, type, data, CRC-32), the chunk-naming rules, and the
/// chunk-ordering rules — M1.
///
/// The specification's text is under the W3C Document License and is never
/// copied here; the rules are written in this library's own words and cited
/// by section.

import Foundation

/// The PNG signature every PNG file starts with (§4.4): the eight bytes
/// 89 50 4E 47 0D 0A 1A 0A.
public let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

/// One chunk of a PNG file (§4.1): its length, type, data, and the CRC-32
/// that covers the type and the data (§4.1.2, §5.4).
public struct PNGChunk: Sendable, Hashable {
    /// The chunk's four-byte type as ASCII (§4.1.2).
    public let type: String
    /// The chunk's data (§4.1.3).
    public let data: [UInt8]
    /// The byte offset of the chunk's length field in the input.
    public let offset: Int

    public init(type: String, data: [UInt8], offset: Int) {
        self.type = type
        self.data = data
        self.offset = offset
    }
}

/// The CRC-32 of the chunk type and data, as stored in the chunk's CRC field
/// (§4.1.2, §5.4): the ISO 3309 / ITU V.42 polynomial, reflected, initialized
/// to all-ones, and final-xored with all-ones.
public func crc32(_ bytes: [UInt8]) -> UInt32 {
    var table = [UInt32](repeating: 0, count: 256)
    for i in 0..<256 {
        var c = UInt32(i)
        for _ in 0..<8 {
            c = (c & 1) == 1 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
        }
        table[i] = c
    }
    var crc: UInt32 = 0xFFFFFFFF
    for b in bytes {
        crc = table[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8)
    }
    return crc ^ 0xFFFFFFFF
}

/// The CRC-32 over a chunk's type and data, the value the chunk's CRC field
/// must hold (§4.1.2, §5.4).
public func chunkCRC(type: String, data: [UInt8]) -> UInt32 {
    var bytes = Array(type.utf8)
    bytes.append(contentsOf: data)
    return crc32(bytes)
}

/// True when the chunk type is critical (§4.5.3, §4.1.2): the first byte of
/// the type is uppercase A-Z; ancillary types have a lowercase first byte.
/// The specification's rule is about the first character's case; the other
/// three characters' case carries the reserved-bit and private-bit meanings
/// (§4.1.2), which this reader keeps as-is.
public func isCriticalChunkType(_ type: String) -> Bool {
    guard let first = type.unicodeScalars.first else { return false }
    return ("A"..."Z").contains(Character(Unicode.Scalar(first.value)!))
}

/// The chunk reader: walks a PNG file's bytes chunk by chunk, checking the
/// signature, the framing, and the CRC of every chunk (§4.1, §4.4, §5.4).
///
/// The reader is a struct over the whole input; it does not decode the image
/// data (that is M2). It yields the chunks in order and reports the first
/// problem as a `PNGError` with the byte offset and the rule.
public struct ChunkReader {
    /// The input bytes.
    let bytes: [UInt8]
    /// The current byte offset.
    var position: Int = 0
    /// The configurable limits (§4.1.1.1, §4.1: chunk count and data length).
    let limits: Limits
    /// The number of chunks read so far.
    var chunkCount: Int = 0

    public init(_ bytes: [UInt8], limits: Limits = .default) {
        self.bytes = bytes
        self.limits = limits
    }

    /// The PNG signature check (§4.4): the input must start with the eight
    /// signature bytes.
    public mutating func checkSignature() throws {
        guard bytes.count >= pngSignature.count else {
            throw PNGError.badSignature(offset: 0)
        }
        for (i, b) in pngSignature.enumerated() where bytes[i] != b {
            throw PNGError.badSignature(offset: i)
        }
        position = pngSignature.count
    }

    /// Read the next chunk (§4.1): the four-byte length, the four-byte type,
    /// the data, and the four-byte CRC. Throws `PNGError.truncatedChunk` when
    /// the input ends mid-chunk and `PNGError.badCRC` when the CRC does not
    /// match (§4.1.2, §5.4).
    public mutating func readChunk() throws -> PNGChunk? {
        // The chunk count limit (§4.1: a million tiny chunks must fail).
        guard chunkCount < limits.maxChunks else {
            throw PNGError.limitExceeded(limit: "chunk count", value: chunkCount, offset: position)
        }
        // The length field (§4.1.1.1).
        guard position + 4 <= bytes.count else { return nil }
        let lengthOffset = position
        let length = readUInt32(at: lengthOffset)
        // The chunk data length limit (§4.1.1.1: a huge chunk must fail).
        guard Int(length) <= limits.maxChunkDataLength else {
            throw PNGError.limitExceeded(limit: "chunk data length", value: Int(length), offset: lengthOffset)
        }
        // The type field (§4.1.2).
        guard position + 8 <= bytes.count else {
            throw PNGError.truncatedChunk(offset: lengthOffset)
        }
        let typeOffset = position + 4
        let typeBytes = Array(bytes[typeOffset..<(typeOffset + 4)])
        let type = String(decoding: typeBytes, as: UTF8.self)
        // The data (§4.1.3).
        let dataStart = position + 8
        guard dataStart + Int(length) <= bytes.count else {
            throw PNGError.truncatedChunk(offset: dataStart)
        }
        let data = Array(bytes[dataStart..<(dataStart + Int(length))])
        // The CRC field (§4.1.2, §5.4): over the type and the data.
        let crcOffset = dataStart + Int(length)
        guard crcOffset + 4 <= bytes.count else {
            throw PNGError.truncatedChunk(offset: crcOffset)
        }
        let storedCRC = readUInt32(at: crcOffset)
        let computed = chunkCRC(type: type, data: data)
        guard storedCRC == computed else {
            throw PNGError.badCRC(expected: storedCRC, actual: computed, offset: crcOffset)
        }
        position = crcOffset + 4
        chunkCount += 1
        return PNGChunk(type: type, data: data, offset: lengthOffset)
    }

    /// Read every chunk until the input ends (§4.1). The chunks come back in
    /// file order; the ordering rules are checked elsewhere (M1's ordering
    /// step and the decoder).
    public mutating func readAllChunks() throws -> [PNGChunk] {
        try checkSignature()
        var chunks: [PNGChunk] = []
        while let chunk = try readChunk() {
            chunks.append(chunk)
        }
        return chunks
    }

    /// Read a big-endian UInt32 at `offset` (§4.1.1.1: the length and CRC
    /// fields are big-endian).
    func readUInt32(at offset: Int) -> UInt32 {
        let b = bytes
        return (UInt32(b[offset]) << 24) | (UInt32(b[offset + 1]) << 16)
            | (UInt32(b[offset + 2]) << 8) | UInt32(b[offset + 3])
    }
}