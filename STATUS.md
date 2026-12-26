# Status

- **Current milestone:** M0 (Skeleton, data, and CI) — done locally: the package builds with the swift-deflate 0.2.1 dependency, check.sh passes, the PngSuite is vendored with SOURCE.md, make-fixtures.py and its committed output are in, and the harness prints the pass counts. CI is the remaining gate.
- **Last done:** M0 skeleton — Package.swift with the `PNG` product and the pinned swift-deflate dependency; Sources/PNG, Tests/PNGTests, Tests/Conformance; scripts/check.sh and scripts/run-bounded.py; .github/workflows/ci.yml (actions pinned to SHAs, `contents: read`, ubuntu + macos); docs/SPEC.md (W3C PNG 3rd Ed, 24 June 2025) and docs/decisions/0001-deflate.md; the PngSuite (2017jul19, 176 PNG files) vendored under Tests/Conformance/PngSuite with SOURCE.md; scripts/make-fixtures.py (pypng 0.20220715.0) and its committed Tests/Conformance/expected.json; the conformance harness that prints the pass counts and checks expected-failures.txt against reality.
- **Blocked on:** nothing.
- **Next step:** push, watch CI go green on both platforms, then start M1 (chunks and the stream).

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