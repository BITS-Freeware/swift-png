/// The configurable limits of the PNG library (ROADMAP M0, M6): the bounds a
/// hostile file must not be able to exhaust. Each limit has a test that a
/// hostile file fails within it (M6).
///
/// The specification's own bounds (a chunk length at most 2^31-1, a width and
/// height at most 2^31-1) are always enforced by the decoder; these limits sit
/// on top, so a caller can bound the work a single file does. The defaults are
/// generous enough for any real image and tight enough to stop a bomb.

/// The library's configurable limits.
public struct Limits: Sendable, Hashable {
    /// The maximum width in pixels (§11.2.2).
    public var maxWidth: Int
    /// The maximum height in pixels (§11.2.3).
    public var maxHeight: Int
    /// The maximum total pixels (width * height).
    public var maxPixels: Int
    /// The maximum number of chunks in a file (§4.1: a million tiny chunks
    /// must fail).
    public var maxChunks: Int
    /// The maximum data length of a single chunk (§4.1.1.1: a huge chunk,
    /// such as a huge iTXt, must fail).
    public var maxChunkDataLength: Int
    /// The maximum number of bytes the IDAT stream decompresses to (§11.1:
    /// a zlib bomb must fail).
    public var maxDecompressedBytes: Int

    public init(maxWidth: Int = 1_048_576,
                maxHeight: Int = 1_048_576,
                maxPixels: Int = 268_435_456,
                maxChunks: Int = 100_000,
                maxChunkDataLength: Int = 16_777_216,
                maxDecompressedBytes: Int = 4_294_967_296) {
        self.maxWidth = maxWidth
        self.maxHeight = maxHeight
        self.maxPixels = maxPixels
        self.maxChunks = maxChunks
        self.maxChunkDataLength = maxChunkDataLength
        self.maxDecompressedBytes = maxDecompressedBytes
    }

    /// The default limits.
    public static let `default` = Limits()
}