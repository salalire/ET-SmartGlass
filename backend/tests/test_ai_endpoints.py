"""Automated tests for Describe, Ask, and image validation behavior."""

import asyncio
import struct
import zlib

from fastapi.testclient import TestClient

from app.core.config import Settings
from app.main import create_app
from app.schemas.ai import DetailLevel
from app.services.ai_service import VisionAIProvider, get_ai_provider
from app.services.image_validation import ImageValidator, ValidatedImage


def _make_valid_jpeg() -> bytes:
    """Build a minimal structurally valid 1x1 JPEG byte stream."""
    sof0 = b"\xff\xc0\x00\x0b\x08\x00\x01\x00\x01\x01\x01\x11\x00"
    sos = b"\xff\xda\x00\x08\x01\x01\x00\x00\x3f\x00"
    return b"\xff\xd8\xff\xe0\x00\x04\x00\x00" + sof0 + sos + b"\x00\xff\xd9"


def _make_png_chunk(chunk_type: bytes, data: bytes) -> bytes:
    crc = zlib.crc32(chunk_type + data) & 0xFFFFFFFF
    return struct.pack(">I", len(data)) + chunk_type + data + struct.pack(">I", crc)


def _make_valid_png() -> bytes:
    """Build a minimal structurally valid 1x1 PNG byte stream."""
    ihdr_data = struct.pack(">IIBBBBB", 1, 1, 8, 2, 0, 0, 0)
    idat_data = zlib.compress(b"\x00\x00\x00\x00")
    return (
        b"\x89PNG\r\n\x1a\n"
        + _make_png_chunk(b"IHDR", ihdr_data)
        + _make_png_chunk(b"IDAT", idat_data)
        + _make_png_chunk(b"IEND", b"")
    )


def _make_valid_webp() -> bytes:
    """Build a minimal structurally valid WebP RIFF/VP8 byte stream."""
    vp8_payload = b"\x00" * 10
    vp8_chunk = b"VP8 " + struct.pack("<I", len(vp8_payload)) + vp8_payload
    riff_size = 4 + len(vp8_chunk)
    return b"RIFF" + struct.pack("<I", riff_size) + b"WEBP" + vp8_chunk


class RecordingMockAIProvider(VisionAIProvider):
    """Mock Vision AI provider recording inputs without external calls."""

    def __init__(self) -> None:
        self.last_describe: dict | None = None
        self.last_ask: dict | None = None

    async def describe_scene(
        self,
        image: ValidatedImage,
        *,
        detail_level: DetailLevel,
        language: str,
    ) -> str:
        self.last_describe = {
            "size": image.size_bytes,
            "content_type": image.content_type,
            "detail_level": detail_level,
            "language": language,
        }
        return "A clear walkway ahead with a chair on the left."

    async def answer_question(
        self,
        image: ValidatedImage,
        *,
        question: str,
        language: str,
    ) -> str:
        self.last_ask = {
            "size": image.size_bytes,
            "content_type": image.content_type,
            "question": question,
            "language": language,
        }
        return "The sign indicates Room 204."


class SlowMockAIProvider(VisionAIProvider):
    """Mock provider simulating an upstream timeout."""

    async def describe_scene(
        self,
        image: ValidatedImage,
        *,
        detail_level: DetailLevel,
        language: str,
    ) -> str:
        await asyncio.sleep(0.2)
        return "unreachable"

    async def answer_question(
        self,
        image: ValidatedImage,
        *,
        question: str,
        language: str,
    ) -> str:
        await asyncio.sleep(0.2)
        return "unreachable"


def _build_client(
    *,
    provider: VisionAIProvider | None = None,
    settings: Settings | None = None,
) -> TestClient:
    app_settings = settings or Settings(_env_file=None)
    test_app = create_app(app_settings)
    if provider is not None:
        test_app.dependency_overrides[get_ai_provider] = lambda: provider
    return TestClient(test_app)


# --- Describe endpoint tests ---


def test_describe_valid_jpeg_default_options() -> None:
    provider = RecordingMockAIProvider()
    client = _build_client(provider=provider)
    jpeg_bytes = _make_valid_jpeg()

    response = client.post(
        "/api/v1/ai/describe",
        files={"image": ("capture.jpg", jpeg_bytes, "image/jpeg")},
    )

    assert response.status_code == 200
    body = response.json()
    assert body["status"] == "success"
    assert body["description"] == "A clear walkway ahead with a chair on the left."
    assert isinstance(body["processing_time_ms"], int) and body["processing_time_ms"] >= 0
    assert provider.last_describe == {
        "size": len(jpeg_bytes),
        "content_type": "image/jpeg",
        "detail_level": DetailLevel.CONCISE,
        "language": "en",
    }


