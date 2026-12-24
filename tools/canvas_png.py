"""Encode one opaque Canvas RGB frame from stdin. No third-party packages."""

import struct
import sys
import zlib


def chunk(tag: bytes, data: bytes) -> bytes:
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))


def encode(width: int, height: int) -> None:
    if not (0 < width <= 3840 and 0 < height <= 2160):
        raise ValueError("Canvas outside the export budget")
    out = sys.stdout.buffer.write
    out(b"\x89PNG\r\n\x1a\n")
    out(chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)))
    compressor = zlib.compressobj()
    for _ in range(height):
        row = sys.stdin.buffer.read(width * 3)
        if len(row) != width * 3:
            raise ValueError("Partial row")
        data = compressor.compress(b"\0" + row)
        if data:
            out(chunk(b"IDAT", data))
    if sys.stdin.buffer.read(1):
        raise ValueError("Extra rows")
    out(chunk(b"IDAT", compressor.flush()))
    out(chunk(b"IEND", b""))


if __name__ == "__main__":
    encode(int(sys.argv[1]), int(sys.argv[2]))
