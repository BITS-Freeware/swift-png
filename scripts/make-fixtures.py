#!/usr/bin/env python3
"""make-fixtures.py — generate Tests/Conformance/expected.json from PngSuite.

Runs locally only (CI does not install packages); CI checks the committed
fixtures. Decodes every valid PngSuite image with pypng (pinned in
Tests/Conformance/SOURCE.md) and records, for each file:

  width, height, color type, bit depth, interlace, the parsed ancillary
  chunks (name and raw bytes, hex-encoded), and the SHA-256 of the pixels
  expanded to 16-bit RGBA.

The expansion to 16-bit RGBA: pypng's `as_rgba8()` gives 8-bit RGBA rows;
each 8-bit channel is widened to 16 bits by repeating the high byte (the
standard expansion: value * 257), so the digest is over width*height*8
bytes of RGBA with the high byte duplicated.

The `x*` files are corrupt images: pypng refuses them, so they are recorded
with a "corrupt" marker, the error pypng gives, and no pixel data (the
conformance harness checks that the library fails them too).

Usage:
    python3 scripts/make-fixtures.py            # write expected.json
    python3 scripts/make-fixtures.py --check    # verify the committed file

The pypng version is pinned in Tests/Conformance/SOURCE.md; the generated
file records the version it was made with.
"""

import hashlib
import json
import os
import struct
import sys

try:
    import png  # pypng
except ImportError:
    sys.exit("pypng is required: python3 -m pip install pypng==0.20220715.0")

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PNGSUITE = os.path.join(REPO, "Tests", "Conformance", "PngSuite")
OUT = os.path.join(REPO, "Tests", "Conformance", "expected.json")
REENCODE_OUT = os.path.join(REPO, "Tests", "Conformance", "reencode.json")
SCRATCH = os.environ.get("HERMES_SCRATCH", os.path.expanduser("~/.hermes/profiles/geist/cache/scratch"))
REENCODE_DIR = os.path.join(SCRATCH, "reencode-verify")

CRITICAL = {"IHDR", "PLTE", "IDAT", "IEND", "acTL", "fcTL", "fdAT"}

# The PNG signature and the IHDR layout (W3C PNG §4.1, §11.2).
SIGNATURE = b"\x89PNG\r\n\x1a\n"


def parse_ihdr(path):
    """The IHDR fields straight from the file: (width, height, bit_depth,
    color_type, interlace).

    pypng's read info folds the color type into `planes`/`greyscale`/`alpha`
    in a way that is easy to misread, so the fixture reads the authoritative
    bytes: the signature, then the length, "IHDR", and the 13 data bytes
    (width, height, bit depth, color type, compression, filter, interlace).
    """
    with open(path, "rb") as fh:
        head = fh.read(33)
    if len(head) < 33 or head[:8] != SIGNATURE or head[12:16] != b"IHDR":
        raise png.Error("not a PNG or no IHDR")
    width, height = struct.unpack(">II", head[16:24])
    bit_depth, color_type, _comp, _filt, interlace = struct.unpack(">BBBBB", head[24:29])
    return width, height, bit_depth, color_type, interlace


def pixels_hash_16_rgba(width, height, rows):
    """The SHA-256 of the pixels expanded to 16-bit RGBA.

    `rows` are 8-bit RGBA rows; each channel byte is widened by repeating
    it (value * 257), the standard 8-to-16-bit expansion. The digest covers
    width*height*8 bytes plus a header with the dimensions, so different
    geometries never collide.
    """
    digest = hashlib.sha256()
    digest.update(b"RGBA16 %dx%d" % (width, height))
    for row in rows:
        wide = bytearray(len(row) * 2)
        wide[0::2] = row
        wide[1::2] = row
        digest.update(bytes(wide))
    return digest.hexdigest()


