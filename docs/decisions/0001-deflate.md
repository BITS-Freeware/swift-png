# 0001: The zlib stream is swift-deflate

## Context

PNG stores its image data in zlib streams (RFC 1950 with the zlib wrapper,
RFC 1951 DEFLATE inside). The ROADMAP fixes one dependency for this and
nothing else outside the Swift standard library and Foundation, because the
platform options differ per platform or are absent on Linux:

- zlib itself is a C library: usable through a system module on macOS and
  Linux, but its version differs per platform, which would make results
  platform-dependent, and it needs a bridging header or a system-library
  target.
- Compression frameworks (Compression on Apple platforms, zlib on Linux) are
  platform-specific and not identical.
- A hand-rolled DEFLATE decoder means owning the compression side too, for
  encoding.

## Decision

Use [BITS-Freeware/swift-deflate](https://github.com/BITS-Freeware/swift-deflate),
product `Deflate`, pinned `exact: "0.2.1"`, for both directions: inflate for
decoding `IDAT` streams and deflate for encoding them. It is pure Swift, MIT,
and the same code on every platform, so decode and encode results are
identical everywhere.

## Consequences

- One dependency, one pinned version; the pin is recorded here and in
  `Package.swift`.
- No C interop, no system-library target, no platform conditionals for the
  stream layer.
- If swift-deflate ever breaks conformance, the fix belongs there, and this
  repository records the version it was verified against.