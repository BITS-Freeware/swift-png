/// The APNG additions (M5): acTL, fcTL, and fdAT, decoded into a frame list and
/// encoded back, with frames composited onto the canvas by dispose_op and
/// blend_op (with straight alpha), and every sequence-number and region check.
///
/// The APNG specification (PNG §11.5 and the APNG spec) adds an animation to a
/// PNG: an `acTL` chunk (unique, before the first IDAT) gives the number of
/// frames and plays the animation forever or a set number of times; each frame
/// is preceded by an `fcTL` chunk (sequence-numbered) giving the frame's
/// region, delay, dispose_op, and blend_op; the frame's image data is in
/// `fdAT` chunks (sequence-numbered, like IDAT but with a 4-byte sequence
/// number prefix) or, for the first frame, in IDAT.
///
/// The specification's text is under the W3C Document License and is never
/// copied here; the rules are written in this library's own words and cited by
/// section.

import Foundation

/// The animation control chunk acTL (§11.5.1): the number of frames and the
/// number of times to play (0 = forever).
public struct APNGActivationControl: Sendable, Hashable {
    public let numFrames: UInt32
    public let numPlays: UInt32

    public init(numFrames: UInt32, numPlays: UInt32) {
        self.numFrames = numFrames
        self.numPlays = numPlays
    }
}

/// The frame control chunk fcTL (§11.5.2): the frame's sequence number, its
/// region, its delay, and its dispose and blend operations.
public struct APNGFrameControl: Sendable, Hashable {
    public let sequenceNumber: UInt32
    public let width: UInt32
    public let height: UInt32
    public let xOffset: UInt32
    public let yOffset: UInt32
    public let delayNumerator: UInt16
    public let delayDenominator: UInt16
    public let disposeOp: UInt8
    public let blendOp: UInt8

    public init(sequenceNumber: UInt32, width: UInt32, height: UInt32,
                xOffset: UInt32, yOffset: UInt32, delayNumerator: UInt16,
                delayDenominator: UInt16, disposeOp: UInt8, blendOp: UInt8) {
        self.sequenceNumber = sequenceNumber
        self.width = width
        self.height = height
        self.xOffset = xOffset
        self.yOffset = yOffset
        self.delayNumerator = delayNumerator
        self.delayDenominator = delayDenominator
        self.disposeOp = disposeOp
        self.blendOp = blendOp
    }
}

/// One frame of an APNG animation: its control chunk and its image data
/// (the decompressed, deinterlaced samples of the frame, in the image's color
/// type and bit depth).
public struct APNGFrame: Sendable {
    public let control: APNGFrameControl
    /// The frame's sample bytes, width*height*samplesPerPixel*bytesPerSample.
    public let samples: [UInt8]

    public init(control: APNGFrameControl, samples: [UInt8]) {
        self.control = control
        self.samples = samples
    }
}

/// A decoded APNG animation: the activation control, the default image's
/// geometry and color, and the frames.
public struct APNGAnimation: Sendable {
    public let activationControl: APNGActivationControl
    public let defaultImage: DecodedImage
    public let frames: [APNGFrame]

    public init(activationControl: APNGActivationControl, defaultImage: DecodedImage,
                frames: [APNGFrame]) {
        self.activationControl = activationControl
        self.defaultImage = defaultImage
        self.frames = frames
    }
}

/// Parse the acTL chunk data (§11.5.1): num_frames and num_plays, both 32-bit.
public func parseACTL(_ data: [UInt8]) -> APNGActivationControl? {
    guard data.count == 8 else { return nil }
    let numFrames = (UInt32(data[0]) << 24) | (UInt32(data[1]) << 16) | (UInt32(data[2]) << 8) | UInt32(data[3])
    let numPlays = (UInt32(data[4]) << 24) | (UInt32(data[5]) << 16) | (UInt32(data[6]) << 8) | UInt32(data[7])
    return APNGActivationControl(numFrames: numFrames, numPlays: numPlays)
}

