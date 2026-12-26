# Status

- **Current milestone:** M2 (Decoding) — done: every valid PngSuite image decodes and its pixels match the fixture; all 14 `x*` corrupt files fail to decode; check.sh green.
- **Last done:** M2 — the decoder (zlib through swift-deflate, the five filter types, every color type and bit depth 1/2/4/8/16, Adam7 deinterlacing, tRNS, and expansion to 8-bit RGBA) is in; a minimal SHA-256 keys the pixel digests; the conformance harness decodes every file and compares pixels to `expected.json`; 8 filter/decoder unit tests cover the filters and the IHDR checks. All 162 valid images match the fixture; `expected-failures.txt` is down to the 14 corrupt files. CI will run on push.
- **Blocked on:** nothing.
- **Next step:** M3 — parse, return, and keep every ancillary chunk the specification defines (bKGD, cHRM, cICP, eXIf, gAMA, hIST, iCCP, iTXt, mDCv, cLLi, pHYs, sBIT, sPLT, sRGB, tEXt, tIME, zTXt) with each ordering and uniqueness rule; unknown ancillary chunks kept as raw bytes, unknown critical chunks an error.

## Starting pass counts (2026-12-26)

The library did not decode anything at M0, so every conformance case failed.
At M2 the decoder lands:

| Suite | Files | Decode + pixels match | Expected failures |
|---|---|---|---|
| PngSuite | 176 | 162 | 14 (the `x*` corrupt files) |

`expected.json` carries 176 fixtures (14 corrupt `x*` files marked
`corrupt`, 162 valid with width, height, color type, bit depth, interlace,
the parsed ancillary chunks, and the SHA-256 of the pixels expanded to
16-bit RGBA). The fixtures were generated with pypng 0.20220715.0 and are
committed; `scripts/make-fixtures.py --check` verifies they are in sync. The
fixture's 16-bit-to-8-bit rescale is pypng's `round(v * 255 / 65535)`, applied
consistently across all files (the generator's fallback for the files whose
`asRGBA8` path trips a Python-version bug now agrees with `asRGBA8`).

## Needs the Maintainer

- Nothing yet.

## Log

- 2026-12-26: repository set up with README, AGENTS, ROADMAP, and STATUS.
- 2026-12-26: M0 skeleton — package, dependency, scripts, CI, vendored
  PngSuite, fixtures, and the conformance harness.
- 2026-12-26: M1 chunks and the stream — chunk reader, naming, IHDR/PLTE
  checks, ordering; CI green (50088b4).
- 2026-12-26: M2 decoding — filters, all color types and bit depths, Adam7,
  tRNS, RGBA expansion; 162/162 images match the fixture.