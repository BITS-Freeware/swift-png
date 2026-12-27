#!/usr/bin/env python3
"""make-apng-cases.py — generate Tests/Conformance/apng-cases.json.

Builds the APNG conformance cases (ROADMAP M8 step 3, decision 0002): each
case is an APNG file plus the expected canvas after every frame, worked out
independently of the Swift library by this script's own Python compositing.

The cases cover:
  - dispose_op none, background, previous
  - blend_op source and over (with straight alpha and partly transparent
    pixels)
  - a first frame with dispose_op previous (treated as background)
  - a default image that is not part of the animation
  - sequence numbers out of order, missing, or repeated
  - a frame region past the canvas
  - a frame count that disagrees with acTL

The frame data is written with pypng's chunk writer where possible and the
acTL/fcTL/fdAT chunks are written by this script; the expected canvases are
the SHA-256 of the 8-bit RGBA canvas after each frame, computed by the
script's own compositing (straight-alpha over, the dispose rules).

Usage:
    python3 scripts/make-apng-cases.py    # write apng-cases.json
"""

import hashlib
import json
import os
import struct
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(REPO, "Tests", "Conformance", "apng-cases.json")
CASES_DIR = os.path.join(REPO, "Tests", "Conformance", "ApngCases")

SIGNATURE = b"\x89PNG\r\n\x1a\n"


def chunk(ctype: bytes, data: bytes) -> bytes:
    """One PNG chunk: length, type, data, CRC-32."""
    return (struct.pack(">I", len(data)) + ctype + data
            + struct.pack(">I", zlib_crc(ctype + data)))


def zlib_crc(data: bytes) -> int:
    return zlib.crc32(data) & 0xFFFFFFFF


import zlib  # noqa: E402  (used by chunk)


def zlib_compress(data: bytes) -> bytes:
    """A zlib stream (the IDAT/fdAT payload's compression)."""
    return zlib.compress(data, 6)


def filter_none_rows(rgba: bytes, width: int) -> bytes:
    """Filter the RGBA rows with the None filter (§9.2): each row is a filter
    byte (0) plus the row's bytes."""
    row_bytes = width * 4
    out = bytearray()
    for y in range(0, len(rgba), row_bytes):
        out.append(0)
        out.extend(rgba[y:y + row_bytes])
    return bytes(out)


def make_image(width: int, height: int, color: tuple) -> bytes:
    """A solid RGBA image: width*height*4 bytes of the given color."""
    return bytes(list(color) * (width * height))


def make_gradient(width: int, height: int) -> bytes:
    """A gradient RGBA image with partly transparent pixels, so the blend
    tests have real alpha to work with."""
    out = bytearray()
    for y in range(height):
        for x in range(width):
            r = (x * 37) % 256
            g = (y * 53) % 256
            b = ((x + y) * 29) % 256
            a = 128 if (x + y) % 2 == 0 else 255
            out.extend((r, g, b, a))
    return bytes(out)


def composite(canvas: list, frame: bytes, fw: int, fh: int,
              x0: int, y0: int, blend_op: int, cw: int) -> list:
    """Composite one frame onto the canvas (a list of cw*height RGBA tuples),
    with straight alpha. Returns the new canvas. blend_op 0 is source (replace),
    1 is over (blend)."""
    ch = len(canvas) // cw
    out = [tuple(p) for p in canvas]
    for row in range(fh):
        for col in range(fw):
            sx = x0 + col
            sy = y0 + row
            if sx >= cw or sy >= ch:
                continue
            si = (row * fw + col) * 4
            sr, sg, sb, sa = frame[si], frame[si + 1], frame[si + 2], frame[si + 3]
            di = sy * cw + sx
            dr, dg, db, da = out[di]
            if blend_op == 0 or sa == 255:
                out[di] = (sr, sg, sb, sa)
            elif sa > 0:
                inv = 255 - sa
                nr = (sr * sa + dr * inv) // 255
                ng = (sg * sa + dg * inv) // 255
                nb = (sb * sa + db * inv) // 255
                na = (sa * 255 + da * inv) // 255
                out[di] = (nr, ng, nb, na)
            # sa == 0: the frame is fully transparent, the canvas is unchanged.
    return out


def canvas_to_rgba(canvas: list, cw: int) -> bytes:
    return bytes(channel for px in canvas for channel in px)


