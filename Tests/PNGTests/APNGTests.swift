// M5 unit tests: the APNG additions (acTL, fcTL, fdAT) decode into a frame
// list, the sequence-number and region checks fire, and the frames composite
// onto the canvas. Each test cites the APNG specification section it covers.

import XCTest
import Deflate
@testable import PNG

final class APNGTests: XCTestCase {
    /// Build an APNG file from a default image and a list of frames. Each
    /// frame is (fcTL fields, sample bytes). The default image's data goes in
    /// IDAT; each frame's data goes in fdAT, preceded by its fcTL.
    private func makeAPNG(width: UInt32, height: UInt32, colorType: UInt8, bitDepth: UInt8,
                          defaultSamples: [UInt8],
                          frames: [(xOffset: UInt32, yOffset: UInt32, w: UInt32, h: UInt32,
                                    delayNum: UInt16, delayDen: UInt16, dispose: UInt8, blend: UInt8,
                                    samples: [UInt8])]) throws -> [UInt8] {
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
        var ihdr = u32(width) + u32(height)
        ihdr.append(bitDepth); ihdr.append(colorType); ihdr.append(0); ihdr.append(0); ihdr.append(0)
        chunk("IHDR", ihdr)
        // acTL: num_frames = frames.count + 1 (the default image is frame 0),
        // num_plays = 0 (forever).
        chunk("acTL", u32(UInt32(frames.count + 1)) + u32(0))
        // The default image: one fcTL (sequence 0) then IDAT. The IDAT holds
        // filtered scanlines (§9.2): each row is a filter byte plus the row's
        // samples. Here every row uses the None filter.
        var fc0 = u32(0) + u32(width) + u32(height) + u32(0) + u32(0) + u16(10) + u16(1) + [0, 0]
        chunk("fcTL", fc0)
        let idat = try Deflate.deflate(filteredRows(defaultSamples, width: Int(width),
                                                    colorType: colorType, bitDepth: bitDepth,
                                                    filter: .none),
                                       level: 6, wrapper: .zlib)
        chunk("IDAT", idat)
        // Each frame: an fcTL (sequence n) then fdAT (sequence n, with the
        // 4-byte sequence prefix). The fdAT payload is filtered scanlines too.
        for (i, f) in frames.enumerated() {
            let seq = UInt32(i + 1)
            var fc = u32(seq) + u32(f.w) + u32(f.h) + u32(f.xOffset) + u32(f.yOffset)
                + u16(f.delayNum) + u16(f.delayDen) + [f.dispose, f.blend]
            chunk("fcTL", fc)
            let fdPayload = try Deflate.deflate(
                filteredRows(f.samples, width: Int(f.w),
                             colorType: colorType, bitDepth: bitDepth,
                             filter: .none),
                level: 6, wrapper: .zlib)
            let fd = u32(seq) + fdPayload
            chunk("fdAT", fd)
        }
        chunk("IEND", [])
        return out
    }

    /// Filter a sample buffer into scanlines: each row is a filter byte plus
    /// the row's samples, using the given filter (§9.2).
    private func filteredRows(_ samples: [UInt8], width: Int, colorType: UInt8,
                              bitDepth: UInt8, filter: PNGFilter) -> [UInt8] {
        let bpp = bytesPerPixel(colorType: colorType, bitDepth: bitDepth)
        let rowBytes = width * bpp
        var out = [UInt8]()
        var previous = [UInt8](repeating: 0, count: rowBytes)
        var y = 0
        while y * rowBytes < samples.count {
            let start = y * rowBytes
            let row = Array(samples[start..<min(start + rowBytes, samples.count)])
            out.append(filter.rawValue)
            out.append(contentsOf: applyFilter(filter, row: row, previous: previous, bpp: bpp))
            previous = row
            y += 1
        }
        return out
    }

    /// A simple RGBA sample buffer of the given size, all opaque white.
    private func whiteRGBA(width: Int, height: Int) -> [UInt8] {
        var out = [UInt8]()
        out.reserveCapacity(width * height * 4)
        for _ in 0..<(width * height) { out.append(contentsOf: [255, 255, 255, 255]) }
        return out
    }

