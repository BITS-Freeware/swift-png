# Status

- **Current milestone:** M2 (Decoding)
- **Last done:** M1 — the chunk reader (signature, framing, CRC-32), the chunk-naming rules, the IHDR and PLTE checks, and the chunk-ordering rules are in; nine unit tests cover them; the conformance harness runs the reader on every PngSuite file (162 structurally valid, all 14 `x*` corrupt files fail). CI green on both platforms (run 50088b4).
- **Blocked on:** nothing.
- **Next step:** M2 — zlib through swift-deflate, the five filter types, every color type and bit depth (1, 2, 4, 8, 16), Adam7 interlacing, `tRNS`, and expansion to RGBA, streaming the rows so no more than the decompressed image plus one row of scratch is held.

## Starting pass counts (2026-12-26)

The library does not decode or encode anything yet, so every conformance
case fails. The harness loads the data and counts:

| Suite | Files | Passed | Listed as expected failures |
|---|---|---|---|
| PngSuite | 176 | 0 | 176 (all, "M0: no decoder yet") |

`expected.json` carries 176 fixtures (14 corrupt `x*` files marked
`corrupt`, 162 valid with width, height, color type, bit depth, interlace,
the parsed ancillary chunks, and the SHA-256 of the pixels expanded to
16-bit RGBA). The fixtures were generated with pypng 0.20220715.0 and are
committed; `scripts/make-fixtures.py --check` verifies they are in sync.

## Needs the Maintainer

- Nothing yet.

## Log

- 2026-12-26: repository set up with README, AGENTS, ROADMAP, and STATUS.
- 2026-12-26: M0 skeleton — package, dependency, scripts, CI, vendored
  PngSuite, fixtures, and the conformance harness.