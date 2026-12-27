# 0002: APNG test cases are built by a committed script

## Context

The ROADMAP's M8 step 3 asks for APNG conformance cases: each case comes with
the expected canvas after every frame (worked out independently of this
library), and the cases cover dispose_op none, background, and previous;
blend_op source and over (with straight alpha and partly transparent
pixels); a first frame with dispose_op previous (treated as background); a
default image that is not part of the animation; sequence numbers out of
order, missing, or repeated; a frame region past the canvas; and a frame
count that disagrees with acTL.

The ROADMAP suggests looking for an APNG test set under a permissive license
(for example the APNG conformance images from the spec's authors, or a
browser's test images if their license allows).

## Decision

No permissively licensed APNG conformance set was found that this repository
can vendor with confidence:

- The APNG specification's authors (Mozilla / the PNG group) publish no
  standalone conformance image set with an explicit permissive license; the
  specification itself is under the W3C Document License, which does not
  allow redistribution of derivative test images.
- Browser test images (Firefox, Chrome) carry the browser's own license and
  are not clearly permissive for vendoring here.
- The existing PngSuite has no APNG files.

So the cases are built by a committed script, `scripts/make-apng-cases.py`,
which uses pypng for the frame data (pypng is already the fixture generator's
dependency, pinned in `Tests/Conformance/SOURCE.md`) and writes the acTL,
fcTL, and fdAT chunks itself. Each case's expected canvas after every frame
is worked out independently of this library: the script computes the
compositing in Python (straight-alpha over, the dispose rules) and records
the SHA-256 of each expected 8-bit RGBA canvas in a committed JSON file,
`Tests/Conformance/apng-cases.json`. The harness compares
`compositeAPNG`'s canvases to those hashes.

The script is committed and deterministic (a fixed seed), so the cases can
be regenerated and reviewed; the expected canvases are computed by the
script's own Python compositing, not by the Swift library under test.

One rule needed a decision of its own: **dispose_op previous on a frame**.
An earlier reading treated a first frame with dispose_op previous as
restoring the default image; the M9 review reversed that. The APNG
specification's rule, as implemented here: the canvas starts as fully
transparent black at the start of each play; the default image is composited
only when an fcTL comes before the first IDAT (then it is the animation's
first frame, with its own dispose and blend operations); a frame is rendered,
shown for its delay, and only then disposed; and a first frame with
dispose_op previous is treated as background (there is no previous frame to
restore, so the region is cleared). The library and the cases follow this,
and the cases record each canvas as the image shown during that frame's
delay.

## Consequences

- The APNG cases are reproducible from the committed script and its inputs.
- The expected canvases are independent of the library: the Python
  compositing is a separate implementation of the same rules.
- If a permissively licensed APNG set is found later, it can replace the
  generated cases; the harness's contract (expected canvas hashes) stays the
  same.