# Changelog

## 0.1.2

Fixing the APNG compositing a review of 0.1.1 found:

- **Disposal order**: a frame is now rendered, shown for its delay, and only
  then disposed, so each recorded canvas shows the frame before its dispose
  operation runs (previously the canvas was recorded after the dispose, so a
  frame with dispose_op background or previous was never shown).
- **The starting canvas**: the output buffer starts as fully transparent black
  at the start of each play. The default image is composited only when an fcTL
  comes before the first IDAT (then it is the animation's first frame, with its
  own dispose and blend operations); otherwise it is never drawn.
- **A first frame with dispose_op previous** is treated as background (there is
  no previous frame to restore).
- **Straight-alpha over** now uses the canvas's own alpha: the output alpha is
  `as + ad * (1 - as)` and each color is
  `(Cs * as + Cd * ad * (1 - as)) / ao`, rounded to nearest (docs/SPEC.md).
- **The cases** were rebuilt with three-frame dispose cases (so a dispose is
  observed by a later frame), missing and repeated sequence numbers as well as
  out-of-order ones, a default image that is part of the animation and one that
  is not, and a frame drawn over a partly transparent canvas. The script's
  compositing is written from the specification, independently of the library.

## 0.1.1

Closing the four gaps a review of 0.1.0 found:

- **Corrupt files**: the harness now maps each of the 14 `x*` PngSuite files
  to the rule its name gives and asserts the error's section, rule, and byte
  offset — a file that fails for any other reason fails the test.
- **pypng re-encode check**: a release-mode re-encoder (`png-reencode`) and
  `make-fixtures.py --verify-encoder` decode this library's re-encoding of
  every valid PngSuite image (adaptive filters, with and without Adam7) with
  pypng and record the result in the committed `reencode.json`; a test checks
  every recorded hash against `expected.json`.
- **APNG cases**: decision 0002 and `scripts/make-apng-cases.py` build the APNG
  conformance cases with independently worked-out canvases (the script's own
  Python compositing), covering dispose_op none, background, and previous;
  blend_op source and over with straight alpha; a default image that is not
  part of the animation; sequence numbers out of order; a frame region past
  the canvas; and a frame count that disagrees with acTL. Two compositing bugs
  the cases caught are fixed.
- **Compositing tests**: `testDisposeAndBlendOps` is replaced by
  `testCompositeExactPixels`, which composites three frames over a known canvas
  and compares exact pixels for each dispose and blend pair.

## 0.1.0

The first release: PNG and APNG decoding and encoding, held to PngSuite.

- **Decoding** (`decodePNG`): every color type (greyscale, truecolour, indexed,
  greyscale+alpha, truecolour+alpha) and bit depth (1, 2, 4, 8, 16), with or
  without Adam7 interlacing; the five filter types (None, Sub, Up, Average,
  Paeth); tRNS; and expansion to 8-bit RGBA. Malformed input always throws a
  `PNGError` with the byte offset and the rule it breaks.
- **Encoding** (`encodePNG`): every color type and bit depth, with or without
  Adam7; the filter strategy of none, a fixed filter, or the
  minimum-sum-of-absolute-differences heuristic; the zlib level passed to
  swift-deflate; chunks in the specification's order; IDAT split at a chosen
  size; every ancillary chunk written back unchanged; deterministic output.
- **Ancillary chunks**: bKGD, cHRM, cICP, eXIf, gAMA, hIST, iCCP, iTXt, mDCv,
  cLLi, pHYs, sBIT, sPLT, sRGB, tEXt, tIME, and zTXt are parsed, returned, and
  kept; unknown ancillary chunks are kept as raw bytes; unknown critical chunks
  are an error. No color management is applied.
- **APNG** (`decodeAPNG`, `encodeAPNG`, `compositeAPNG`): acTL, fcTL, and fdAT
  decoded into a frame list and encoded back; frames composited onto the canvas
  by dispose_op and blend_op with straight alpha; every sequence-number and
  region check.
- **Limits** (`Limits`): configurable bounds on width, height, total pixels,
  chunk count, chunk data length, and decompressed bytes, so a hostile file
  fails within a limit instead of exhausting memory.
- **Conformance**: held to the vendored PngSuite — all 162 valid images decode
  and match their fixtures, all 14 corrupt images fail to decode, and every
  valid image survives the re-encode round trip. A 100,000-file fuzz run found
  no crashes or hangs.