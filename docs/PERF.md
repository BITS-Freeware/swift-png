# Performance

Release-mode throughput, measured on the development machine. Debug numbers
don't count (ROADMAP M0, M6). Run the benchmark with
`PNG_PERF=1 swift test -c release --filter BenchmarkTests`.

## 4096 x 4096 RGBA

A synthetic 4096 x 4096 RGBA image (a gradient, so the filters and the
compressor have real work to do), encoded and decoded in release mode:

| operation | time |
|---|---|
| encode (filter: minimum-sum-of-absolute-differences, zlib level 6) | 0.917 s |
| decode | 0.962 s |
| encoded size | 761,692 bytes |

## Decode growth

The ROADMAP's M6 limit: decode time grows no more than 2.2 times when the
image's pixel count doubles. Measured by decoding a 1024 x 1024 and a
1448 x 1448 image (about twice the pixels) in release mode:

| pixel ratio | decode-time growth |
|---|---|
| x2.0 | 1.94x |

The growth is under the 2.2x limit: the decoder's work is linear in the pixel
count, and the constant factors (the filter reconstruction, the Adam7
placement, the RGBA expansion) scale with it.

## 512 x 512 RGBA encode

| operation | time |
|---|---|
| encode (filter: minimum-sum-of-absolute-differences, zlib level 6) | 0.018 s |

## PngSuite

The whole PngSuite (176 files) decodes in the conformance harness; the
release-mode decode of the full suite is bounded by the harness's own runtime
(see the conformance harness test).