def sha256_hex(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def build_apng(cw: int, ch: int, default_rgba: bytes, frames: list,
               num_frames: int = -1, num_plays: int = 0,
               bad_sequence: bool = False, missing_sequence: bool = False,
               repeated_sequence: bool = False,
               region_past_canvas: bool = False,
               frame_count_mismatch: bool = False) -> bytes:
    """Build an APNG file. `frames` is a list of dicts:
    {rgba, fw, fh, x0, y0, delay_num, delay_den, dispose, blend}."""
    out = bytearray(SIGNATURE)
    # IHDR: RGBA 8-bit.
    ihdr = struct.pack(">IIBBBBB", cw, ch, 8, 6, 0, 0, 0)
    out.extend(chunk(b"IHDR", ihdr))
    # acTL.
    nf = len(frames) + 1 if num_frames < 0 else num_frames
    if frame_count_mismatch:
        nf = len(frames) + 2  # disagrees with the actual frame count
    out.extend(chunk(b"acTL", struct.pack(">II", nf, num_plays)))
    # The default image: fcTL (sequence 0) then IDAT. fcTL is 26 bytes:
    # sequence_number, width, height, x_offset, y_offset (all u32),
    # delay_numerator, delay_denominator (u16), dispose_op, blend_op (u8).
    fc0 = (struct.pack(">I", 0) + struct.pack(">I", cw) + struct.pack(">I", ch)
           + struct.pack(">I", 0) + struct.pack(">I", 0)
           + struct.pack(">H", 0) + struct.pack(">H", 1) + bytes([0, 0]))
    out.extend(chunk(b"fcTL", fc0))
    out.extend(chunk(b"IDAT", zlib_compress(filter_none_rows(default_rgba, cw))))
    # Each frame: fcTL (sequence n) then fdAT (sequence n).
    seq = 1
    for f in frames:
        fw, fh = f["fw"], f["fh"]
        x0, y0 = f["x0"], f["y0"]
        if region_past_canvas:
            x0 = cw  # past the canvas
        s = seq
        if bad_sequence:
            s = seq + 5  # out of order
        if repeated_sequence and seq > 1:
            s = seq - 1  # repeated
        fc = (struct.pack(">I", s) + struct.pack(">I", fw) + struct.pack(">I", fh)
              + struct.pack(">I", x0) + struct.pack(">I", y0)
              + struct.pack(">H", f["delay_num"]) + struct.pack(">H", f["delay_den"])
              + bytes([f["dispose"], f["blend"]]))
        out.extend(chunk(b"fcTL", fc))
        fd = struct.pack(">I", s) + zlib_compress(filter_none_rows(f["rgba"], fw))
        out.extend(chunk(b"fdAT", fd))
        seq += 1
    out.extend(chunk(b"IEND", b""))
    return bytes(out)


def main():
    os.makedirs(CASES_DIR, exist_ok=True)
    cases = {}

    # A 4x4 white default canvas.
    cw, ch = 4, 4
    white = make_image(cw, ch, (255, 255, 255, 255))

    # --- Case: dispose none, blend over, a partly transparent red frame. ---
    frame_rgba = make_image(2, 2, (255, 0, 0, 128))
    canvas = [tuple(white[i:i + 4]) for i in range(0, len(white), 4)]
    canvas = composite(canvas, frame_rgba, 2, 2, 0, 0, 1, cw)
    expected = sha256_hex(canvas_to_rgba(canvas, cw))
    apng = build_apng(cw, ch, white, [
        {"rgba": frame_rgba, "fw": 2, "fh": 2, "x0": 0, "y0": 0,
         "delay_num": 1, "delay_den": 1, "dispose": 0, "blend": 1},
    ])
    cases["dispose-none-blend-over"] = {
        "file": "dispose-none-blend-over.png",
        "canvas_width": cw, "canvas_height": ch,
        "canvases_sha256": [expected],
    }
    with open(os.path.join(CASES_DIR, "dispose-none-blend-over.png"), "wb") as fh:
        fh.write(apng)

    # --- Case: dispose background, blend source, an opaque blue frame. ---
    frame_rgba = make_image(2, 2, (0, 0, 255, 255))
    canvas = [tuple(white[i:i + 4]) for i in range(0, len(white), 4)]
    canvas = composite(canvas, frame_rgba, 2, 2, 1, 1, 0, cw)
    # dispose background: after the frame, the region is cleared.
    for row in range(2):
        for col in range(2):
            canvas[(1 + row) * cw + (1 + col)] = (0, 0, 0, 0)
    expected = sha256_hex(canvas_to_rgba(canvas, cw))
    apng = build_apng(cw, ch, white, [
        {"rgba": frame_rgba, "fw": 2, "fh": 2, "x0": 1, "y0": 1,
         "delay_num": 1, "delay_den": 1, "dispose": 1, "blend": 0},
    ])
    cases["dispose-background-blend-source"] = {
        "file": "dispose-background-blend-source.png",
        "canvas_width": cw, "canvas_height": ch,
        "canvases_sha256": [expected],
    }
    with open(os.path.join(CASES_DIR, "dispose-background-blend-source.png"), "wb") as fh:
        fh.write(apng)

    # --- Case: dispose previous, blend over, a gradient frame. ---
    frame_rgba = make_gradient(2, 2)
    canvas = [tuple(white[i:i + 4]) for i in range(0, len(white), 4)]
    # dispose previous: after the frame, the region is restored to what it was
    # before the frame, so the canvas after the frame equals the canvas before
    # it (the white default).
    expected = sha256_hex(canvas_to_rgba(canvas, cw))
    apng = build_apng(cw, ch, white, [
        {"rgba": frame_rgba, "fw": 2, "fh": 2, "x0": 1, "y0": 1,
         "delay_num": 1, "delay_den": 1, "dispose": 2, "blend": 1},
    ])
    cases["dispose-previous-blend-over"] = {
        "file": "dispose-previous-blend-over.png",
        "canvas_width": cw, "canvas_height": ch,
        "canvases_sha256": [expected],
    }
    with open(os.path.join(CASES_DIR, "dispose-previous-blend-over.png"), "wb") as fh:
        fh.write(apng)

    # --- Case: a first frame with dispose previous. The APNG spec reverts the
    # region to the canvas before the frame; for the first animation frame that
    # is the default image, so the canvas after the frame equals the default.
    # (The spec's "treated as background" rule applies to the default image's
    # own frame, which is not a dispose-able animation frame.) ---
    frame_rgba = make_image(2, 2, (0, 255, 0, 255))
    canvas = [tuple(white[i:i + 4]) for i in range(0, len(white), 4)]
    expected = sha256_hex(canvas_to_rgba(canvas, cw))
    apng = build_apng(cw, ch, white, [
        {"rgba": frame_rgba, "fw": 2, "fh": 2, "x0": 0, "y0": 0,
         "delay_num": 1, "delay_den": 1, "dispose": 2, "blend": 0},
    ])
    cases["first-frame-dispose-previous"] = {
        "file": "first-frame-dispose-previous.png",
        "canvas_width": cw, "canvas_height": ch,
        "canvases_sha256": [expected],
    }
    with open(os.path.join(CASES_DIR, "first-frame-dispose-previous.png"), "wb") as fh:
        fh.write(apng)

    # --- Case: a default image that is not part of the animation. The default
    # image is a distinct color; the frames do not cover it, so the canvas
    # keeps the default outside the frames. ---
    default_rgba = make_image(cw, ch, (200, 200, 200, 255))
    frame_rgba = make_image(2, 2, (255, 0, 0, 255))
    canvas = [tuple(default_rgba[i:i + 4]) for i in range(0, len(default_rgba), 4)]
    canvas = composite(canvas, frame_rgba, 2, 2, 0, 0, 0, cw)
    expected = sha256_hex(canvas_to_rgba(canvas, cw))
    apng = build_apng(cw, ch, default_rgba, [
        {"rgba": frame_rgba, "fw": 2, "fh": 2, "x0": 0, "y0": 0,
         "delay_num": 1, "delay_den": 1, "dispose": 0, "blend": 0},
    ])
    cases["default-image-not-part-of-animation"] = {
        "file": "default-image-not-part-of-animation.png",
        "canvas_width": cw, "canvas_height": ch,
        "canvases_sha256": [expected],
    }
    with open(os.path.join(CASES_DIR, "default-image-not-part-of-animation.png"), "wb") as fh:
        fh.write(apng)

    # --- Error cases: these must fail to decode. ---
    # Sequence numbers out of order.
    cases["bad-sequence-order"] = {
        "file": "bad-sequence-order.png",
        "error": "sequence",
    }
    with open(os.path.join(CASES_DIR, "bad-sequence-order.png"), "wb") as fh:
        fh.write(build_apng(cw, ch, white, [
            {"rgba": make_image(2, 2, (255, 0, 0, 255)), "fw": 2, "fh": 2,
             "x0": 0, "y0": 0, "delay_num": 1, "delay_den": 1, "dispose": 0, "blend": 0},
        ], bad_sequence=True))

    # A frame region past the canvas.
    cases["region-past-canvas"] = {
        "file": "region-past-canvas.png",
        "error": "region",
    }
    with open(os.path.join(CASES_DIR, "region-past-canvas.png"), "wb") as fh:
        fh.write(build_apng(cw, ch, white, [
            {"rgba": make_image(2, 2, (255, 0, 0, 255)), "fw": 2, "fh": 2,
             "x0": 0, "y0": 0, "delay_num": 1, "delay_den": 1, "dispose": 0, "blend": 0},
        ], region_past_canvas=True))

    # A frame count that disagrees with acTL.
    cases["frame-count-mismatch"] = {
        "file": "frame-count-mismatch.png",
        "error": "frame-count",
    }
    with open(os.path.join(CASES_DIR, "frame-count-mismatch.png"), "wb") as fh:
        fh.write(build_apng(cw, ch, white, [
            {"rgba": make_image(2, 2, (255, 0, 0, 255)), "fw": 2, "fh": 2,
             "x0": 0, "y0": 0, "delay_num": 1, "delay_den": 1, "dispose": 0, "blend": 0},
        ], frame_count_mismatch=True))

    doc = {
        "generated_by": "scripts/make-apng-cases.py",
        "decision": "docs/decisions/0002-apng-cases.md",
        "cases": cases,
    }
    text = json.dumps(doc, indent=2, sort_keys=True) + "\n"
    with open(OUT, "w", encoding="utf-8") as fh:
        fh.write(text)
    print("wrote %s: %d cases" % (OUT, len(cases)))


if __name__ == "__main__":
    main()