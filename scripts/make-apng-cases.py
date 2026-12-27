#!/usr/bin/env python3
"""make-apng-cases.py — generate Tests/Conformance/apng-cases.json.

Builds the APNG conformance cases (ROADMAP M9, decision 0002): each case is an
APNG file plus the expected canvas shown during every frame's delay, worked
out independently of the Swift library by this script's own compositing,
written from the APNG specification's rules in this script's own words.

The compositing rules this script implements (from the specification, not from
APNG.swift):

- The output buffer starts as fully transparent black at the start of each
  play. The default image is the animation's first frame only when an fcTL
  comes before the first IDAT; then it is composited like any frame, with its
  own dispose and blend operations. When it is not part of the animation it is
  never drawn.
- A frame is rendered (blended onto the canvas by its blend_op), shown for its
  delay — that is the canvas recorded for it — and only then disposed, before
  the next frame is rendered. So each recorded canvas shows the frame, before
  its dispose operation runs.
- blend_op `source` (0): the frame's samples replace the canvas in its region,
  alpha included. blend_op `over` (1): straight alpha, where the output alpha
  is `as + ad * (1 - as)` and each color is
  `(Cs * as + Cd * ad * (1 - as)) / ao` (zero when `ao` is zero), rounded to
  nearest (docs/SPEC.md).
- dispose_op `none` (0): the canvas is unchanged. `background` (1): the
  frame's region is cleared to transparent black. `previous` (2): the region is
  restored to the canvas as it was before the frame. A first frame with
  dispose_op `previous` is treated as `background` (there is no previous frame
  to restore).

The cases cover: three-frame dispose cases (so a dispose operation is observed
by a later frame), a default image that is part of the animation and one that
is not, sequence numbers out of order, missing, and repeated, a frame region
past the canvas, a frame count that disagrees with acTL, and a frame drawn
over a partly transparent canvas.

Usage:
    python3 scripts/make-apng-cases.py    # write apng-cases.json
"""

import hashlib
import json
import os
import struct
import sys
import zlib

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(REPO, "Tests", "Conformance", "apng-cases.json")
CASES_DIR = os.path.join(REPO, "Tests", "Conformance", "ApngCases")

SIGNATURE = b"\x89PNG\r\n\x1a\n"


def chunk(ctype: bytes, data: bytes) -> bytes:
    """One PNG chunk: length, type, data, CRC-32."""
    return (struct.pack(">I", len(data)) + ctype + data
            + struct.pack(">I", zlib.crc32(ctype + data) & 0xFFFFFFFF))


def zlib_compress(data: bytes) -> bytes:
    """A zlib stream (the IDAT/fdAT payload's compression)."""
    return zlib.compress(data, 6)


def filter_none_rows(rgba: bytes, width: int) -> bytes:
    """Filter the RGBA rows with the None filter: each row is a filter byte
    (0) plus the row's bytes."""
    row_bytes = width * 4
    out = bytearray()
    for y in range(0, len(rgba), row_bytes):
        out.append(0)
        out.extend(rgba[y:y + row_bytes])
    return bytes(out)


def solid(width: int, height: int, color) -> bytes:
    """A solid RGBA image: width*height*4 bytes of the given (r, g, b, a)."""
    return bytes(list(color) * (width * height))


