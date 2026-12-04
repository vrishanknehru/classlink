"""Refuse oversized requests before reading them."""

from __future__ import annotations

from collections.abc import Awaitable, Callable

from fastapi import Request, Response, status
from fastapi.responses import JSONResponse

# The largest legitimate body is one 5 MB file in base64, plus its text fields.
MAX_BODY_BYTES = 8 * 1024 * 1024


async def limit_body(
    request: Request, call_next: Callable[[Request], Awaitable[Response]]
) -> Response:
    length = request.headers.get("content-length", "")
    if length.isdigit() and int(length) > MAX_BODY_BYTES:
        return JSONResponse(
            {"detail": "file_too_large"}, status_code=status.HTTP_413_CONTENT_TOO_LARGE
        )
    return await call_next(request)
