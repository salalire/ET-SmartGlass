"""AI Vision endpoints for scene description and image-based question answering."""

import re
from typing import Annotated

from fastapi import APIRouter, Depends, File, Form, UploadFile
from pydantic import BeforeValidator

from app.core.config import Settings, get_settings
from app.core.exceptions import (
    EmptyQuestionError,
    InvalidQuestionError,
    InvalidRequestError,
)
from app.schemas.ai import (
    AI_ERROR_RESPONSES,
    AskResponse,
    DescribeResponse,
    DetailLevel,
)
from app.services.ai_service import VisionAIService, get_ai_service
from app.services.image_validation import ImageValidator

router = APIRouter(prefix="/ai", tags=["AI"])

_LANGUAGE_CODE_RE = re.compile(r"^[A-Za-z]{2,8}(?:-[A-Za-z0-9]{2,8})*$")


def get_image_validator(settings: Settings = Depends(get_settings)) -> ImageValidator:
    """Construct an ImageValidator configured from application settings."""
    return ImageValidator(
        allowed_types=settings.allowed_image_types,
        max_size_bytes=settings.max_image_size_bytes,
        chunk_size_bytes=settings.image_read_chunk_size_bytes,
    )


def _normalize_detail_level(value: object) -> object:
    """Normalize string detail_level inputs before Pydantic Enum validation."""
    if isinstance(value, str):
        return value.strip().lower()
    return value


NormalizedDetailLevel = Annotated[
    DetailLevel,
    BeforeValidator(_normalize_detail_level),
    Form(description="Desired description detail level ('concise' or 'detailed')."),
]


def _validate_language(raw_language: str) -> str:
    """Normalize and validate an optional language code."""
    cleaned = raw_language.strip()
    if not cleaned or not _LANGUAGE_CODE_RE.match(cleaned):
        raise InvalidRequestError(
            message="Invalid language code provided.",
            details={"field": "language"},
        )
    return cleaned.lower()


def _validate_question(raw_question: str, *, max_length: int) -> str:
    """Trim question whitespace and enforce non-empty and max-length rules."""
    cleaned = raw_question.strip()
    if not cleaned:
        raise EmptyQuestionError()
    if len(cleaned) > max_length:
        raise InvalidQuestionError(
            message=(
                f"The question exceeds the maximum allowed length of {max_length} characters."
            ),
            details={
                "field": "question",
                "max_length": max_length,
                "actual_length": len(cleaned),
            },
        )
    return cleaned


@router.post(
    "/describe",
    response_model=DescribeResponse,
    responses=AI_ERROR_RESPONSES,
    summary="AI Scene Description",
    description="Accept a captured image and return a concise description of the scene.",
)
async def describe_scene(
    image: UploadFile = File(..., description="Captured image (JPEG, PNG, or WebP)."),
    detail_level: NormalizedDetailLevel = DetailLevel.CONCISE,
    language: str = Form("en", description="Preferred response language code."),
    validator: ImageValidator = Depends(get_image_validator),
    ai_service: VisionAIService = Depends(get_ai_service),
) -> DescribeResponse:
    """Validate uploaded image and generate a scene description."""
    normalized_language = _validate_language(language)
    validated_image = await validator.validate(image)
    return await ai_service.describe_scene(
        validated_image,
        detail_level=detail_level,
        language=normalized_language,
    )


@router.post(
    "/ask",
    response_model=AskResponse,
    responses=AI_ERROR_RESPONSES,
    summary="Image-Based Question Answering",
    description="Accept an image and a user question, returning an image-grounded answer.",
)
async def ask_about_image(
    image: UploadFile = File(..., description="Captured image (JPEG, PNG, or WebP)."),
    question: str = Form(..., description="User question about the captured image."),
    language: str = Form("en", description="Preferred response language code."),
    settings: Settings = Depends(get_settings),
    validator: ImageValidator = Depends(get_image_validator),
    ai_service: VisionAIService = Depends(get_ai_service),
) -> AskResponse:
    """Validate uploaded image and question, then return an image-grounded answer."""
    normalized_language = _validate_language(language)
    validated_question = _validate_question(
        question,
        max_length=settings.max_question_length,
    )
    validated_image = await validator.validate(image)
    return await ai_service.answer_question(
        validated_image,
        question=validated_question,
        language=normalized_language,
    )
