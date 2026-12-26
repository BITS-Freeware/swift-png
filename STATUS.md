# Status

- **Current milestone:** M4 (Encoding) — done: every color type and bit depth encodes with or without Adam7, filter choice per row (none, fixed, or the minimum-sum-of-absolute-differences heuristic), the zlib level passed to swift-deflate, chunks in the specification's order, IDAT split at a chosen size, every ancillary chunk written back unchanged, and deterministic output; round trips pass; check.sh green.
- **Last done:** M4 — the encoder writes every color type and bit depth, with or without Adam7, with the filter strategy of none, a fixed filter, or the minimum-sum-of-absolute-differences heuristic (§10.1), the zlib level passed to swift-deflate, chunks in the specification's order (§11.3.2), IDAT split at a chosen size, and every ancillary chunk written back unchanged; the output is deterministic. 11 encoder unit tests cover the round trips, the heuristic's size bound, determinism, and the ancillary write-back; the conformance harness re-encodes all 162 valid PngSuite images and decodes them back to the same pixels. CI will run on push.
- **Blocked on:** nothing.
- **Next step:** M5 — APNG: decode and encode acTL, fcTL, and fdAT; frames composited onto the canvas by dispose_op and blend_op (with straight alpha), returned as raw frames or fully composited canvases; every sequence-number and region check.

## Starting pass counts (2026-12-26)

The library did not decode anything at M0, so every conformance case failed.
At M4 the decoder, the ancillary chunks, and the encoder land:

| Suite | Files | Decode + pixels match | Re-encode round trip | Expected failures |
|---|---|---|---|---|
| PngSuite | 176 | 162 | 162 | 0 |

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
  ordering and uniqueness enforced, each chunk tested; expected-failures empty;
  CI green (6cd9628).
- 2026-12-26: M4 encoding — every color type and bit depth, filter strategies,
  deterministic output, ancillary write-back; 162/162 images round-trip.