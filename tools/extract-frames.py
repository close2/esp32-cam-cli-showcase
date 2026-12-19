#!/usr/bin/env python3
"""Decode Base64-framed images emitted by esp32-cam-cli-showcase Act 6.

Zero external dependencies (Python 3 stdlib only). Reads a serial log file or
stdin, writes JPEG frames directly, and converts `gray8` / `rgb565be` raw
buffers into PNG files.
"""
import argparse
import base64
import os
import re
import struct
import sys
import zlib

BEGIN_RE = re.compile(r"^\[FRAME_BEGIN (\S+) (\S+) (\d+) (\d+) (\d+)\]\s*$")
END_RE = re.compile(r"^\[FRAME_END (\S+)\]\s*$")


def _png_chunk(chunk_type: bytes, data: bytes) -> bytes:
    crc = zlib.crc32(chunk_type + data) & 0xFFFFFFFF
    return struct.pack(">I", len(data)) + chunk_type + data + struct.pack(">I", crc)


def _write_png(path: str, width: int, height: int, color_type: int, scanlines: bytes) -> None:
    ihdr = struct.pack(">IIBBBBB", width, height, 8, color_type, 0, 0, 0)
    idat = zlib.compress(scanlines, level=6)
    png = b"\x89PNG\r\n\x1a\n" + _png_chunk(b"IHDR", ihdr) + _png_chunk(b"IDAT", idat) + _png_chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)


def _save_gray8_png(path: str, width: int, height: int, raw: bytes) -> None:
    rows = bytearray()
    for y in range(height):
        rows.append(0)  # Filter type 0 (None).
        off = y * width
        rows.extend(raw[off : off + width])
    _write_png(path, width, height, 0, bytes(rows))


def _save_rgb565be_png(path: str, width: int, height: int, raw: bytes) -> None:
    rows = bytearray()
    for y in range(height):
        rows.append(0)  # Filter type 0 (None).
        off = y * width * 2
        for x in range(width):
            hi = raw[off + x * 2]
            lo = raw[off + x * 2 + 1]
            word = (hi << 8) | lo
            r = ((word >> 11) & 0x1F) * 255 // 31
            g = ((word >> 5) & 0x3F) * 255 // 63
            b = (word & 0x1F) * 255 // 31
            rows.extend((r, g, b))
    _write_png(path, width, height, 2, bytes(rows))


def extract_frames(lines, out_dir: str) -> int:
    os.makedirs(out_dir, exist_ok=True)
    current = None
    chunks = []
    saved = 0

    for raw_line in lines:
        line = raw_line.strip()
        if current is None:
            m = BEGIN_RE.match(line)
            if m:
                name, fmt, w, h, size = m.groups()
                current = (os.path.basename(name), fmt, int(w), int(h), int(size))
                chunks = []
            continue

        m_end = END_RE.match(line)
        if m_end:
            name, fmt, w, h, expected = current
            if m_end.group(1) != name:
                raise ValueError(f"Mismatched FRAME_END {m_end.group(1)!r} for {name!r}")
            data = base64.b64decode("".join(chunks), validate=True)
            if len(data) != expected:
                raise ValueError(f"{name}: decoded {len(data)} bytes, expected {expected}")

            out_path = os.path.join(out_dir, name)
            if fmt == "jpeg":
                if len(data) < 4 or data[:2] != b"\xff\xd8" or data[-2:] != b"\xff\xd9":
                    raise ValueError(f"{name}: invalid JPEG SOI/EOI markers")
                with open(out_path, "wb") as f:
                    f.write(data)
            elif fmt == "gray8":
                if expected != w * h:
                    raise ValueError(f"{name}: size {expected} != {w * h}")
                _save_gray8_png(out_path, w, h, data)
            elif fmt == "rgb565be":
                if expected != w * h * 2:
                    raise ValueError(f"{name}: size {expected} != {w * h * 2}")
                _save_rgb565be_png(out_path, w, h, data)
            else:
                raise ValueError(f"{name}: unsupported format {fmt!r}")

            print(f"Saved {out_path} ({fmt} {w}x{h}, {len(data)} raw bytes)")
            saved += 1
            current = None
            chunks = []
        elif line:
            chunks.append(line)

    if current is not None:
        raise ValueError(f"Truncated frame {current[0]!r}: missing FRAME_END")
    return saved


def main() -> int:
    parser = argparse.ArgumentParser(description="Extract frames emitted by esp32-cam-cli-showcase.")
    parser.add_argument("input", nargs="?", default="-", help="Serial log file path, or '-' for stdin.")
    parser.add_argument("-o", "--out-dir", default="frames", help="Output directory for decoded images.")
    args = parser.parse_args()

    if args.input == "-":
        count = extract_frames(sys.stdin, args.out_dir)
    else:
        with open(args.input, "r", encoding="utf-8", errors="replace") as f:
            count = extract_frames(f, args.out_dir)

    print(f"Extracted {count} frame(s) into {args.out_dir}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
