# Status

- **Current milestone:** M1 (Chunks and the stream)
- **Last done:** M0 — the package builds with the swift-deflate 0.2.1 dependency, check.sh passes locally and on CI (green on ubuntu-latest and macos-latest, run d9a16c2), the PngSuite is vendored with SOURCE.md, make-fixtures.py and its committed output are in, and the harness prints the pass counts and checks expected-failures.txt against reality.
- **Blocked on:** nothing.
- **Next step:** M1 — the signature, the chunk reader (length, type, data, CRC-32), the chunk-naming rules, the ordering rules, and the critical chunks IHDR, PLTE, IDAT, IEND, with every check the specification gives for IHDR and PLTE.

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