def rgba8_rows(reader, path, width, height, info):
    """The image's 8-bit RGBA rows, whatever pypng's fast paths do.

    pypng's asRGBA8() has a Python 3.15 incompatibility on 16-bit RGB (its
    array-slice assignment rejects a list), so when it raises, the rows are
    expanded from read()'s native rows by hand: grey, RGB, palette, and
    alpha planes widened to 8 bits per channel, alpha defaulted to opaque.
    """
    try:
        _, _, rows, _ = reader.asRGBA8()
        return list(rows)
    except (TypeError, png.Error):
        pass
    # read() again on a fresh reader for the native rows.
    reread = png.Reader(filename=path)
    _, _, rows, info2 = reread.read()
    rows = [list(r) for r in rows]
    bitdepth = info2["bitdepth"]
    greyscale = info2["greyscale"]
    alpha = info2["alpha"]
    # A palette exists only when the file has a PLTE chunk (color type 3);
    # calling palette() on any other file raises.
    palette = None
    ct = info2["planes"] - 1 if info2["alpha"] else info2["planes"]
    if ct == 3:
        try:
            palette = reader.palette() if callable(reader.palette) else reader.palette
        except png.Error:
            palette = None
    samples = 3 if not greyscale else 1
    out = []
    for row in rows:
        if bitdepth < 8:
            # Sub-byte samples: unpack from the packed row.
            values = []
            bits = {1: 1, 2: 2, 4: 4}[bitdepth]
            mask = (1 << bits) - 1
            per_byte = 8 // bits
            for byte in row:
                for k in range(per_byte):
                    values.append((byte >> (bits * (per_byte - 1 - k))) & mask)
            row = values
        else:
            row = [int(v) for v in row]
        if palette is not None:
            # Palette indices become RGB triples.
            triple = []
            for v in row:
                pal = palette[v]
                triple.extend(pal)
            row = triple
            greyscale = False
            samples = 3
        rgba = bytearray()
        # 16-bit samples rescale to 8 bits the way pypng's asRGBA8 does:
        # round(v * 255 / 65535). (The fallback exists only for the files
        # whose asRGBA8 path trips a Python-version bug; it must agree with
        # asRGBA8 so the fixture is consistent across all files.)
        def to8(v):
            return v if bitdepth == 8 else int(round(v * 255.0 / 65535.0))
        if greyscale:
            if alpha:
                for i in range(0, len(row), 2):
                    g = to8(row[i])
                    a = to8(row[i + 1])
                    rgba.extend((g, g, g, a))
            else:
                for v in row:
                    g = to8(v)
                    rgba.extend((g, g, g, 255))
        else:
            if alpha:
                for i in range(0, len(row), 4):
                    ch = [to8(row[i + k]) for k in range(4)]
                    rgba.extend(bytes(ch))
            else:
                for i in range(0, len(row), samples):
                    ch = [to8(row[i + k]) for k in range(samples)]
                    rgba.extend((ch[0], ch[1], ch[2], 255))
        out.append(bytes(rgba))
    return out


def parse_chunks(reader):
    """The parsed ancillary chunks: name and raw data, hex-encoded.

    Critical chunks are skipped: the fixture records the ancillary ones.
    """
    chunks = []
    for ctype, data in reader.chunks():
        t = ctype.decode("ascii", "replace")
        if t in CRITICAL:
            continue
        chunks.append({"type": t, "data": bytes(data).hex()})
    return chunks


