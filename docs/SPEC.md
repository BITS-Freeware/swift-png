# The specification

The conformance target of this library is the **W3C Portable Network Graphics
(PNG) Specification (Third Edition)**, W3C Recommendation, 24 June 2025,
<https://www.w3.org/TR/png-3/>.

The specification's text is under the [W3C Document License](https://www.w3.org/copyright/software-license/2021/):
the rules are written in this repository's own words and cited by section
number in comments and test names; the text itself is never copied here.

The conformance data files (PngSuite, see `Tests/Conformance/SOURCE.md`) are
under their own licenses, noted there.

## APNG compositing rounding

The APNG blend operations work in 8-bit precision. The rounding rule this
library uses, stated here so the encoder, the decoder's compositing, and the
conformance cases agree:

- **Straight-alpha over** (blend_op `over`), with the source's alpha `as` and
  the canvas's alpha `ad` both in 0...255:
  - the output alpha is `ao = as + ad * (255 - as) / 255`, rounded to nearest;
  - each output color is `(Cs * as + Cd * ad * (255 - as) / 255) / ao`, rounded
    to nearest, and zero when `ao` is zero;
  - when `as` is zero the canvas is unchanged; when `ad` is zero the source's
    color wins and the output alpha is `as`.
- **Source** (blend_op `source`): the frame's samples replace the canvas's in
  its region, alpha included.
- Rounding to nearest means adding half the divisor before the integer
  division: `(n + d/2) / d` with integer arithmetic, which is exact for the
  values 8-bit blending produces.