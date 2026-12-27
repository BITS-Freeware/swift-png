# Status

- **Current milestone:** M8 (Close the gaps, 0.1.1) — done: all four gates hold (corrupt-file error table, pypng re-encode check, APNG cases with independent canvases, exact-pixel compositing tests); expected-failures.txt is empty; check.sh green; CHANGELOG has a 0.1.1 entry.
- **Last done:** M8 — the harness asserts each `x*` file's error section, rule, and offset; the release re-encoder and `make-fixtures.py --verify-encoder` record pypng's decode of every re-encoding in reencode.json (162 plain, 148 Adam7, 0 mismatches); decision 0002 and make-apng-cases.py build the APNG cases with independently worked-out canvases (two compositing bugs fixed); testCompositeExactPixels replaces testDisposeAndBlendOps. v0.1.1 tagged on a green commit.
- **Blocked on:** nothing.
- **Next step:** none — the ROADMAP is complete. "Move to BITS-Freeware" is listed under Needs the Maintainer.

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

- Move to BITS-Freeware (after M8 and `v0.1.1`): the ROADMAP's last step is transferring the repository
  to the BITS-Freeware organization, which needs a person with access to do it.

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
  dispose_op and blend_op with straight alpha, sequence and region checks;
  CI green (03e4078).
- 2026-12-26: M6 limits, fuzzing, performance — configurable Limits with
  hostile-file tests, the 100,000-file fuzz (0 crashes, 0 hangs), and the
  release benchmark with the 2.2x growth limit; CI green (cc7744c).
- 2026-12-26: M7 documentation and 0.1.0 — the README API guide (examples
  verified by tests), CHANGELOG, and the v0.1.0 tag on a CI-green commit
  (6f6d7ab). The ROADMAP is complete.