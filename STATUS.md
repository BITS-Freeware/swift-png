# Status

- **Current milestone:** M6 (Limits, fuzzing, and performance) — done: every limit has a hostile-file test that fails within it; the 100,000-file fuzz is recorded with zero crashes and hangs; the benchmark records release-mode throughput in docs/PERF.md and runs in quick mode in scripts/check.sh; check.sh green.
- **Last done:** M6 — the configurable `Limits` (width, height, pixels, chunk count, chunk data length, decompressed bytes) are wired into the chunk reader and the decoder; 7 hostile-file tests cover a 2^31 x 2^31 header, width/height/pixel overruns, a huge chunk, many tiny chunks, and a zlib bomb. The fuzz harness (`scripts/fuzz.py` + the `png-fuzz` driver) ran 100,000 mutated PngSuite files: 0 crashes, 0 hangs (docs/FUZZ.md). The release benchmark (docs/PERF.md): 4096x4096 RGBA encode 0.917s, decode 0.962s; decode growth 1.94x at 2x pixels (under the 2.2x limit); the benchmark runs in check.sh quick mode. CI will run on push.
- **Blocked on:** nothing.
- **Next step:** M7 — Documentation and 0.1.0: the README API guide (with its examples verified by ReadmeExampleTests), CHANGELOG.md, and the v0.1.0 tag on green CI; then "Move to BITS-Freeware" under Needs the Maintainer.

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
  dispose_op and blend_op with straight alpha, sequence and region checks;
  CI green (03e4078).
- 2026-12-26: M6 limits, fuzzing, performance — configurable Limits with
  hostile-file tests, the 100,000-file fuzz (0 crashes, 0 hangs), and the
  release benchmark with the 2.2x growth limit.