def round_div(n: int, d: int) -> int:
    """Round n / d to nearest (docs/SPEC.md): (n + d/2) / d with integers."""
    return (n + d // 2) // d


def blend_over(canvas: list, frame: bytes, fw: int, fh: int,
               x0: int, y0: int, cw: int, ch: int) -> list:
    """Blend one frame onto the canvas with straight alpha (blend_op over).

    The output alpha is as + ad * (1 - as); each color is
    (Cs * as + Cd * ad * (1 - as)) / ao, zero when ao is zero. Rounded to
    nearest. The canvas is a list of cw*ch (r, g, b, a) tuples.
    """
    out = [tuple(px) for px in canvas]
    for row in range(fh):
        for col in range(fw):
            sx, sy = x0 + col, y0 + row
            if sx >= cw or sy >= ch:
                continue
            si = (row * fw + col) * 4
            cs_r, cs_g, cs_b, as_ = frame[si], frame[si + 1], frame[si + 2], frame[si + 3]
            di = sy * cw + sx
            cd_r, cd_g, cd_b, ad = out[di]
            inv_as = 255 - as_
            ao = as_ + round_div(ad * inv_as, 255)
            if ao == 0:
                out[di] = (0, 0, 0, 0)
            else:
                cr = round_div(cs_r * as_ * 255 + cd_r * ad * inv_as, ao * 255)
                cg = round_div(cs_g * as_ * 255 + cd_g * ad * inv_as, ao * 255)
                cb = round_div(cs_b * as_ * 255 + cd_b * ad * inv_as, ao * 255)
                out[di] = (cr, cg, cb, ao)
    return out


def blend_source(canvas: list, frame: bytes, fw: int, fh: int,
                 x0: int, y0: int, cw: int, ch: int) -> list:
    """The frame's samples replace the canvas in its region (blend_op source)."""
    out = [tuple(px) for px in canvas]
    for row in range(fh):
        for col in range(fw):
            sx, sy = x0 + col, y0 + row
            if sx >= cw or sy >= ch:
                continue
            si = (row * fw + col) * 4
            out[sy * cw + sx] = (frame[si], frame[si + 1], frame[si + 2], frame[si + 3])
    return out


def composite(canvas: list, frame: dict, cw: int, ch: int) -> list:
    """Render one frame onto the canvas (blend only; disposal is separate)."""
    fw, fh = frame["fw"], frame["fh"]
    x0, y0 = frame["x0"], frame["y0"]
    if frame["blend"] == 0:
        return blend_source(canvas, frame["rgba"], fw, fh, x0, y0, cw, ch)
    return blend_over(canvas, frame["rgba"], fw, fh, x0, y0, cw, ch)


def dispose(canvas: list, frame: dict, saved, cw: int, ch: int,
            is_first: bool) -> list:
    """Apply the frame's dispose_op after its canvas is recorded."""
    fw, fh = frame["fw"], frame["fh"]
    x0, y0 = frame["x0"], frame["y0"]
    out = [tuple(px) for px in canvas]
    if frame["dispose"] == 0:
        return out  # none
    if frame["dispose"] == 1 or (frame["dispose"] == 2 and is_first):
        # background, or previous on a first frame (treated as background):
        # clear the region to transparent black.
        for row in range(fh):
            for col in range(fw):
                sx, sy = x0 + col, y0 + row
                if sx < cw and sy < ch:
                    out[sy * cw + sx] = (0, 0, 0, 0)
        return out
    # previous: restore the saved region.
    if saved is not None:
        for row in range(fh):
            for col in range(fw):
                sx, sy = x0 + col, y0 + row
                if sx < cw and sy < ch:
                    out[sy * cw + sx] = saved[row * fw + col]
    return out


def save_region(canvas: list, frame: dict, cw: int) -> list:
    """Snapshot the canvas region the frame will paint (for dispose previous)."""
    fw, fh = frame["fw"], frame["fh"]
    x0, y0 = frame["x0"], frame["y0"]
    saved = []
    for row in range(fh):
        for col in range(fw):
            sx, sy = x0 + col, y0 + row
            saved.append(canvas[sy * cw + sx] if sx < cw and sy < len(canvas) // cw else (0, 0, 0, 0))
    return saved


def run_animation(cw: int, ch: int, default_image, frames: list,
                 default_is_frame: bool) -> list:
    """Run a whole animation and return the canvas shown during each frame's
    delay. `default_image` is the RGBA bytes of the default image (or None);
    `frames` is the list of frame dicts (each with rgba, fw, fh, x0, y0,
    delay_num, delay_den, dispose, blend)."""
    # The canvas starts as fully transparent black.
    canvas = [(0, 0, 0, 0)] * (cw * ch)
    canvases = []
    # The default image is the first frame when it is part of the animation.
    todo = []
    if default_is_frame and default_image is not None:
        todo.append({"rgba": default_image, "fw": cw, "fh": ch, "x0": 0, "y0": 0,
                     "delay_num": 0, "delay_den": 1, "dispose": 0, "blend": 0})
    todo.extend(frames)
    for index, frame in enumerate(todo):
        is_first = index == 0
        saved = None
        if frame["dispose"] == 2 and not is_first:
            saved = save_region(canvas, frame, cw)
        # Render: blend the frame onto the canvas.
        canvas = composite(canvas, frame, cw, ch)
        # Show: record the canvas during this frame's delay.
        canvases.append([tuple(px) for px in canvas])
        # Dispose: after the frame is shown, restore the canvas.
        canvas = dispose(canvas, frame, saved, cw, ch, is_first)
    return canvases


def canvas_to_rgba(canvas: list) -> bytes:
    return bytes(channel for px in canvas for channel in px)


def sha256_hex(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def build_apng(cw: int, ch: int, default_rgba, frames: list,
               default_is_frame: bool = True, num_frames: int = -1,
               num_plays: int = 0, sequence_fix=None,
               region_past_canvas: bool = False,
               frame_count_mismatch: bool = False) -> bytes:
    """Build an APNG file. `sequence_fix` is an optional callable mapping the
    intended sequence number to the one written (for the bad-sequence cases)."""
    out = bytearray(SIGNATURE)
    # IHDR: RGBA 8-bit.
    ihdr = struct.pack(">IIBBBBB", cw, ch, 8, 6, 0, 0, 0)
    out.extend(chunk(b"IHDR", ihdr))
    # acTL: num_frames counts every frame, including the default image's when
    # it is part of the animation.
    total = len(frames) + (1 if default_is_frame else 0)
    nf = total if num_frames < 0 else num_frames
    if frame_count_mismatch:
        nf = total + 2
    out.extend(chunk(b"acTL", struct.pack(">II", nf, num_plays)))

    def fctl(seq, w, h, x0, y0, delay_num, delay_den, dispose_op, blend_op):
        return (struct.pack(">I", seq) + struct.pack(">I", w) + struct.pack(">I", h)
                + struct.pack(">I", x0) + struct.pack(">I", y0)
                + struct.pack(">H", delay_num) + struct.pack(">H", delay_den)
                + bytes([dispose_op, blend_op]))

    # The default image: when it is part of the animation its fcTL (sequence 0)
    # comes before the IDAT; otherwise there is no fcTL for it.
    if default_is_frame:
        out.extend(chunk(b"fcTL", fctl(0, cw, ch, 0, 0, 0, 1, 0, 0)))
    out.extend(chunk(b"IDAT", zlib_compress(filter_none_rows(default_rgba, cw))))

    # Each frame: fcTL (sequence n) then fdAT (sequence n). The sequence
    # numbers start at 0 when the default image is not part of the animation
    # and at 1 when it is.
    base = 1 if default_is_frame else 0
    for i, f in enumerate(frames):
        seq = base + i
        written = sequence_fix(seq) if sequence_fix else seq
        x0 = cw if region_past_canvas else f["x0"]
        out.extend(chunk(b"fcTL", fctl(written, f["fw"], f["fh"], x0, f["y0"],
                                       f["delay_num"], f["delay_den"],
                                       f["dispose"], f["blend"])))
        fd = struct.pack(">I", written) + zlib_compress(filter_none_rows(f["rgba"], f["fw"]))
        out.extend(chunk(b"fdAT", fd))
    out.extend(chunk(b"IEND", b""))
    return bytes(out)


def main():
    os.makedirs(CASES_DIR, exist_ok=True)
    cases = {}
    cw, ch = 4, 4
    white = solid(cw, ch, (255, 255, 255, 255))

    def frame(rgba, fw, fh, x0, y0, dispose_op, blend_op, delay=(1, 1)):
        return {"rgba": rgba, "fw": fw, "fh": fh, "x0": x0, "y0": y0,
                "delay_num": delay[0], "delay_den": delay[1],
                "dispose": dispose_op, "blend": blend_op}

    def record(name, file_name, canvases, apng):
        cases[name] = {
            "file": file_name,
            "canvas_width": cw, "canvas_height": ch,
            "canvases_sha256": [sha256_hex(canvas_to_rgba(c)) for c in canvases],
        }
        with open(os.path.join(CASES_DIR, file_name), "wb") as fh:
            fh.write(apng)

    red = solid(2, 2, (255, 0, 0, 255))
    green = solid(2, 2, (0, 255, 0, 128))
    blue = solid(2, 2, (0, 0, 255, 255))
    grey = solid(cw, ch, (200, 200, 200, 255))
    half = solid(cw, ch, (255, 255, 255, 128))

    # --- Case: dispose none, three frames so a dispose is observed. Frame 1
    # is an opaque red 2x2 at (0,0); frame 2 is a half-transparent green 2x2 at
    # (1,1); frame 3 is an opaque blue 2x2 at (2,2). All dispose none, so each
    # frame's canvas accumulates. ---
    frames = [frame(red, 2, 2, 0, 0, 0, 0), frame(green, 2, 2, 1, 1, 0, 1),
              frame(blue, 2, 2, 2, 2, 0, 0)]
    canvases = run_animation(cw, ch, white, frames, True)
    apng = build_apng(cw, ch, white, frames, default_is_frame=True)
    record("dispose-none-three-frames", "dispose-none-three-frames.png", canvases, apng)

    # --- Case: dispose background, three frames. Frame 1 is an opaque red 2x2
    # at (0,0) with dispose background, so the region is cleared before frame
    # 2; frame 2 is a half-transparent green 2x2 at (0,0); frame 3 is an
    # opaque blue 2x2 at (2,2). ---
    frames = [frame(red, 2, 2, 0, 0, 1, 0), frame(green, 2, 2, 0, 0, 0, 1),
              frame(blue, 2, 2, 2, 2, 0, 0)]
    canvases = run_animation(cw, ch, white, frames, True)
    apng = build_apng(cw, ch, white, frames, default_is_frame=True)
    record("dispose-background-three-frames", "dispose-background-three-frames.png", canvases, apng)

    # --- Case: dispose previous, three frames. Frame 1 is an opaque red 2x2 at
    # (0,0) with dispose previous, so the region is restored before frame 2;
    # frame 2 is a half-transparent green 2x2 at (1,1); frame 3 is an opaque
    # blue 2x2 at (2,2). ---
    frames = [frame(red, 2, 2, 0, 0, 2, 0), frame(green, 2, 2, 1, 1, 0, 1),
              frame(blue, 2, 2, 2, 2, 0, 0)]
    canvases = run_animation(cw, ch, white, frames, True)
    apng = build_apng(cw, ch, white, frames, default_is_frame=True)
    record("dispose-previous-three-frames", "dispose-previous-three-frames.png", canvases, apng)

    # --- Case: a first frame with dispose previous (treated as background).
    # The default image is NOT part of the animation; the first frame has
    # dispose previous, so its region is cleared. ---
    frames = [frame(red, 2, 2, 0, 0, 2, 0), frame(green, 2, 2, 1, 1, 0, 1)]
    canvases = run_animation(cw, ch, white, frames, False)
    apng = build_apng(cw, ch, white, frames, default_is_frame=False)
    record("first-frame-dispose-previous", "first-frame-dispose-previous.png", canvases, apng)

    # --- Case: a default image that is part of the animation. The default
    # image is a distinct grey; frame 1 is an opaque red 2x2 at (0,0). ---
    frames = [frame(red, 2, 2, 0, 0, 0, 0)]
    canvases = run_animation(cw, ch, grey, frames, True)
    apng = build_apng(cw, ch, grey, frames, default_is_frame=True)
    record("default-image-part-of-animation", "default-image-part-of-animation.png", canvases, apng)

    # --- Case: a default image that is NOT part of the animation. The default
    # image is grey but never drawn; the canvas starts transparent black and
    # frame 1 is an opaque red 2x2 at (0,0). ---
    frames = [frame(red, 2, 2, 0, 0, 0, 0)]
    canvases = run_animation(cw, ch, grey, frames, False)
    apng = build_apng(cw, ch, grey, frames, default_is_frame=False)
    record("default-image-not-part-of-animation", "default-image-not-part-of-animation.png", canvases, apng)

    # --- Case: a frame drawn over a partly transparent canvas. The default
    # image (part of the animation) is half-transparent; frame 1 is an opaque
    # red 2x2 at (0,0) blended over it with straight alpha. ---
    frames = [frame(red, 2, 2, 0, 0, 0, 1)]
    canvases = run_animation(cw, ch, half, frames, True)
    apng = build_apng(cw, ch, half, frames, default_is_frame=True)
    record("blend-over-partly-transparent-canvas", "blend-over-partly-transparent-canvas.png", canvases, apng)

    # --- Error cases: these must fail to decode. ---
    # Sequence numbers out of order.
    cases["bad-sequence-order"] = {"file": "bad-sequence-order.png", "error": "sequence"}
    with open(os.path.join(CASES_DIR, "bad-sequence-order.png"), "wb") as fh:
        fh.write(build_apng(cw, ch, white, [frame(red, 2, 2, 0, 0, 0, 0)],
                             default_is_frame=True, sequence_fix=lambda s: s + 5))

    # Sequence numbers missing (the second frame's fcTL repeats the first's
    # number, so the expected sequence is never seen).
    cases["missing-sequence"] = {"file": "missing-sequence.png", "error": "sequence"}
    with open(os.path.join(CASES_DIR, "missing-sequence.png"), "wb") as fh:
        fh.write(build_apng(cw, ch, white,
                             [frame(red, 2, 2, 0, 0, 0, 0), frame(green, 2, 2, 1, 1, 0, 1)],
                             default_is_frame=True, sequence_fix=lambda s: s if s == 0 else s - 1))

    # Sequence numbers repeated (two frames share a number).
    cases["repeated-sequence"] = {"file": "repeated-sequence.png", "error": "sequence"}
    with open(os.path.join(CASES_DIR, "repeated-sequence.png"), "wb") as fh:
        fh.write(build_apng(cw, ch, white,
                             [frame(red, 2, 2, 0, 0, 0, 0), frame(green, 2, 2, 1, 1, 0, 1)],
                             default_is_frame=True, sequence_fix=lambda s: min(s, 1)))

    # A frame region past the canvas.
    cases["region-past-canvas"] = {"file": "region-past-canvas.png", "error": "region"}
    with open(os.path.join(CASES_DIR, "region-past-canvas.png"), "wb") as fh:
        fh.write(build_apng(cw, ch, white, [frame(red, 2, 2, 0, 0, 0, 0)],
                             default_is_frame=True, region_past_canvas=True))

    # A frame count that disagrees with acTL.
    cases["frame-count-mismatch"] = {"file": "frame-count-mismatch.png", "error": "frame-count"}
    with open(os.path.join(CASES_DIR, "frame-count-mismatch.png"), "wb") as fh:
        fh.write(build_apng(cw, ch, white, [frame(red, 2, 2, 0, 0, 0, 0)],
                             default_is_frame=True, frame_count_mismatch=True))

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