def test_describe_accepts_png_and_webp_and_detailed_mode() -> None:
    provider = RecordingMockAIProvider()
    client = _build_client(provider=provider)

    png_response = client.post(
        "/api/v1/ai/describe",
        files={"image": ("frame.png", _make_valid_png(), "image/png")},
        data={"detail_level": "detailed", "language": "AM"},
    )
    assert png_response.status_code == 200
    assert provider.last_describe is not None
    assert provider.last_describe["content_type"] == "image/png"
    assert provider.last_describe["detail_level"] == DetailLevel.DETAILED
    assert provider.last_describe["language"] == "am"

    webp_response = client.post(
        "/api/v1/ai/describe",
        files={"image": ("frame.webp", _make_valid_webp(), "image/webp")},
    )
    assert webp_response.status_code == 200
    assert provider.last_describe["content_type"] == "image/webp"


def test_describe_missing_and_empty_image() -> None:
    client = _build_client(provider=RecordingMockAIProvider())

    missing_res = client.post("/api/v1/ai/describe")
    assert missing_res.status_code == 400
    assert missing_res.json()["error"]["code"] == "MISSING_IMAGE"

    empty_res = client.post(
        "/api/v1/ai/describe",
        files={"image": ("empty.jpg", b"", "image/jpeg")},
    )
    assert empty_res.status_code == 400
    assert empty_res.json()["error"]["code"] == "MISSING_IMAGE"


def test_describe_unsupported_format_and_spoofed_signature() -> None:
    client = _build_client(provider=RecordingMockAIProvider())

    txt_res = client.post(
        "/api/v1/ai/describe",
        files={"image": ("notes.txt", b"hello world", "text/plain")},
    )
    assert txt_res.status_code == 415
    assert txt_res.json()["error"]["code"] == "UNSUPPORTED_IMAGE_FORMAT"

    spoofed_res = client.post(
        "/api/v1/ai/describe",
        files={"image": ("fake.jpg", _make_valid_png(), "image/jpeg")},
    )
    assert spoofed_res.status_code == 415
    assert spoofed_res.json()["error"]["code"] == "UNSUPPORTED_IMAGE_FORMAT"


def test_describe_corrupted_image_data() -> None:
    client = _build_client(provider=RecordingMockAIProvider())

    truncated_jpeg = client.post(
        "/api/v1/ai/describe",
        files={"image": ("broken.jpg", b"\xff\xd8\xff\xe0\x00\x10broken", "image/jpeg")},
    )
    assert truncated_jpeg.status_code == 400
    assert truncated_jpeg.json()["error"]["code"] == "INVALID_IMAGE_DATA"

    bad_crc_png = bytearray(_make_valid_png())
    bad_crc_png[-1] ^= 0xFF
    corrupt_png = client.post(
        "/api/v1/ai/describe",
        files={"image": ("broken.png", bytes(bad_crc_png), "image/png")},
    )
    assert corrupt_png.status_code == 400
    assert corrupt_png.json()["error"]["code"] == "INVALID_IMAGE_DATA"


def test_describe_oversized_image_and_streaming_cutoff() -> None:
    small_limit_settings = Settings(
        _env_file=None,
        max_image_size_bytes=64,
        image_read_chunk_size_bytes=16,
    )
    client = _build_client(
        provider=RecordingMockAIProvider(),
        settings=small_limit_settings,
    )

    oversized_payload = b"\xff\xd8" + (b"\x00" * 128)
    response = client.post(
        "/api/v1/ai/describe",
        files={"image": ("large.jpg", oversized_payload, "image/jpeg")},
    )

    assert response.status_code == 413
    body = response.json()
    assert body["status"] == "error"
    assert body["error"]["code"] == "IMAGE_TOO_LARGE"
    assert body["error"]["details"] == {"max_size_bytes": 64}


