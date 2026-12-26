# Status

- **Current milestone:** M5 (APNG) — done: acTL, fcTL, and fdAT decode into a frame list and encode back; frames composite onto the canvas by dispose_op and blend_op (with straight alpha), returned as raw frames or fully composited canvases; every sequence-number and region check fires; check.sh green.
- **Last done:** M5 — the APNG additions decode (acTL, fcTL, fdAT into a frame list, with the sequence-number and region checks) and encode back (deterministic); frames composite onto the canvas by dispose_op (none, background, previous) and blend_op (source, over) with straight alpha, returned as raw frames or fully composited canvases. 8 APNG unit tests cover the decode, the round trip, the sequence and region checks, the dispose and blend ops, and the compositing blend. CI will run on push.
- **Blocked on:** nothing.
- **Next step:** M6 — Limits, fuzzing, and performance: each limit has a test that a hostile file fails within it; the 100,000-file fuzz is run and recorded; a benchmark decodes and encodes a 4096×4096 RGBA image and the whole PngSuite, records release-mode throughput in docs/PERF.md, and runs in quick mode in scripts/check.sh.

## Starting pass counts (2026-12-26)

The library did not decode anything at M0, so every conformance case failed.
At M5 the decoder, the ancillary chunks, the encoder, and APNG land:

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
  deterministic output, ancillary write-back; 162/162 images round-trip;
  CI green (f87bc53).
- 2026-12-26: M5 APNG — acTL/fcTL/fdAT decode and encode, frame compositing by
  dispose_op and blend_op with straight alpha, sequence and region checks.