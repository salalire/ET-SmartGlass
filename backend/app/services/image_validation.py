"""Reusable in-memory image upload validation service."""

import asyncio
import struct
import zlib
from dataclasses import dataclass
from typing import Iterable

from fastapi import UploadFile

from app.core.exceptions import (
    ImageTooLargeError,
    InvalidImageDataError,
    MissingImageError,
    UnsupportedImageFormatError,
)

_JPEG_SOF_MARKERS = {
    0xC0,
    0xC1,
    0xC2,
    0xC3,
    0xC5,
    0xC6,
    0xC7,
    0xC9,
    0xCA,
    0xCB,
    0xCD,
    0xCE,
    0xCF,
}
_PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
_WEBP_CHUNK_HEADERS = {b"VP8 ", b"VP8L", b"VP8X"}


@dataclass(frozen=True, slots=True)
class ValidatedImage:
    """Transient in-memory representation of a validated uploaded image."""

    content: bytes
    content_type: str
    size_bytes: int
    filename: str | None = None


def _normalize_mime_type(content_type: str | None) -> str:
    """Extract normalized lowercase media type without parameters."""
    if not content_type:
        return ""
    return content_type.split(";", 1)[0].strip().lower()


def _detect_signature(data: bytes) -> str | None:
    """Identify image format from leading magic bytes."""
    if data.startswith(b"\xff\xd8"):
        return "image/jpeg"
    if data.startswith(_PNG_SIGNATURE):
        return "image/png"
    if len(data) >= 12 and data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return "image/webp"
    return None


def _validate_jpeg_structure(data: bytes) -> None:
    """Verify JPEG markers, frame dimensions, scan header, and EOI marker."""
    if len(data) < 4 or not data.startswith(b"\xff\xd8"):
        raise InvalidImageDataError()

    pos = 2
    length = len(data)
    has_sof = False
    has_sos = False

    while pos < length:
        if data[pos] != 0xFF:
            raise InvalidImageDataError()
        while pos < length and data[pos] == 0xFF:
            pos += 1
        if pos >= length:
            raise InvalidImageDataError()

        marker = data[pos]
        pos += 1

        if marker == 0x00:
            raise InvalidImageDataError()
        if marker == 0xD9:  # EOI before SOS means no image scan data
            raise InvalidImageDataError()
        if marker == 0x01 or 0xD0 <= marker <= 0xD7:
            continue

        if pos + 2 > length:
            raise InvalidImageDataError()
        seg_len = struct.unpack(">H", data[pos : pos + 2])[0]
        if seg_len < 2 or pos + seg_len > length:
            raise InvalidImageDataError()

        if marker in _JPEG_SOF_MARKERS:
            if seg_len < 7:
                raise InvalidImageDataError()
            height, width = struct.unpack(">HH", data[pos + 3 : pos + 7])
            if width == 0 or height == 0:
                raise InvalidImageDataError()
            has_sof = True

        pos += seg_len
        if marker == 0xDA:  # Start of Scan
            has_sos = True
            break

    if not (has_sof and has_sos):
        raise InvalidImageDataError()

    # Confirm an End-Of-Image marker exists after Start of Scan.
    if data.find(b"\xff\xd9", pos) == -1:
        raise InvalidImageDataError()


def _validate_png_structure(data: bytes) -> None:
    """Verify PNG signature, IHDR dimensions, chunk CRCs, and IEND trailer."""
    if len(data) < 33 or not data.startswith(_PNG_SIGNATURE):
        raise InvalidImageDataError()

    pos = len(_PNG_SIGNATURE)
    length = len(data)
    saw_ihdr = False
    saw_iend = False

    while pos < length:
        if pos + 12 > length:
            raise InvalidImageDataError()
        chunk_len = struct.unpack(">I", data[pos : pos + 4])[0]
        chunk_type = data[pos + 4 : pos + 8]
        data_start = pos + 8
        data_end = data_start + chunk_len
        crc_end = data_end + 4

        if crc_end > length:
            raise InvalidImageDataError()

        expected_crc = struct.unpack(">I", data[data_end:crc_end])[0]
        actual_crc = zlib.crc32(data[pos + 4 : data_end]) & 0xFFFFFFFF
        if actual_crc != expected_crc:
            raise InvalidImageDataError()

        if not saw_ihdr:
            if chunk_type != b"IHDR" or chunk_len != 13:
                raise InvalidImageDataError()
            width, height = struct.unpack(">II", data[data_start : data_start + 8])
            if width == 0 or height == 0:
                raise InvalidImageDataError()
            saw_ihdr = True

        pos = crc_end
        if chunk_type == b"IEND":
            if chunk_len != 0:
                raise InvalidImageDataError()
            saw_iend = True
            break

    if not (saw_ihdr and saw_iend):
        raise InvalidImageDataError()