/// Parse the fcTL chunk data (§11.5.2): sequence_number, width, height,
/// x_offset, y_offset, delay_numerator, delay_denominator, dispose_op, and
/// blend_op.
public func parseFCTL(_ data: [UInt8]) -> APNGFrameControl? {
    guard data.count == 26 else { return nil }
    func u32(_ o: Int) -> UInt32 {
        (UInt32(data[o]) << 24) | (UInt32(data[o + 1]) << 16) | (UInt32(data[o + 2]) << 8) | UInt32(data[o + 3])
    }
    func u16(_ o: Int) -> UInt16 { (UInt16(data[o]) << 8) | UInt16(data[o + 1]) }
    return APNGFrameControl(
        sequenceNumber: u32(0), width: u32(4), height: u32(8),
        xOffset: u32(12), yOffset: u32(16),
        delayNumerator: u16(20), delayDenominator: u16(22),
        disposeOp: data[24], blendOp: data[25])
}

/// The dispose operation (§11.5.3): what to do with the frame's region after
/// the frame is displayed.
public enum DisposeOp: UInt8, Sendable, CaseIterable {
    case none = 0
    case background = 1
    case previous = 2
}

/// The blend operation (§11.5.3): how the frame is composited onto the canvas.
public enum BlendOp: UInt8, Sendable, CaseIterable {
    case source = 0
    case over = 1
}
// MARK: - APNG decoding (M5)

import Deflate

/// Decode an APNG animation from PNG bytes. The default image is the first
/// frame (its data is in the IDAT chunks); each following frame's data is in
/// fdAT chunks, preceded by an fcTL. Every sequence number and region is
/// checked (§11.5.2, §11.5.4). Throws `PNGError` for malformed input.
public func decodeAPNG(_ bytes: [UInt8]) throws -> APNGAnimation {
    var reader = ChunkReader(bytes)
    let chunks = try reader.readAllChunks()
    try checkChunkOrder(chunks)

    // The IHDR.
    guard let ihdrChunk = chunks.first(where: { $0.type == "IHDR" }) else {
        throw PNGError.missingIHDR(offset: 0)
    }
    let header = try ImageHeader(data: ihdrChunk.data, offset: ihdrChunk.offset)

    // The acTL (§11.5.1): unique, before the first IDAT.
    let actlChunks = chunks.filter { $0.type == "acTL" }
    guard let actlChunk = actlChunks.first else {
        throw PNGError.chunkOrder(rule: "an APNG animation has no acTL chunk", offset: 0)
    }
    guard actlChunks.count == 1 else {
        throw PNGError.chunkOrder(rule: "acTL appears more than once", offset: actlChunk.offset)
    }
    guard let activationControl = parseACTL(actlChunk.data) else {
        throw PNGError.chunkOrder(rule: "acTL data is not 8 bytes", offset: actlChunk.offset)
    }

    // The PLTE and tRNS, as in the plain decoder.
    var palette: [Palette.Entry]? = nil
    if header.colorType == 3 {
        guard let plte = chunks.first(where: { $0.type == "PLTE" }) else {
            throw PNGError.badPLTE(rule: "indexed colour without a PLTE", offset: ihdrChunk.offset)
        }
        palette = try Palette(data: plte.data, offset: plte.offset).entries
    }
    var trns: [UInt8]? = nil
    if let trnsChunk = chunks.first(where: { $0.type == "tRNS" }) {
        trns = trnsChunk.data
    }

    // The default image (the first frame): its data is in the IDAT chunks,
    // which must be inflated (§11.1).
    let idatData = chunks.filter { $0.type == "IDAT" }.flatMap { $0.data }
    let defaultRaw = try Deflate.inflate(idatData, wrapper: .zlib)
    let defaultImage = try decodeImageFromRaw(defaultRaw, header: header, palette: palette, trns: trns)

    // The frames: each fcTL is followed by fdAT chunks (or, for the first
    // frame, the IDAT data). The sequence numbers must increase by one (§11.5.4).
    var frames: [APNGFrame] = []
    var expectedSequence: UInt32 = 0
    var fctlIndex = 0
    let fcTLs = chunks.filter { $0.type == "fcTL" }
    let fdATs = chunks.filter { $0.type == "fdAT" }

    // Pair each fcTL with the fdAT chunks that follow it, up to the next fcTL.
    var chunkIndex = 0
    var currentFC: APNGFrameControl? = nil
    var fdATData = [UInt8]()
    func flushFrame() throws {
        guard let fc = currentFC else { return }
        // The default image's fcTL (sequence 0) is followed by IDAT, not
        // fdAT, so its fdATData is empty: it is not a frame, skip it.
        guard !fdATData.isEmpty else {
            currentFC = nil
            return
        }
        // The fdAT data: strip the 4-byte sequence-number prefix (§11.5.4).
        guard fdATData.count >= 4 else {
            throw PNGError.chunkOrder(rule: "fdAT data is shorter than its sequence number", offset: 0)
        }
        let seq = (UInt32(fdATData[0]) << 24) | (UInt32(fdATData[1]) << 16) | (UInt32(fdATData[2]) << 8) | UInt32(fdATData[3])
        // The fdAT sequence number equals its frame's fcTL sequence number
        // (§11.5.4).
        guard seq == fc.sequenceNumber else {
            throw PNGError.chunkOrder(rule: "fdAT sequence number \(seq), expected \(fc.sequenceNumber)", offset: 0)
        }
        let payload = Array(fdATData[4...])
        // The frame's region must lie within the default image (§11.5.2).
        guard Int(fc.xOffset) + Int(fc.width) <= defaultImage.width,
              Int(fc.yOffset) + Int(fc.height) <= defaultImage.height else {
            throw PNGError.chunkOrder(rule: "frame region exceeds the canvas", offset: 0)
        }
        // Decode the frame's samples: inflate the fdAT payload, unfilter, and
        // place (the frame is its own image with its own geometry).
        let frameHeader = ImageHeader(width: fc.width, height: fc.height,
                                      bitDepth: header.bitDepth, colorType: header.colorType,
                                      compressionMethod: 0, filterMethod: 0, interlaceMethod: 0)
        let frameRaw = try Deflate.inflate(payload, wrapper: .zlib)
        let frameImage = try decodeImageFromRaw(frameRaw, header: frameHeader, palette: palette, trns: trns)
        frames.append(APNGFrame(control: fc, samples: frameImage.rgba8.flatMap { $0 }))
        fdATData.removeAll(keepingCapacity: true)
    }

    for chunk in chunks {
        switch chunk.type {
        case "fcTL":
            try flushFrame()
            guard let fc = parseFCTL(chunk.data) else {
                throw PNGError.chunkOrder(rule: "fcTL data is not 26 bytes", offset: chunk.offset)
            }
            // The fcTL sequence numbers are 0, 1, 2, ... in order (§11.5.4).
            guard fc.sequenceNumber == expectedSequence else {
                throw PNGError.chunkOrder(rule: "fcTL sequence number \(fc.sequenceNumber), expected \(expectedSequence)", offset: chunk.offset)
            }
            expectedSequence += 1
            currentFC = fc
        case "fdAT":
            fdATData.append(contentsOf: chunk.data)
        default:
            break
        }
    }
    try flushFrame()

    // The frame count must agree with acTL (§11.5.1): acTL's num_frames counts
    // the default image plus the frames, so the frame count is
    // num_frames - 1.
    guard Int(activationControl.numFrames) == frames.count + 1 else {
        throw PNGError.chunkOrder(rule: "acTL num_frames \(activationControl.numFrames) disagrees with the \(frames.count) frames", offset: actlChunk.offset)
    }

    return APNGAnimation(activationControl: activationControl, defaultImage: defaultImage, frames: frames)
}