    /// §11.5.1: a valid APNG decodes into an animation with the right frame
    /// count and the default image. The helper emits the default image's fcTL,
    /// so the default image is frame 0 and part of the animation.
    func testDecodeAPNG() throws {
        let png = try makeAPNG(width: 4, height: 4, colorType: 6, bitDepth: 8,
                               defaultSamples: whiteRGBA(width: 4, height: 4),
                               frames: [])
        let anim = try decodeAPNG(png)
        XCTAssertEqual(anim.activationControl.numFrames, 1)
        XCTAssertEqual(anim.activationControl.numPlays, 0)
        XCTAssertEqual(anim.defaultImage.width, 4)
        XCTAssertEqual(anim.defaultImage.height, 4)
        XCTAssertEqual(anim.defaultImageIsFrame, true)
        // The default image is frame 0.
        XCTAssertEqual(anim.frames.count, 1)
        XCTAssertEqual(anim.frames[0].control.sequenceNumber, 0)
    }

    /// §11.5.2: a frame's region and delay are parsed from its fcTL. The
    /// helper's default image is frame 0; the red frame is frame 1.
    func testFrameRegionAndDelay() throws {
        var frameSamples = whiteRGBA(width: 2, height: 2)
        // Paint the frame red.
        for i in stride(from: 0, to: frameSamples.count, by: 4) {
            frameSamples[i] = 255; frameSamples[i + 1] = 0; frameSamples[i + 2] = 0; frameSamples[i + 3] = 255
        }
        let png = try makeAPNG(width: 4, height: 4, colorType: 6, bitDepth: 8,
                               defaultSamples: whiteRGBA(width: 4, height: 4),
                               frames: [(xOffset: 1, yOffset: 1, w: 2, h: 2,
                                         delayNum: 25, delayDen: 100, dispose: 1, blend: 0,
                                         samples: frameSamples)])
        let anim = try decodeAPNG(png)
        // Frame 0 is the default image; the red frame is frame 1.
        XCTAssertEqual(anim.frames.count, 2)
        let fc = anim.frames[1].control
        XCTAssertEqual(fc.xOffset, 1)
        XCTAssertEqual(fc.yOffset, 1)
        XCTAssertEqual(fc.width, 2)
        XCTAssertEqual(fc.height, 2)
        XCTAssertEqual(fc.delayNumerator, 25)
        XCTAssertEqual(fc.delayDenominator, 100)
        XCTAssertEqual(fc.disposeOp, 1)
        XCTAssertEqual(fc.blendOp, 0)
    }

    /// §11.5.4: a frame's sequence number that does not follow the previous one
    /// is rejected.
    func testBadSequenceNumber() throws {
        // Build a valid APNG, then corrupt the fdAT sequence number.
        var png = try makeAPNG(width: 4, height: 4, colorType: 6, bitDepth: 8,
                               defaultSamples: whiteRGBA(width: 4, height: 4),
                               frames: [(xOffset: 0, yOffset: 0, w: 4, h: 4,
                                         delayNum: 1, delayDen: 1, dispose: 0, blend: 0,
                                         samples: whiteRGBA(width: 4, height: 4))])
        // Find the fdAT chunk and bump its sequence number by 1.
        var i = 8
        while i + 8 <= png.count {
            let length = Int(png[i]) << 24 | Int(png[i + 1]) << 16 | Int(png[i + 2]) << 8 | Int(png[i + 3])
            let type = String(decoding: png[(i + 4)..<(i + 8)], as: UTF8.self)
            if type == "fdAT" {
                // The sequence number is the first 4 bytes of the data.
                png[i + 8] = (png[i + 8] & 0xFF) + 1
                break
            }
            i += 12 + length
        }
        XCTAssertThrowsError(try decodeAPNG(png), "a bad fdAT sequence number must be rejected")
    }

    /// §11.5.2: a frame region that exceeds the canvas is rejected.
    func testRegionExceedsCanvas() throws {
        XCTAssertThrowsError(try makeAPNGandDecode(width: 4, height: 4,
                                                   frameW: 8, frameH: 4),
                             "a frame region exceeding the canvas must be rejected")
    }

    private func makeAPNGandDecode(width: UInt32, height: UInt32, frameW: UInt32, frameH: UInt32) throws -> APNGAnimation {
        let png = try makeAPNG(width: width, height: height, colorType: 6, bitDepth: 8,
                               defaultSamples: whiteRGBA(width: Int(width), height: Int(height)),
                               frames: [(xOffset: 0, yOffset: 0, w: frameW, h: frameH,
                                         delayNum: 1, delayDen: 1, dispose: 0, blend: 0,
                                         samples: whiteRGBA(width: Int(frameW), height: Int(frameH)))])
        return try decodeAPNG(png)
    }