def _validate_webp_structure(data: bytes) -> None:
    """Verify WebP RIFF container size and VP8/VP8L/VP8X chunk bounds."""
    if len(data) < 20 or data[:4] != b"RIFF" or data[8:12] != b"WEBP":
        raise InvalidImageDataError()

    riff_size = struct.unpack("<I", data[4:8])[0]
    if riff_size < 12 or len(data) < 8 + riff_size:
        raise InvalidImageDataError()

    chunk_fourcc = data[12:16]
    if chunk_fourcc not in _WEBP_CHUNK_HEADERS:
        raise InvalidImageDataError()

    chunk_size = struct.unpack("<I", data[16:20])[0]
    if chunk_size == 0 or 20 + chunk_size > 8 + riff_size:
        raise InvalidImageDataError()


_STRUCTURE_VALIDATORS = {
    "image/jpeg": _validate_jpeg_structure,
    "image/png": _validate_png_structure,
    "image/webp": _validate_webp_structure,
}


class ImageValidator:
    """Validates uploaded images in memory using streaming size checks."""

    def __init__(
        self,
        *,
        allowed_types: Iterable[str],
        max_size_bytes: int,
        chunk_size_bytes: int = 64 * 1024,
    ) -> None:
        self._allowed_types = {_normalize_mime_type(t) for t in allowed_types}
        self._max_size_bytes = max_size_bytes
        self._chunk_size_bytes = chunk_size_bytes

    async def validate(self, upload_file: UploadFile | None) -> ValidatedImage:
        """Read and validate an uploaded image without persisting it to disk."""
        if upload_file is None:
            raise MissingImageError()

        declared_type = _normalize_mime_type(upload_file.content_type)
        if not declared_type or declared_type not in self._allowed_types:
            await upload_file.close()
            raise UnsupportedImageFormatError(
                details={"allowed_mime_types": sorted(self._allowed_types)}
            )

        chunks: list[bytes] = []
        total_bytes = 0
        try:
            while True:
                chunk = await upload_file.read(self._chunk_size_bytes)
                if not chunk:
                    break
                total_bytes += len(chunk)
                if total_bytes > self._max_size_bytes:
                    raise ImageTooLargeError(max_size_bytes=self._max_size_bytes)
                chunks.append(chunk)
        finally:
            await upload_file.close()

        if total_bytes == 0:
            raise MissingImageError()

        content = chunks[0] if len(chunks) == 1 else b"".join(chunks)
        chunks.clear()
        detected_type = _detect_signature(content)
        if detected_type is None or detected_type != declared_type:
            raise UnsupportedImageFormatError(
                details={"allowed_mime_types": sorted(self._allowed_types)}
            )

        validator_fn = _STRUCTURE_VALIDATORS.get(detected_type)
        if validator_fn is None:
            raise UnsupportedImageFormatError(
                details={"allowed_mime_types": sorted(self._allowed_types)}
            )
        # Only PNG structural scans perform O(size) CRC32 hashing; JPEG/WebP scans
        # are <0.05ms even at 4.5 MB, so offloading them only adds thread latency.
        if detected_type == "image/png" and total_bytes >= 1024 * 1024:
            await asyncio.to_thread(validator_fn, content)
        else:
            validator_fn(content)

        return ValidatedImage(
            content=content,
            content_type=detected_type,
            size_bytes=total_bytes,
            filename=upload_file.filename,
        )