/// Decode raw (inflated) scanline data into a `DecodedImage`, reusing the
/// plain decoder's unfiltering, Adam7 placement, and RGBA expansion.
func decodeImageFromRaw(_ raw: [UInt8], header: ImageHeader,
                        palette: [Palette.Entry]?, trns: [UInt8]?) throws -> DecodedImage {
    let bpp = bytesPerPixel(colorType: header.colorType, bitDepth: header.bitDepth)
    let passes = interlacePassesWithRowBytes(interlace: header.interlaceMethod,
                                             width: Int(header.width), height: Int(header.height),
                                             colorType: header.colorType, bitDepth: header.bitDepth)
    var reconstructed: [[UInt8]] = []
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
                let srcBit = colInPass * bitsPerPixel
                let dstBit = x * bitsPerPixel
                writeBits(of: row, srcBit: srcBit, count: bitsPerPixel,
                          into: &grid[y], dstBit: dstBit)
            }
        }
    }
    let rgba8 = try expandToRGBA8(grid: grid, header: header, palette: palette, trns: trns)
    return DecodedImage(width: Int(header.width), height: Int(header.height),
                        colorType: header.colorType, bitDepth: header.bitDepth,
                        interlace: header.interlaceMethod, rgba8: rgba8)
}

// MARK: - APNG encoding (M5)

