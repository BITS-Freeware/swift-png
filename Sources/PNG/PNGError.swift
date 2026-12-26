/// The errors of the PNG library: malformed input is always an error with
/// the byte offset and the rule it breaks, never a crash or a hang
/// (ROADMAP M0).
///
/// The W3C PNG Specification (Third Edition, 24 June 2025) is cited by
/// section number (§). The text of the specification is under the W3C
/// Document License and is never copied here; the rules are written in this
/// library's own words.

/// A PNG decode or encode error: what broke, and where.
public struct PNGError: Error, CustomStringConvertible, Hashable {
    /// The rule the input breaks, in this library's own words, citing the
    /// specification section.
    public let rule: String
    /// The byte offset in the input where the problem was found, or nil when
    /// the problem is not tied to a position (for example a limit that the
    /// configuration sets).
    public let offset: Int?
    /// The section of the W3C PNG Specification the rule comes from.
    public let section: String

    public init(rule: String, offset: Int? = nil, section: String) {
        self.rule = rule
        self.offset = offset
        self.section = section
    }

    public var description: String {
        if let offset {
            return "PNG error at byte \(offset) (§\(section)): \(rule)"
        }
        return "PNG error (§\(section)): \(rule)"
    }
}

extension PNGError {
    /// The input does not start with the PNG signature (§4.4).
    public static func badSignature(offset: Int) -> PNGError {
        PNGError(rule: "the input does not start with the PNG signature",
                 offset: offset, section: "4.4")
    }

    /// A chunk's length is more than the specification allows (§4.1.1.1,
    /// §4.1.2): the data length field is at most 2^31-1, and this library
    /// applies its own configured limit on top.
    public static func chunkTooLarge(length: Int, offset: Int) -> PNGError {
        PNGError(rule: "chunk data length \(length) exceeds the limit",
                 offset: offset, section: "4.1.1.1")
    }

    /// A chunk's CRC-32 does not match its type and data (§4.1.2, §5.4).
    public static func badCRC(expected: UInt32, actual: UInt32, offset: Int) -> PNGError {
        PNGError(rule: "CRC-32 mismatch: stored \(String(expected, radix: 16)), computed \(String(actual, radix: 16))",
                 offset: offset, section: "4.1.2")
    }

    /// The input ends in the middle of a chunk (§4.1).
    public static func truncatedChunk(offset: Int) -> PNGError {
        PNGError(rule: "the input ends in the middle of a chunk",
                 offset: offset, section: "4.1")
    }

    /// A critical chunk this library does not know (§5.6, §4.1.2): unknown
    /// critical chunks are an error; unknown ancillary chunks are kept.
    public static func unknownCriticalChunk(type: String, offset: Int) -> PNGError {
        PNGError(rule: "unknown critical chunk \"\(type)\"",
                 offset: offset, section: "5.6")
    }

    /// The IHDR is missing, duplicated, or not first (§4.1.3, §11.2).
    public static func missingIHDR(offset: Int?) -> PNGError {
        PNGError(rule: "the image has no IHDR chunk, or it is not the first chunk",
                 offset: offset, section: "11.2")
    }

    /// The IHDR is duplicated (§4.1.3, §11.2).
    public static func duplicateIHDR(offset: Int) -> PNGError {
        PNGError(rule: "the image has more than one IHDR chunk",
                 offset: offset, section: "11.2")
    }

    /// An IHDR field is out of its allowed range (§11.2.2, §11.2.3,
    /// §11.2.4, §11.2.6).
    public static func badIHDRField(field: String, value: Int, offset: Int) -> PNGError {
        PNGError(rule: "IHDR \(field) is \(value), which is not allowed",
                 offset: offset, section: "11.2")
    }

    /// The PLTE is invalid (§11.3.3, §4.1.2.3).
    public static func badPLTE(rule detail: String, offset: Int) -> PNGError {
        PNGError(rule: "PLTE: \(detail)", offset: offset, section: "11.3.3")
    }

    /// A chunk appears in the wrong order (§4.1.3, §5.6, and the chunk-order
    /// rules of §8.2).
    public static func chunkOrder(rule detail: String, offset: Int) -> PNGError {
        PNGError(rule: detail, offset: offset, section: "4.1.3")
    }

    /// The IDAT stream is truncated or ends without IEND (§4.1.3, §11.1).
    public static func missingIEND(offset: Int?) -> PNGError {
        PNGError(rule: "the image ends without an IEND chunk",
                 offset: offset, section: "11.1")
    }

    /// A limit the configuration sets was exceeded (ROADMAP M0: configurable
    /// limits on width, height, total pixels, decompressed bytes, chunk
    /// count, and ancillary chunk size).
    public static func limitExceeded(limit: String, value: Int, offset: Int? = nil) -> PNGError {
        PNGError(rule: "\(limit) limit exceeded: \(value)",
                 offset: offset, section: "configured")
    }
}