def verify_encoder():
    """Run the release re-encoder, decode each re-encoding with pypng, and
    record the SHA-256 of pypng's decoded 16-bit RGBA pixels in
    reencode.json (ROADMAP M8 step 2)."""
    import subprocess
    # Build the re-encoder in release mode.
    build = subprocess.run(["swift", "build", "-c", "release", "--product", "png-reencode"],
                           cwd=REPO, capture_output=True)
    if build.returncode != 0:
        sys.exit("failed to build png-reencode:\n" + build.stderr.decode())
    driver = os.path.join(REPO, ".build", "release", "png-reencode")
    if not os.path.exists(driver):
        sys.exit("png-reencode binary not found at " + driver)
    # Run it over the PngSuite into the scratch folder.
    run = subprocess.run([driver, PNGSUITE, REENCODE_DIR], cwd=REPO, capture_output=True)
    if run.returncode != 0:
        sys.exit("png-reencode failed:\n" + run.stderr.decode())
    # Decode each re-encoding with pypng and hash its 16-bit RGBA pixels.
    entries = {}
    for variant in ("plain", "adam7"):
        vdir = os.path.join(REENCODE_DIR, variant)
        if not os.path.isdir(vdir):
            continue
        for name in sorted(os.listdir(vdir)):
            if not name.endswith(".png"):
                continue
            path = os.path.join(vdir, name)
            reader = png.Reader(filename=path)
            width, height, rows, info = reader.read()
            rows = list(rows)
            rgba = rgba8_rows(reader, path, width, height, info)
            digest = pixels_hash_16_rgba(width, height, rgba)
            key = "%s/%s" % (variant, name)
            entries[key] = {"width": width, "height": height,
                            "pixels_sha256_16rgba": digest}
    doc = {
        "generated_by": "scripts/make-fixtures.py --verify-encoder",
        "pypng_version": getattr(png, "__version__", "unknown"),
        "reencoder": "swift build -c release --product png-reencode",
        "files": entries,
    }
    text = json.dumps(doc, indent=2, sort_keys=True) + "\n"
    with open(REENCODE_OUT, "w", encoding="utf-8") as fh:
        fh.write(text)
    print("wrote %s: %d re-encodings verified by pypng" % (REENCODE_OUT, len(entries)))


def main():
    check = "--check" in sys.argv
    if "--verify-encoder" in sys.argv:
        verify_encoder()
        return
    files = sorted(f for f in os.listdir(PNGSUITE) if f.endswith(".png"))
    fixtures = {}
    for name in files:
        path = os.path.join(PNGSUITE, name)
        entry = {"file": name}
        try:
            width, height, bit_depth, ct, interlace = parse_ihdr(path)
            entry["width"] = width
            entry["height"] = height
            entry["color_type"] = ct
            entry["bit_depth"] = bit_depth
            entry["interlace"] = interlace
            # pypng still decodes the pixels and lists the chunks.
            reader = png.Reader(filename=path)
            _, _, rows, info = reader.read()
            rows = list(rows)  # consume the lazy rows
            reader2 = png.Reader(filename=path)
            entry["chunks"] = parse_chunks(reader2)
            reader3 = png.Reader(filename=path)
            rgba = rgba8_rows(reader3, path, width, height, info)
            entry["pixels_sha256_16rgba"] = pixels_hash_16_rgba(width, height, rgba)
        except png.Error as e:
            # Corrupt or unsupported: record the refusal so the harness can
            # check the library fails it too.
            entry["corrupt"] = True
            entry["pypng_error"] = "%s: %s" % (type(e).__name__, e)
        fixtures[name] = entry

    doc = {
        "generated_by": "scripts/make-fixtures.py",
        "pypng_version": getattr(png, "__version__", "unknown"),
        "pngsuite": "PngSuite-2017jul19.zip (http://www.schaik.com/pngsuite/)",
        "fixtures": fixtures,
    }
    text = json.dumps(doc, indent=2, sort_keys=True) + "\n"

    if check:
        with open(OUT, "r", encoding="utf-8") as fh:
            committed = fh.read()
        if committed != text:
            sys.exit("expected.json is out of date: run scripts/make-fixtures.py")
        print("expected.json is up to date (%d fixtures)" % len(fixtures))
        return

    with open(OUT, "w", encoding="utf-8") as fh:
        fh.write(text)
    corrupt = sum(1 for e in fixtures.values() if e.get("corrupt"))
    print("wrote %s: %d fixtures (%d corrupt)" % (OUT, len(fixtures), corrupt))


if __name__ == "__main__":
    main()