def test_image_validator_aborts_streaming_before_reading_entire_file() -> None:
    """Verify ImageValidator stops reading chunks as soon as limit is exceeded."""
    reads = 0

    class TrackingUploadFile:
        content_type = "image/jpeg"
        filename = "stream.jpg"
        closed = False

        async def read(self, size: int = -1) -> bytes:
            nonlocal reads
            reads += 1
            return b"a" * 16

        async def close(self) -> None:
            self.closed = True

    validator = ImageValidator(
        allowed_types=["image/jpeg"],
        max_size_bytes=20,
        chunk_size_bytes=16,
    )
    fake_upload = TrackingUploadFile()

    try:
        asyncio.run(validator.validate(fake_upload))  # type: ignore[arg-type]
        raise AssertionError("Expected ImageTooLargeError")
    except Exception as exc:
        assert type(exc).__name__ == "ImageTooLargeError"

    # Must stop on chunk 2 (32 bytes > 20 bytes) and still close the upload handle.
    assert reads == 2
    assert fake_upload.closed is True


def test_describe_invalid_detail_level_and_invalid_language() -> None:
    client = _build_client(provider=RecordingMockAIProvider())

    bad_detail = client.post(
        "/api/v1/ai/describe",
        files={"image": ("capture.jpg", _make_valid_jpeg(), "image/jpeg")},
        data={"detail_level": "ultra"},
    )
    assert bad_detail.status_code == 400
    assert bad_detail.json()["error"]["code"] == "INVALID_REQUEST"

    bad_lang = client.post(
        "/api/v1/ai/describe",
        files={"image": ("capture.jpg", _make_valid_jpeg(), "image/jpeg")},
        data={"language": "   "},
    )
    assert bad_lang.status_code == 400
    assert bad_lang.json()["error"]["code"] == "INVALID_REQUEST"


def test_describe_provider_unavailable_by_default_and_timeout() -> None:
    default_client = _build_client()
    unavailable_res = default_client.post(
        "/api/v1/ai/describe",
        files={"image": ("capture.jpg", _make_valid_jpeg(), "image/jpeg")},
    )
    assert unavailable_res.status_code == 503
    assert unavailable_res.json()["error"]["code"] == "AI_PROVIDER_UNAVAILABLE"

    timeout_client = _build_client(
        provider=SlowMockAIProvider(),
        settings=Settings(_env_file=None, ai_request_timeout_seconds=0.02),
    )
    timeout_res = timeout_client.post(
        "/api/v1/ai/describe",
        files={"image": ("capture.jpg", _make_valid_jpeg(), "image/jpeg")},
    )
    assert timeout_res.status_code == 504
    assert timeout_res.json()["error"]["code"] == "REQUEST_TIMEOUT"


# --- Ask endpoint tests ---


def test_ask_valid_request_trims_question() -> None:
    provider = RecordingMockAIProvider()
    client = _build_client(provider=provider)
    jpeg_bytes = _make_valid_jpeg()

    response = client.post(
        "/api/v1/ai/ask",
        files={"image": ("sign.jpg", jpeg_bytes, "image/jpeg")},
        data={"question": "   What room number is on the door?   "},
    )

    assert response.status_code == 200
    body = response.json()
    assert body["status"] == "success"
    assert body["answer"] == "The sign indicates Room 204."
    assert isinstance(body["processing_time_ms"], int) and body["processing_time_ms"] >= 0
    assert provider.last_ask == {
        "size": len(jpeg_bytes),
        "content_type": "image/jpeg",
        "question": "What room number is on the door?",
        "language": "en",
    }


def test_ask_question_validation_cases() -> None:
    client = _build_client(provider=RecordingMockAIProvider())
    jpeg = ("sign.jpg", _make_valid_jpeg(), "image/jpeg")

    missing_q = client.post("/api/v1/ai/ask", files={"image": jpeg})
    assert missing_q.status_code == 400
    assert missing_q.json()["error"]["code"] == "EMPTY_QUESTION"

    empty_q = client.post(
        "/api/v1/ai/ask",
        files={"image": jpeg},
        data={"question": ""},
    )
    assert empty_q.status_code == 400
    assert empty_q.json()["error"]["code"] == "EMPTY_QUESTION"

    whitespace_q = client.post(
        "/api/v1/ai/ask",
        files={"image": jpeg},
        data={"question": "   \t\n  "},
    )
    assert whitespace_q.status_code == 400
    assert whitespace_q.json()["error"]["code"] == "EMPTY_QUESTION"

    exact_500 = client.post(
        "/api/v1/ai/ask",
        files={"image": jpeg},
        data={"question": "a" * 500},
    )
    assert exact_500.status_code == 200

    over_500 = client.post(
        "/api/v1/ai/ask",
        files={"image": jpeg},
        data={"question": "a" * 501},
    )
    assert over_500.status_code == 400
    assert over_500.json()["error"]["code"] == "INVALID_QUESTION"
    assert over_500.json()["error"]["details"]["max_length"] == 500


