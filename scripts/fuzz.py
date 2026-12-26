#!/usr/bin/env python3
"""The swift-png fuzz harness (ROADMAP M6): run a corpus of mutated PNG files
through the decoder and record the result. The harness feeds each file to a
small Swift driver that decodes it and reports whether it crashed, hung, or
returned; a crash or a hang is a failure.

The driver is built by scripts/check.sh's fuzz step (or run directly with
`swift run png-fuzz <file>`). This script generates a corpus by mutating the
vendored PngSuite files, runs the driver over each, and writes a summary to
docs/FUZZ.md.

Usage: fuzz.py [--count N] [--out docs/FUZZ.md]
"""
import argparse
import os
import random
import subprocess
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PNGSUITE = os.path.join(REPO, "Tests", "Conformance", "PngSuite")


def mutate(data: bytes, rng: random.Random) -> bytes:
    """Mutate a PNG file's bytes: flip a byte, truncate, or insert bytes."""
    buf = bytearray(data)
    kind = rng.choice(["flip", "truncate", "insert", "swap"])
    if not buf:
        return bytes(buf)
    if kind == "flip":
        for _ in range(rng.randint(1, 5)):
            i = rng.randrange(len(buf))
            buf[i] ^= 1 << rng.randrange(8)
    elif kind == "truncate":
        buf = buf[:rng.randrange(1, len(buf))]
    elif kind == "insert":
        i = rng.randrange(len(buf))
        buf[i:i] = bytes(rng.randrange(256) for _ in range(rng.randint(1, 16)))
    elif kind == "swap":
        i = rng.randrange(len(buf) - 1)
        buf[i], buf[i + 1] = buf[i + 1], buf[i]
    return bytes(buf)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--count", type=int, default=100_000)
    parser.add_argument("--out", default=os.path.join(REPO, "docs", "FUZZ.md"))
    parser.add_argument("--seed", type=int, default=20261226)
    args = parser.parse_args()

    rng = random.Random(args.seed)
    files = [f for f in os.listdir(PNGSUITE) if f.endswith(".png")]
    if not files:
        print("no PngSuite files found", file=sys.stderr)
        return 1

    # Build the driver once, then run the binary directly (spawning `swift run`
    # per file would re-resolve the package every time).
    build = subprocess.run(["swift", "build", "-c", "release", "--product", "png-fuzz"],
                           cwd=REPO, capture_output=True)
    if build.returncode != 0:
        print("failed to build png-fuzz", file=sys.stderr)
        return 1
    driver = os.path.join(REPO, ".build", "release", "png-fuzz")
    if not os.path.exists(driver):
        # Some SwiftPM layouts put the binary elsewhere.
        for candidate in [".build/release/png-fuzz", ".build/debug/png-fuzz"]:
            p = os.path.join(REPO, candidate)
            if os.path.exists(p):
                driver = p
                break

    crashes = 0
    hangs = 0
    ok = 0
    tmp = os.path.join(REPO, ".build", "fuzz-input.png")
    os.makedirs(os.path.dirname(tmp), exist_ok=True)
    for i in range(args.count):
        name = rng.choice(files)
        with open(os.path.join(PNGSUITE, name), "rb") as fh:
            original = fh.read()
        mutated = mutate(original, rng)
        with open(tmp, "wb") as fh:
            fh.write(mutated)
        try:
            result = subprocess.run([driver, tmp], capture_output=True, timeout=10)
            if result.returncode == 0:
                ok += 1
            else:
                crashes += 1
        except subprocess.TimeoutExpired:
            hangs += 1
        if (i + 1) % 1000 == 0:
            print(f"  {i + 1}/{args.count}: {ok} ok, {crashes} crashes, {hangs} hangs")

    with open(args.out, "w") as fh:
        fh.write("# Fuzz run\n\n")
        fh.write(f"- corpus: {args.count} mutated PngSuite files\n")
        fh.write(f"- seed: {args.seed}\n")
        fh.write(f"- decoded without a crash or hang: {ok}\n")
        fh.write(f"- crashes: {crashes}\n")
        fh.write(f"- hangs: {hangs}\n")
    print(f"fuzz: {ok} ok, {crashes} crashes, {hangs} hangs -> {args.out}")
    return 0 if (crashes == 0 and hangs == 0) else 1


if __name__ == "__main__":
    sys.exit(main())