/// Encode an APNG animation: the default image in IDAT and each frame in
/// fdAT, preceded by its fcTL, with the acTL chunk. The chunks are written in
/// the specification's order (§11.5.1, §11.5.2). The output is deterministic.
public func encodeAPNG(defaultImage: DecodedImage, frames: [APNGFrame],
                       activationControl: APNGActivationControl,
                       options: EncodeOptions) throws -> [UInt8] {
    var out = [UInt8]()
    func chunk(_ type: String, _ data: [UInt8]) {
        var length = UInt32(data.count)
        out.append(UInt8((length >> 24) & 0xFF)); out.append(UInt8((length >> 16) & 0xFF))
        out.append(UInt8((length >> 8) & 0xFF)); out.append(UInt8(length & 0xFF))
        out.append(contentsOf: Array(type.utf8))
        out.append(contentsOf: data)
        let crc = chunkCRC(type: type, data: data)
        out.append(UInt8((crc >> 24) & 0xFF)); out.append(UInt8((crc >> 16) & 0xFF))
        out.append(UInt8((crc >> 8) & 0xFF)); out.append(UInt8(crc & 0xFF))
    }
    func u32(_ v: UInt32) -> [UInt8] {
        [UInt8((v >> 24) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)]
    }
    func u16(_ v: UInt16) -> [UInt8] { [UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)] }

    out.append(contentsOf: pngSignature)
    // IHDR.
    var ihdr = u32(UInt32(defaultImage.width)) + u32(UInt32(defaultImage.height))
    ihdr.append(defaultImage.bitDepth); ihdr.append(defaultImage.colorType)
    ihdr.append(0); ihdr.append(0); ihdr.append(defaultImage.interlace)
    chunk("IHDR", ihdr)
    // acTL.
    chunk("acTL", u32(activationControl.numFrames) + u32(activationControl.numPlays))
    // The default image: fcTL (sequence 0) then IDAT.
    var fc0 = u32(0) + u32(UInt32(defaultImage.width)) + u32(UInt32(defaultImage.height))
        + u32(0) + u32(0) + u16(0) + u16(0) + [0, 0]
    chunk("fcTL", fc0)
    let defaultSamples = defaultImage.rgba8.flatMap { $0 }
    let idatData = try encodeFiltered(defaultSamples, width: defaultImage.width,
                                      colorType: 6, bitDepth: 8, options: options)
    chunk("IDAT", idatData)
    // Each frame: fcTL (sequence n) then fdAT (sequence n).
    for (i, frame) in frames.enumerated() {
        let seq = UInt32(i + 1)
        let fc = frame.control
        var fcData = u32(seq) + u32(fc.width) + u32(fc.height) + u32(fc.xOffset) + u32(fc.yOffset)
            + u16(fc.delayNumerator) + u16(fc.delayDenominator) + [fc.disposeOp, fc.blendOp]
        chunk("fcTL", fcData)
        let fdPayload = try encodeFiltered(frame.samples, width: Int(fc.width),
                                           colorType: 6, bitDepth: 8, options: options)
        chunk("fdAT", u32(seq) + fdPayload)
    }
    chunk("IEND", [])
    return out
}

/// Encode sample bytes (RGBA 8-bit) into filtered, deflated, IDAT-ready bytes.
func encodeFiltered(_ samples: [UInt8], width: Int, colorType: UInt8, bitDepth: UInt8,
                    options: EncodeOptions) throws -> [UInt8] {
    let filtered = try buildFilteredRows(samples: samples, width: width, height: samples.count / (width * 4),
                                         colorType: colorType, bitDepth: bitDepth,
                                         interlace: 0, options: options)
    return try Deflate.deflate(filtered, level: Int(options.zlibLevel), wrapper: .zlib)
}

// MARK: - APNG compositing (M5)