def test_ask_image_validation_and_provider_unavailable() -> None:
    client = _build_client(provider=RecordingMockAIProvider())

    missing_img = client.post(
        "/api/v1/ai/ask",
        data={"question": "What is ahead?"},
    )
    assert missing_img.status_code == 400
    assert missing_img.json()["error"]["code"] == "MISSING_IMAGE"

    unsupported_img = client.post(
        "/api/v1/ai/ask",
        files={"image": ("doc.pdf", b"%PDF-1.7", "application/pdf")},
        data={"question": "What is this?"},
    )
    assert unsupported_img.status_code == 415
    assert unsupported_img.json()["error"]["code"] == "UNSUPPORTED_IMAGE_FORMAT"

    corrupt_img = client.post(
        "/api/v1/ai/ask",
        files={"image": ("bad.jpg", b"\xff\xd8\xff\xe0\x00\x10bad", "image/jpeg")},
        data={"question": "What is this?"},
    )
    assert corrupt_img.status_code == 400
    assert corrupt_img.json()["error"]["code"] == "INVALID_IMAGE_DATA"

    oversized_client = _build_client(
        provider=RecordingMockAIProvider(),
        settings=Settings(_env_file=None, max_image_size_bytes=32, image_read_chunk_size_bytes=16),
    )
    oversized_res = oversized_client.post(
        "/api/v1/ai/ask",
        files={"image": ("big.jpg", b"\xff\xd8" + b"\x00" * 64, "image/jpeg")},
        data={"question": "What is this?"},
    )
    assert oversized_res.status_code == 413
    assert oversized_res.json()["error"]["code"] == "IMAGE_TOO_LARGE"

    unconfigured_client = _build_client()
    unavailable_res = unconfigured_client.post(
        "/api/v1/ai/ask",
        files={"image": ("sign.jpg", _make_valid_jpeg(), "image/jpeg")},
        data={"question": "What is this?"},
    )
    assert unavailable_res.status_code == 503
    assert unavailable_res.json()["error"]["code"] == "AI_PROVIDER_UNAVAILABLE"


def test_describe_normalizes_detail_level_whitespace_and_case() -> None:
    provider = RecordingMockAIProvider()
    client = _build_client(provider=provider)

    trimmed = client.post(
        "/api/v1/ai/describe",
        files={"image": ("scene.jpg", _make_valid_jpeg(), "image/jpeg")},
        data={"detail_level": " concise "},
    )
    assert trimmed.status_code == 200
    assert provider.last_describe["detail_level"] == DetailLevel.CONCISE

    upper = client.post(
        "/api/v1/ai/describe",
        files={"image": ("scene.jpg", _make_valid_jpeg(), "image/jpeg")},
        data={"detail_level": " DETAILED\t"},
    )
    assert upper.status_code == 200
    assert provider.last_describe["detail_level"] == DetailLevel.DETAILED

    blank = client.post(
        "/api/v1/ai/describe",
        files={"image": ("scene.jpg", _make_valid_jpeg(), "image/jpeg")},
        data={"detail_level": "   "},
    )
    assert blank.status_code == 400
    assert blank.json()["error"]["code"] == "INVALID_REQUEST"
    assert blank.json()["error"]["details"] == {
        "field": "detail_level",
        "reason": "Input should be 'concise' or 'detailed'",
    }


def test_describe_large_image_uses_offloaded_validation() -> None:
    import struct
    import zlib

    # Build > 1 MB valid PNG so ImageValidator takes the asyncio.to_thread CRC32 path.
    sig = b"\x89PNG\r\n\x1a\n"

    def png_chunk(ctype: bytes, data: bytes) -> bytes:
        crc = zlib.crc32(ctype + data) & 0xFFFFFFFF
        return struct.pack(">I", len(data)) + ctype + data + struct.pack(">I", crc)

    ihdr = png_chunk(b"IHDR", struct.pack(">IIBBBBB", 16, 16, 8, 2, 0, 0, 0))
    idat = png_chunk(b"IDAT", b"\x00" * (1100 * 1024))
    iend = png_chunk(b"IEND", b"")
    large_png = sig + ihdr + idat + iend
    assert len(large_png) > 1024 * 1024

    provider = RecordingMockAIProvider()
    client = _build_client(provider=provider)
    res = client.post(
        "/api/v1/ai/describe",
        files={"image": ("large.png", large_png, "image/png")},
        data={"detail_level": "concise"},
    )
    assert res.status_code == 200
    assert provider.last_describe["size"] == len(large_png)
