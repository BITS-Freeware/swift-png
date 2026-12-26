# Status

- **Current milestone:** M3 (Ancillary chunks) — done: every ancillary chunk the specification defines is parsed into a structured value and kept, the ordering and uniqueness rules are enforced, every chunk has a test, and `expected-failures.txt` is empty; check.sh green.
- **Last done:** M3 — the ancillary chunks (bKGD, cHRM, cICP, eXIf, gAMA, hIST, iCCP, iTXt, mDCv, cLLi, pHYs, sBIT, sPLT, sRGB, tEXt, tIME, zTXt) are parsed into structured values and kept on the decoded image; unknown ancillary chunks are kept as raw bytes, unknown critical chunks an error; the ordering rules (colour chunks before IDAT) and uniqueness rules (unique chunks appear once) are enforced; 17 ancillary-chunk unit tests cover each chunk and the rules. `expected-failures.txt` is empty. CI will run on push.
- **Blocked on:** nothing.
- **Next step:** M4 — the APNG additions (acTL, fcTL, fdAT, and blending and disposal) decoded into a frame list and encoded back byte for byte, and a test for every rule the specification adds.

## Starting pass counts (2026-12-26)

The library did not decode anything at M0, so every conformance case failed.
At M3 the decoder and the ancillary chunks land:

| Suite | Files | Decode + pixels match | Expected failures |
|---|---|---|---|
| PngSuite | 176 | 162 | 0 |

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
  tRNS, RGBA expansion; 162/162 images match the fixture; CI green (53c1e07).
- 2026-12-26: M3 ancillary chunks — every ancillary chunk parsed and kept,
  ordering and uniqueness enforced, each chunk tested; expected-failures empty.