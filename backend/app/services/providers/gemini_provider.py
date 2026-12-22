"""Google Gemini Developer API provider implementing VisionAIProvider."""

import asyncio
import base64
import json
import logging
import time
from typing import Any, Literal

import httpx
from pydantic import SecretStr

from app.core.exceptions import AIProviderUnavailableError, AIRequestTimeoutError
from app.schemas.ai import DetailLevel
from app.services.ai_service import VisionAIProvider
from app.services.image_validation import ValidatedImage

logger = logging.getLogger("et_smartglass.providers.gemini")

_JSON_OFFLOAD_MIN_BYTES = 1024 * 1024

_BASE_SYSTEM_INSTRUCTION = (
    "You are an assistive smart-glasses vision assistant for a person with "
    "visual impairments. Provide clear, accurate, plain text suitable for "
    "Text-to-Speech playback. Do not use markdown formatting, bullet points, "
    "asterisks, or emojis. Describe only what is clearly visible in the image; "
    "do not guess or invent unseen details. When relevant, mention immediate "
    "obstacles, hazards, signage, and relative directions such as left, right, "
    "or ahead."
)


class GeminiVisionAIProvider(VisionAIProvider):
    """Concrete VisionAIProvider using Google's Gemini Developer REST API."""

    def __init__(
        self,
        *,
        http_client: httpx.AsyncClient,
        api_key: SecretStr,
        model: str = "gemini-3.8-flash",
        base_url: str = "https://generativelanguage.googleapis.com/v1beta",
        thinking_level: Literal["low", "medium", "high"] | None = "low",
        max_output_tokens: int = 1024,
        temperature: float = 0.3,
    ) -> None:
        if not api_key.get_secret_value().strip():
            raise AIProviderUnavailableError()
        self._http_client = http_client
        self._api_key = api_key
        self._model = model.strip()
        self._base_url = base_url.rstrip("/")
        self._thinking_level = thinking_level
        self._max_output_tokens = max_output_tokens
        self._temperature = temperature

    def __repr__(self) -> str:
        return (
            f"GeminiVisionAIProvider(model={self._model!r}, "
            f"thinking_level={self._thinking_level!r})"
        )

    @property
    def endpoint_url(self) -> str:
        """Return the Gemini generateContent endpoint URL without credentials."""
        return f"{self._base_url}/models/{self._model}:generateContent"

    async def describe_scene(
        self,
        image: ValidatedImage,
        *,
        detail_level: DetailLevel,
        language: str,
    ) -> str:
        """Generate an accessibility-oriented scene description via Gemini."""
        if detail_level == DetailLevel.CONCISE:
            prompt = (
                "Describe the scene in 1 to 3 concise sentences, prioritizing "
                "nearby obstacles, people, and key surroundings. "
                f"Respond in language '{language}'."
            )
        else:
            prompt = (
                "Describe the scene thoroughly in clear, organized plain "
                "sentences covering spatial layout, objects, people, visible "
                "text, and potential hazards. "
                f"Respond in language '{language}'."
            )

        return await self._generate_content(image=image, prompt=prompt)

    async def answer_question(
        self,
        image: ValidatedImage,
        *,
        question: str,
        language: str,
    ) -> str:
        """Answer a user's question grounded in the uploaded image via Gemini."""
        prompt = (
            "Answer the user's question directly and concisely using only what "
            "is visible in the image. If the answer cannot be determined or "
            "read clearly from the image, state that clearly. "
            f"Respond in language '{language}'. Question: {question}"
        )
        return await self._generate_content(image=image, prompt=prompt)

    def _build_request_payload(
        self,
        *,
        image: ValidatedImage,
        prompt: str,
    ) -> dict[str, Any]:
        """Construct an official Gemini generateContent REST JSON payload."""
        encoded_image = base64.b64encode(image.content).decode("ascii")
        generation_config: dict[str, Any] = {
            "temperature": self._temperature,
            "maxOutputTokens": self._max_output_tokens,
        }
        if self._thinking_level is not None:
            generation_config["thinkingConfig"] = {
                "thinkingLevel": self._thinking_level,
            }

        return {
            "systemInstruction": {
                "parts": [{"text": _BASE_SYSTEM_INSTRUCTION}],
            },
            "contents": [
                {
                    "role": "user",
                    "parts": [
                        {
                            "inlineData": {
                                "mimeType": image.content_type,
                                "data": encoded_image,
                            }
                        },
                        {"text": prompt},
                    ],
                }
            ],
            "generationConfig": generation_config,
        }

    def _encode_payload_bytes(self, *, image: ValidatedImage, prompt: str) -> bytes:
        """Build compact UTF-8 JSON bytes for the Gemini generateContent request."""
        payload = self._build_request_payload(image=image, prompt=prompt)
        return json.dumps(
            payload,
            separators=(",", ":"),
            ensure_ascii=False,
            allow_nan=False,
        ).encode("utf-8")

    async def _generate_content(self, *, image: ValidatedImage, prompt: str) -> str:
        """Send a generateContent request and normalize errors/output safely."""
        headers = {
            "x-goog-api-key": self._api_key.get_secret_value(),
            "Content-Type": "application/json",
        }
        encode_started = time.perf_counter()
        if image.size_bytes >= _JSON_OFFLOAD_MIN_BYTES:
            payload_bytes = await asyncio.to_thread(
                self._encode_payload_bytes,
                image=image,
                prompt=prompt,
            )
        else:
            payload_bytes = self._encode_payload_bytes(image=image, prompt=prompt)
        encode_ms = int((time.perf_counter() - encode_started) * 1000)

        upstream_started = time.perf_counter()
        try:
            response = await self._http_client.post(
                self.endpoint_url,
                headers=headers,
                content=payload_bytes,
            )
        except httpx.TimeoutException as exc:
            logger.warning("Gemini API request timed out model=%s", self._model)
            raise AIRequestTimeoutError() from exc
        except httpx.RequestError as exc:
            logger.warning(
                "Gemini API network error model=%s error_type=%s",
                self._model,
                type(exc).__name__,
            )
            raise AIProviderUnavailableError() from exc
        upstream_ms = int((time.perf_counter() - upstream_started) * 1000)

        if response.status_code != 200:
            self._handle_error_status(response)

        logger.info(
            "Gemini request completed model=%s status=%d encode_ms=%d upstream_ms=%d payload_bytes=%d",
            self._model,
            response.status_code,
            encode_ms,
            upstream_ms,
            len(payload_bytes),
        )
        return self._extract_response_text(response)

    def _handle_error_status(self, response: httpx.Response) -> None:
        """Log non-sensitive upstream status metadata and raise standardized error."""
        status_code = response.status_code
        provider_status = "unknown"
        try:
            err_body = response.json()
            if isinstance(err_body, dict):
                err_obj = err_body.get("error")
                if isinstance(err_obj, dict) and isinstance(err_obj.get("status"), str):
                    provider_status = err_obj["status"]
        except ValueError:
            pass

        if status_code in (401, 403):
            logger.error(
                "Gemini API authentication/permission failure status=%d provider_status=%s",
                status_code,
                provider_status,
            )
            raise AIProviderUnavailableError()

        if status_code == 429:
            logger.warning(
                "Gemini API rate limit or quota exhausted status=%d provider_status=%s",
                status_code,
                provider_status,
            )
            raise AIProviderUnavailableError()

        if status_code == 504:
            logger.warning(
                "Gemini API upstream gateway timeout status=%d provider_status=%s",
                status_code,
                provider_status,
            )
            raise AIRequestTimeoutError()

        logger.warning(
            "Gemini API request failed status=%d provider_status=%s model=%s",
            status_code,
            provider_status,
            self._model,
        )
        raise AIProviderUnavailableError()

    def _extract_response_text(self, response: httpx.Response) -> str:
        """Parse and validate text output from a Gemini generateContent JSON response."""
        try:
            data = response.json()
        except ValueError as exc:
            logger.warning("Gemini API returned invalid JSON")
            raise AIProviderUnavailableError() from exc

        if not isinstance(data, dict):
            logger.warning("Gemini API returned unexpected non-object payload")
            raise AIProviderUnavailableError()

        candidates = data.get("candidates")
        if not isinstance(candidates, list) or not candidates:
            feedback = data.get("promptFeedback")
            block_reason = (
                feedback.get("blockReason") if isinstance(feedback, dict) else None
            )
            logger.warning(
                "Gemini API returned no candidates block_reason=%s",
                block_reason,
            )
            raise AIProviderUnavailableError()

        first = candidates[0]
        if not isinstance(first, dict):
            logger.warning("Gemini API candidate entry is malformed")
            raise AIProviderUnavailableError()

        content = first.get("content")
        parts = content.get("parts") if isinstance(content, dict) else None
        if not isinstance(parts, list):
            logger.warning(
                "Gemini API candidate missing content parts finish_reason=%s",
                first.get("finishReason"),
            )
            raise AIProviderUnavailableError()

        text_segments: list[str] = []
        for part in parts:
            if not isinstance(part, dict):
                continue
            if part.get("thought") is True:
                continue
            text_value = part.get("text")
            if isinstance(text_value, str) and text_value.strip():
                text_segments.append(text_value.strip())

        combined = " ".join(text_segments).strip()
        if not combined:
            logger.warning(
                "Gemini API candidate yielded empty text finish_reason=%s",
                first.get("finishReason"),
            )
            raise AIProviderUnavailableError()

        return combined
