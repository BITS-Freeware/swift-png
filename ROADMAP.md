# Roadmap

Goal: `swift-png` 0.1.0 is a Swift library (5.10+, macOS 13+, iOS 16+, and Linux) that decodes and encodes PNG and APNG images exactly as the W3C Portable Network Graphics (PNG) Specification (Third Edition) defines them, with identical results on every platform.

Fixed choices:
- Swift Package Manager only, with one library product, `PNG`, and an MIT license.
- One dependency: BITS-Freeware/swift-deflate (`https://github.com/BITS-Freeware/swift-deflate`, product `Deflate`), pinned `exact: "0.2.1"`, for zlib streams. Record the choice in `docs/decisions/0001-deflate.md`. Nothing else outside the Swift standard library and Foundation: no ImageIO, CoreGraphics, UIKit, AppKit, libpng, or zlib, since they differ per platform or aren't on Linux.
- The specification is the W3C Recommendation of 24 June 2025 (https://www.w3.org/TR/png-3/). Name it with its date in `docs/SPEC.md`, and cite it by section number in comments and test names. W3C documents are under the W3C Document License: write the rules in your own words, never copy its text.
- The library decodes to and encodes from plain pixel buffers it defines (width, height, color type, bit depth, and rows of bytes), with a helper that expands any image to 8-bit or 16-bit RGBA. It applies no color management: `gAMA`, `cHRM`, `sRGB`, `iCCP`, `cICP`, `mDCv`, and `cLLi` are parsed and returned, and written back unchanged.
- `scripts/check.sh` runs exactly what CI runs (`ubuntu-latest` and `macos-latest`, free on public repositories). It runs `swift test` through `scripts/run-bounded.py`.
- Malformed input is an error with the byte offset and the rule it breaks, never a crash or a hang. Configurable limits on width, height, total pixels, decompressed bytes, chunk count, and ancillary chunk size, each with a test.

Oracles:
- **PngSuite** by Willem van Schaik (http://www.schaik.com/pngsuite/), whose license allows use, copying, and redistribution for any purpose. Vendor it under `Tests/Conformance/PngSuite/` with `SOURCE.md` naming the version, the URL, and the license. Every valid image must decode, and every `x*` (corrupt) image must fail with the error its name describes.
- **Expected pixels.** `scripts/make-fixtures.py` decodes every PngSuite image with pypng (pure Python, MIT) at a pinned version and writes `Tests/Conformance/expected.json`: for each file, width, height, color type, bit depth, interlace, the parsed ancillary chunks, and the SHA-256 of its pixels expanded to 16-bit RGBA. The fixtures are committed. The script runs locally only (CI doesn't install packages); CI checks the committed fixtures. Record the pypng version in `SOURCE.md`.
- **APNG.** Find an APNG test set under a permissive license and vendor it with its source, or, if there is none, build the cases with a committed script and record that in a decision. Cover every `dispose_op` and `blend_op`, a default image that isn't part of the animation, sequence-number errors, and frame regions outside the canvas.
- **The specification.** Each filter type, each step of Adam7, each chunk's ordering rule, and each critical-chunk check is a test with its section in the test name.
- **Round trips.** For every color type and bit depth, with and without Adam7: encode, decode, and compare pixels; and encode every PngSuite image's pixels, then decode the result with pypng in `make-fixtures.py` and record that it matches.
- **Fuzzing.** 100,000 mutated PngSuite files (seeded bit flips, truncations, chunk swaps, and bad lengths and CRCs) never crash or hang; record the run in `docs/FUZZ.md`.

Cases expected to fail for now are listed in `Tests/Conformance/expected-failures.txt`, one file and reason per line, and are never skipped silently. The harness fails on any failing case the list doesn't name, and on any listed case that passes, so the list only ever shrinks.

## M0: Skeleton, data, and CI
Package `PNG` with the swift-deflate dependency, `scripts/check.sh`, `.github/workflows/ci.yml` (actions pinned to SHAs, `contents: read`), the vendored PngSuite with `SOURCE.md`, `make-fixtures.py` and its committed output, and a harness that prints the pass count. Every image fails at first, so list them all in `expected-failures.txt`.
Done when: `scripts/check.sh` passes locally and on CI, and `STATUS.md` records the starting pass counts.

## M1: Chunks and the stream
The signature, the chunk reader (length, type, data, CRC-32), the chunk-naming rules (the case bits), ordering rules, and the critical chunks `IHDR`, `PLTE`, `IDAT` (split across any number of chunks), and `IEND`. Every check the specification gives for `IHDR` and `PLTE`.
Done when: every `x*` PngSuite image fails with the right error, and unit tests cover each ordering rule.

## M2: Decoding
zlib through swift-deflate, the five filter types, every color type and bit depth (1, 2, 4, 8, and 16), Adam7 interlacing, `tRNS`, and expansion to RGBA. Stream the rows: never hold more than the decompressed image plus one row of scratch.
Done when: every valid PngSuite image's pixels match `expected.json`, and `expected-failures.txt` lists only ancillary-chunk cases.

## M3: Ancillary chunks
Parse, return, and keep every ancillary chunk the specification defines: `bKGD`, `cHRM`, `cICP`, `eXIf`, `gAMA`, `hIST`, `iCCP`, `iTXt`, `mDCv`, `cLLi`, `pHYs`, `sBIT`, `sPLT`, `sRGB`, `tEXt`, `tIME`, and `zTXt`, with each ordering and uniqueness rule. Unknown ancillary chunks are kept as raw bytes, and unknown critical chunks are an error.
Done when: every PngSuite case passes, `expected-failures.txt` is empty, and each chunk has a test.

## M4: Encoding
Encode every color type and bit depth, with or without Adam7, with filter choice per row (none, fixed, or the minimum-sum-of-absolute-differences heuristic) and the zlib level passed to swift-deflate. Write chunks in the specification's order, split `IDAT` at a chosen size, and write every ancillary chunk back unchanged. Output is deterministic: the same input and options always give the same bytes.
Done when: the round trips pass for every color type, bit depth, and interlace choice, every PngSuite image re-encodes to a file pypng decodes to the same pixels, and a test shows the heuristic's files are no larger than filter-none's on the PngSuite photos.

## M5: APNG
Decode and encode `acTL`, `fcTL`, and `fdAT`: frames composited onto the canvas by `dispose_op` and `blend_op` (with straight alpha), returned either as raw frames or as fully composited canvases, and every sequence-number and region check.
Done when: every APNG case passes and the APNG round trip holds.

## M6: Limits, fuzzing, and performance
Each limit has a test that a hostile file (a 2^31 × 2^31 header, a zlib bomb, a million tiny chunks, a huge `iTXt`) fails within it. Run and record the 100,000-file fuzz. A benchmark decodes and encodes a 4096 × 4096 RGBA image and the whole PngSuite, records release-mode throughput in `docs/PERF.md`, and runs in quick mode in `scripts/check.sh`.
Done when: the fuzz run is recorded with zero crashes and hangs, every limit test passes, and decode time grows no more than 2.2 times when the image's pixel count doubles.

## M7: Documentation and 0.1.0
README API guide with examples verified against the real API by a test, `CHANGELOG.md`, and tag `v0.1.0`.
Done when: the tag is pushed on a commit whose CI is green on both platforms, and `expected-failures.txt` is still empty. Then list "Move to BITS-Freeware" under Needs the Maintainer.

## M8: Close the gaps, 0.1.1
A review of 0.1.0 found four gates that the tests don't actually check:
1. **Corrupt files (M1).** The harness only checks that each `x*` PngSuite file fails to decode, not that it fails for the reason its name gives. Add a table to the harness that maps each of the 14 `x*` files to the rule it breaks (for example `xs1n0g01` bad signature, `xcrn0g04` added CR bytes, `xlfn0g04` added LF bytes, `xc1n0g08` and `xc9n2c08` bad color type, `xd0n2c08`, `xd3n2c08`, and `xd9n2c08` bad bit depth, `xdtn0g01` missing IDAT, `xhdn0g08` bad IHDR CRC, `xcsn0g01` bad IDAT CRC), take the meaning of each name from PngSuite's own page, and assert the error's `section`, its rule, and, where the problem has a place, its `offset`. A file that fails for any other reason fails the test.
2. **pypng re-encode check (M4).** The Oracles section asks `make-fixtures.py` to decode this library's re-encoding of every PngSuite image with pypng and record that the pixels match. Nothing does that now. Add a small release-mode executable that writes every valid PngSuite image's re-encoding (adaptive filters, with and without Adam7) to a scratch folder, have `make-fixtures.py --verify-encoder` run it and decode each file with pypng, and commit a `Tests/Conformance/reencode.json` listing every file with the SHA-256 of pypng's decoded 16-bit RGBA pixels. A test checks that each recorded hash equals the image's hash in `expected.json` and that the list names every valid image.
3. **APNG cases (M5).** There is no vendored APNG set and no decision about one. Look for an APNG test set under a permissive license (for example the APNG conformance images from the spec's authors, or a browser's test images if their license allows); vendor it with `SOURCE.md` if one exists, or else write `docs/decisions/0002-apng-cases.md` and build the cases with a committed script, `scripts/make-apng-cases.py`, using pypng for frame data and writing the chunks itself. Either way, each case comes with the expected canvas after every frame (SHA-256 of 8-bit RGBA), worked out independently of this library, and covers `dispose_op` none, background, and previous, `blend_op` source and over (with straight alpha and partly transparent pixels), a first frame with `dispose_op` previous (treated as background), a default image that is not part of the animation, sequence numbers out of order, missing, or repeated, a frame region past the canvas, and a frame count that disagrees with `acTL`. `compositeAPNG` must match every canvas.
4. **Compositing tests.** `testDisposeAndBlendOps` only checks that the two values are parsed. Replace it with tests that composite three frames over a known canvas and compare exact pixels for each dispose and blend pair.
Done when: all four hold, `expected-failures.txt` is still empty, CI is green on both platforms, `CHANGELOG.md` has a 0.1.1 entry, and tag `v0.1.1` is pushed on a green commit. Then list "Move to BITS-Freeware" under Needs the Maintainer again.

## M9: Fix APNG compositing, 0.1.2
A review of 0.1.1 found that `compositeAPNG` and the cases built to check it share the same mistakes, so the tests pass while the output is wrong:
1. **Disposal happens too early.** The canvas for each frame is recorded after the frame's `dispose_op` runs, so a frame with `dispose_op` background or previous is never shown: its own canvas is already cleared or restored. In the APNG specification, a frame is rendered, shown for its delay, and only then disposed, before the next frame is rendered. `testCompositeExactPixels` asserts the wrong behavior (it expects the third frame's own canvas to be cleared) and must change with the fix.
2. **The starting canvas.** The output buffer starts as fully transparent black at the start of each play. The default image is the first frame only when an `fcTL` comes before the first `IDAT`, and then it is composited like any frame, with its own dispose and blend operations. When it isn't part of the animation it is never drawn. Today the canvas always starts as the default image.
3. **A first frame with `dispose_op` previous** must be treated as background. The code's comment says the opposite and restores instead.
4. **Straight-alpha over.** The blend ignores the canvas's own alpha. Use the formula the specification gives for straight alpha, where the output alpha is `as + ad * (1 - as)` and each color is `(Cs * as + Cd * ad * (1 - as)) / ao` (zero when `ao` is zero), with the rounding stated in `docs/SPEC.md`, and test it over a partly transparent canvas.
5. **Cases that can see disposal.** Every case in `scripts/make-apng-cases.py` has one frame, so no case ever observes a dispose operation. Rebuild the set so each dispose case has at least three frames and a frame after the one being disposed; add sequence numbers that are missing and repeated as well as out of order, a default image that is part of the animation and one that isn't, and a frame drawn over a partly transparent canvas. Write the script's compositing from the specification's text in your own words, independently of `APNG.swift` (don't read it while writing the script), and record each canvas as the image shown during that frame's delay.
Done when: all five hold, every APNG case passes, `expected-failures.txt` is still empty, CI is green on both platforms, `CHANGELOG.md` has a 0.1.2 entry, and tag `v0.1.2` is pushed on a green commit. Then list "Move to BITS-Freeware" under Needs the Maintainer again.
