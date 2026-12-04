"""Checking files sent by the app. Pure functions."""

from __future__ import annotations

import base64
import binascii
import re
from dataclasses import dataclass
from urllib.parse import quote

MAX_FILE_BYTES = 5 * 1024 * 1024
MAX_NAME_LENGTH = 120

ALLOWED_EXTENSIONS = frozenset(
    {
        "pdf",
        "doc",
        "docx",
        "ppt",
        "pptx",
        "xls",
        "xlsx",
        "odt",
        "txt",
        "md",
        "csv",
        "zip",
        "png",
        "jpg",
        "jpeg",
        "py",
        "java",
        "c",
        "cpp",
        "h",
        "js",
        "ts",
        "dart",
        "ipynb",
    }
)

_UNSAFE = re.compile(r'[\x00-\x1f\x7f"<>:|?*]')


@dataclass(frozen=True, slots=True)
class Upload:
    filename: str
    data: bytes


class UploadRejected(Exception):
    """`reason` is the machine readable code returned to the app."""

    def __init__(self, reason: str) -> None:
        super().__init__(reason)
        self.reason = reason


def clean_filename(name: str) -> str:
    """Drop any folders and characters that do not belong in a file name."""
    base = re.split(r"[/\\]", name)[-1]
    base = _UNSAFE.sub("", base).strip().lstrip(".")
    stem, dot, extension = base.rpartition(".")
    if not dot or not stem or extension.lower() not in ALLOWED_EXTENSIONS:
        raise UploadRejected("file_type_not_allowed")
    return f"{stem[: MAX_NAME_LENGTH - len(extension) - 1]}.{extension}"


def decode_upload(filename: str, data_base64: str) -> Upload:
    name = clean_filename(filename)
    try:
        data = base64.b64decode(data_base64, validate=True)
    except (binascii.Error, ValueError):
        raise UploadRejected("file_not_base64") from None
    if not data:
        raise UploadRejected("file_empty")
    if len(data) > MAX_FILE_BYTES:
        raise UploadRejected("file_too_large")
    return Upload(name, data)


def download_headers(filename: str) -> dict[str, str]:
    """Always a download, never rendered, whatever the file claims to be."""
    plain = filename.encode("ascii", "replace").decode()
    disposition = f"attachment; filename=\"{plain}\"; filename*=UTF-8''{quote(filename)}"
    return {
        "Content-Disposition": disposition,
        "X-Content-Type-Options": "nosniff",
    }