    /// §11.5: an APNG round trip: encode an animation, decode it back, and the
    /// frames and their controls are preserved.
    func testAPNGRoundTrip() throws {
        var frameSamples = whiteRGBA(width: 2, height: 2)
        for i in stride(from: 0, to: frameSamples.count, by: 4) {
            frameSamples[i] = 255; frameSamples[i + 1] = 0; frameSamples[i + 2] = 0; frameSamples[i + 3] = 255
        }
        let frame = APNGFrame(control: APNGFrameControl(sequenceNumber: 1, width: 2, height: 2,
                                                        xOffset: 1, yOffset: 1, delayNumerator: 25,
                                                        delayDenominator: 100, disposeOp: 1, blendOp: 0),
                              samples: frameSamples)
        let anim = APNGAnimation(activationControl: APNGActivationControl(numFrames: 2, numPlays: 0),
                                 defaultImage: try decodePNG(try makeAPNG(width: 4, height: 4, colorType: 6,
                                                                          bitDepth: 8, defaultSamples: whiteRGBA(width: 4, height: 4), frames: [])),
                                 defaultImageIsFrame: true, frames: [frame])
        let png = try encodeAPNG(defaultImage: anim.defaultImage, frames: anim.frames,
                                 activationControl: anim.activationControl,
                                 defaultImageIsFrame: true, options: EncodeOptions())
        let decoded = try decodeAPNG(png)
        XCTAssertEqual(decoded.activationControl.numFrames, 2)
        XCTAssertEqual(decoded.defaultImageIsFrame, true)
        // The default image is frame 0; the red frame is frame 1.
        XCTAssertEqual(decoded.frames.count, 2)
        XCTAssertEqual(decoded.frames[1].control.xOffset, 1)
        XCTAssertEqual(decoded.frames[1].control.yOffset, 1)
        XCTAssertEqual(decoded.frames[1].control.width, 2)
        XCTAssertEqual(decoded.frames[1].control.height, 2)
        XCTAssertEqual(decoded.frames[1].control.delayNumerator, 25)
        XCTAssertEqual(decoded.frames[1].control.disposeOp, 1)
        // The frame's samples survive the round trip.
        XCTAssertEqual(decoded.frames[1].samples, frameSamples)
    }

    /// M9: composite three frames over a known canvas and compare exact pixels
    /// for each dispose and blend pair. The canvas starts as transparent black
    /// (the default image is not part of the animation here); each recorded
    /// canvas shows the frame during its delay, before its dispose operation
    /// runs. The expected pixels are worked out by hand from the rules in
    /// docs/SPEC.md.
    func testCompositeExactPixels() throws {
        // Frame 1: an opaque red 2x2 at (0,0), blend source, dispose none.
        var red = [UInt8]()
        for _ in 0..<4 { red.append(contentsOf: [255, 0, 0, 255]) }
        // Frame 2: a half-transparent green 2x2 at (1,1), blend over, dispose none.
        var green = [UInt8]()
        for _ in 0..<4 { green.append(contentsOf: [0, 255, 0, 128]) }
        // Frame 3: an opaque blue 2x2 at (2,2), blend source, dispose background.
        var blue = [UInt8]()
        for _ in 0..<4 { blue.append(contentsOf: [0, 0, 255, 255]) }

        let defaultImage = try decodePNG(try makeAPNG(width: 4, height: 4, colorType: 6,
                                                      bitDepth: 8, defaultSamples: whiteRGBA(width: 4, height: 4), frames: []))
        let frames = [
            APNGFrame(control: APNGFrameControl(sequenceNumber: 0, width: 2, height: 2, xOffset: 0, yOffset: 0, delayNumerator: 1, delayDenominator: 1, disposeOp: 0, blendOp: 0), samples: red),
            APNGFrame(control: APNGFrameControl(sequenceNumber: 1, width: 2, height: 2, xOffset: 1, yOffset: 1, delayNumerator: 1, delayDenominator: 1, disposeOp: 0, blendOp: 1), samples: green),
            APNGFrame(control: APNGFrameControl(sequenceNumber: 2, width: 2, height: 2, xOffset: 2, yOffset: 2, delayNumerator: 1, delayDenominator: 1, disposeOp: 1, blendOp: 0), samples: blue),
        ]
        let anim = APNGAnimation(activationControl: APNGActivationControl(numFrames: 3, numPlays: 0),
                                 defaultImage: defaultImage, defaultImageIsFrame: false, frames: frames)
        let canvases = compositeAPNG(anim)
        XCTAssertEqual(canvases.count, 3)  // one canvas per frame

        // Canvas 1 (red source at 0,0): the top-left 2x2 is red; the rest is
        // transparent black (the canvas started transparent, the default image
        // is not drawn).
        let c1 = canvases[0].rgba8
        XCTAssertEqual(c1[0][0..<4], [255, 0, 0, 255])
        XCTAssertEqual(c1[0][4..<8], [255, 0, 0, 255])
        XCTAssertEqual(c1[1][0..<4], [255, 0, 0, 255])
        XCTAssertEqual(c1[0][8..<12], [0, 0, 0, 0])

        // Canvas 2 (green over at 1,1): the pixel at (1,1) was red
        // (255,0,0,255); green (0,255,0,128) over it with straight alpha:
        // ao = 128 + (255 * 127)/255 rounded = 255; r = (0*128*255 + 255*255*127)/(255*255)
        // rounded = 127, g = 128, b = 0.
        let c2 = canvases[1].rgba8
        XCTAssertEqual(c2[1][4..<8], [127, 128, 0, 255])

        // Canvas 3 (blue source at 2,2, dispose background): the recorded
        // canvas shows the frame BEFORE its dispose runs, so (2,2) and (3,3)
        // are blue; the dispose clears them only for the next frame.
        let c3 = canvases[2].rgba8
        XCTAssertEqual(c3[2][8..<12], [0, 0, 255, 255])  // (2,2) blue, shown
        XCTAssertEqual(c3[3][12..<16], [0, 0, 255, 255])  // (3,3) blue, shown
    }

