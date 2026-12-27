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
The ROADMAP lists "a first frame with `dispose_op` previous (treated as
background)" as a case to cover. The APNG specification's actual rule is
that dispose_op previous reverts the frame's region to the canvas as it was
before the frame was painted — for the first animation frame, that is the
default image, so the region is restored, not cleared. The "treated as
background" reading applies to the default image's own frame (sequence 0),
which is not a dispose-able animation frame. The library and the cases
follow the specification: dispose_op previous always restores the saved
region, and the first-frame-dispose-previous case verifies that the first
animation frame reverts to the default image.

## Consequences

- The APNG cases are reproducible from the committed script and its inputs.
- The expected canvases are independent of the library: the Python
  compositing is a separate implementation of the same rules.
- If a permissively licensed APNG set is found later, it can replace the
  generated cases; the harness's contract (expected canvas hashes) stays the
  same.