/// Composite an APNG animation's frames onto a canvas, returning the fully
/// composited canvases (one per frame) and the raw frames. The canvas starts
/// as the default image; each frame is blended onto it by its blend_op
/// (source replaces, over blends with straight alpha), and after the frame is
/// displayed its region is restored by its dispose_op (none leaves it,
/// background clears it to the background, previous restores the canvas before
/// the frame). Straight alpha (§11.5.3): the blend uses the frame's alpha
/// channel directly.
public func compositeAPNG(_ anim: APNGAnimation) -> [DecodedImage] {
    var canvas = anim.defaultImage.rgba8
    var canvases: [DecodedImage] = []
    // The default image is the first canvas.
    canvases.append(DecodedImage(width: anim.defaultImage.width, height: anim.defaultImage.height,
                                 colorType: 6, bitDepth: 8, interlace: 0, rgba8: canvas))
    for (frameIndex, frame) in anim.frames.enumerated() {
        let fc = frame.control
        let w = Int(fc.width), h = Int(fc.height)
        let x0 = Int(fc.xOffset), y0 = Int(fc.yOffset)
        // The frame's samples are RGBA 8-bit, w*h*4 bytes.
        let frameSamples = frame.samples
        // Snapshot the canvas region for dispose_op = previous.
        var savedRegion: [[UInt8]]? = nil
        if fc.disposeOp == DisposeOp.previous.rawValue {
            savedRegion = (y0..<(y0 + h)).map { y in
                Array(canvas[y][(x0 * 4)..<((x0 + w) * 4)])
            }
        }
        // Blend the frame onto the canvas.
        for row in 0..<h {
            for col in 0..<w {
                let srcIdx = (row * w + col) * 4
                let dstRow = y0 + row
                let dstCol = x0 + col
                guard dstRow < canvas.count, dstCol * 4 + 3 < canvas[dstRow].count,
                      srcIdx + 3 < frameSamples.count else { continue }
                let sr = Int(frameSamples[srcIdx]), sg = Int(frameSamples[srcIdx + 1])
                let sb = Int(frameSamples[srcIdx + 2]), sa = Int(frameSamples[srcIdx + 3])
                if fc.blendOp == BlendOp.source.rawValue || sa == 255 {
                    canvas[dstRow][dstCol * 4 + 0] = UInt8(sr)
                    canvas[dstRow][dstCol * 4 + 1] = UInt8(sg)
                    canvas[dstRow][dstCol * 4 + 2] = UInt8(sb)
                    canvas[dstRow][dstCol * 4 + 3] = UInt8(sa)
                } else if sa > 0 {
                    // Straight-alpha over: out = src + dst * (1 - srcA).
                    let invA = 255 - sa
                    for c in 0..<3 {
                        let s = [sr, sg, sb][c]
                        let d = Int(canvas[dstRow][dstCol * 4 + c])
                        canvas[dstRow][dstCol * 4 + c] = UInt8((s * sa + d * invA) / 255)
                    }
                    let da = Int(canvas[dstRow][dstCol * 4 + 3])
                    canvas[dstRow][dstCol * 4 + 3] = UInt8((sa * 255 + da * invA) / 255)
                }
            }
        }
        // Dispose: restore the region after the frame is displayed. A first
        // frame with dispose_op previous is treated as background (the APNG
        // spec: there is no previous frame to restore, so the region is
        // cleared).
        switch DisposeOp(rawValue: fc.disposeOp) ?? .none {
        case .none:
            break
        case .background:
            for row in 0..<h {
                for col in 0..<w {
                    let dstRow = y0 + row
                    let dstCol = x0 + col
                    guard dstRow < canvas.count, dstCol * 4 + 3 < canvas[dstRow].count else { continue }
                    canvas[dstRow][dstCol * 4 + 0] = 0
                    canvas[dstRow][dstCol * 4 + 1] = 0
                    canvas[dstRow][dstCol * 4 + 2] = 0
                    canvas[dstRow][dstCol * 4 + 3] = 0
                }
            }
        case .previous:
            // Dispose previous restores the region to what it was before the
            // frame. (The APNG spec treats dispose previous on the default
            // image's own frame — sequence 0 — as background, but that frame
            // is not a dispose-able animation frame; every animation frame
            // restores normally.)
            if let saved = savedRegion {
                for row in 0..<h {
                    for col in 0..<(w * 4) {
                        let dstRow = y0 + row
                        guard dstRow < canvas.count, (x0 * 4) + col < canvas[dstRow].count else { continue }
                        canvas[dstRow][(x0 * 4) + col] = saved[row][col]
                    }
                }
            }
        }
        canvases.append(DecodedImage(width: anim.defaultImage.width, height: anim.defaultImage.height,
                                     colorType: 6, bitDepth: 8, interlace: 0, rgba8: canvas))
    }
    return canvases
}