    /// §11.5.3: compositing blends a frame onto the canvas with straight alpha.
    /// A half-transparent red frame over a white canvas (the default image is
    /// part of the animation, so it is the first frame) yields a pink canvas.
    func testCompositeBlend() throws {
        // A 2x2 frame, half-transparent red, at (0,0).
        var frameSamples = [UInt8]()
        for _ in 0..<4 { frameSamples.append(contentsOf: [255, 0, 0, 128]) }
        let whiteSamples = whiteRGBA(width: 4, height: 4)
        // The default image (white) is frame 0, part of the animation; the red
        // frame is frame 1.
        let defaultFrame = APNGFrame(control: APNGFrameControl(sequenceNumber: 0, width: 4, height: 4,
                                                               xOffset: 0, yOffset: 0, delayNumerator: 1,
                                                               delayDenominator: 1, disposeOp: 0, blendOp: 0),
                                     samples: whiteSamples)
        let redFrame = APNGFrame(control: APNGFrameControl(sequenceNumber: 1, width: 2, height: 2,
                                                           xOffset: 0, yOffset: 0, delayNumerator: 1,
                                                           delayDenominator: 1, disposeOp: 0, blendOp: 1),
                                 samples: frameSamples)
        let defaultImage = try decodePNG(try makeAPNG(width: 4, height: 4, colorType: 6,
                                                      bitDepth: 8, defaultSamples: whiteSamples, frames: []))
        let anim = APNGAnimation(activationControl: APNGActivationControl(numFrames: 2, numPlays: 0),
                                 defaultImage: defaultImage, defaultImageIsFrame: true,
                                 frames: [defaultFrame, redFrame])
        let canvases = compositeAPNG(anim)
        XCTAssertEqual(canvases.count, 2)  // one canvas per frame
        // The blended pixel at (0,0) in the second canvas: red over white with
        // alpha 128.
        let px = canvases[1].rgba8[0][0..<4]
        XCTAssertEqual(px[0], 255)  // red stays
        XCTAssertLessThan(px[1], 255)  // green drops (white's green blended down)
        XCTAssertLessThan(px[2], 255)  // blue drops
        XCTAssertEqual(px[3], 255)  // alpha stays opaque
    }

    /// §11.5.1: an APNG file with no acTL chunk is rejected (it is not an
    /// APNG animation).
    func testNoACTL() throws {
        // Build a plain PNG (no acTL) and check decodeAPNG rejects it.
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
        out.append(contentsOf: pngSignature)
        var ihdr = [UInt8]()
        ihdr.append(contentsOf: [0, 0, 0, 4, 0, 0, 0, 4, 8, 6, 0, 0, 0])
        chunk("IHDR", ihdr)
        let idat = try Deflate.deflate(whiteRGBA(width: 4, height: 4), level: 6, wrapper: .zlib)
        chunk("IDAT", idat)
        chunk("IEND", [])
        XCTAssertThrowsError(try decodeAPNG(out), "a PNG with no acTL is not an APNG animation")
    }
}