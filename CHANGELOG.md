# Changelog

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