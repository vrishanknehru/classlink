"""Rotating BLE session tokens.

A token is what a phone serves over its ClassLink GATT characteristic. It carries
no student or teacher identifier. There are two versions:

    v1 (teacher, 17 bytes): version | session alias (4) | epoch (4) | HMAC tag (8)
    v2 (relay,   21 bytes): version | session alias (4) | epoch (4) | relay ref (4) | tag (8)

The tag is HMAC-SHA256 over every field before it plus the session id, keyed
with a server side secret. A v2 token is issued only to a student who checked
in directly from the teacher's phone; `relay_ref` names that student's
attendance record without revealing who they are. A photographed or relayed
token stops working once its epoch falls outside the grace window.
"""

from __future__ import annotations

import hashlib
import hmac
import struct
from dataclasses import dataclass
from uuid import UUID

TOKEN_VERSION = 1
RELAY_TOKEN_VERSION = 2
TOKEN_LENGTH = 1 + 4 + 4 + 8
RELAY_TOKEN_LENGTH = 1 + 4 + 4 + 4 + 8
_TAG_LENGTH = 8


@dataclass(frozen=True, slots=True)
class ParsedToken:
    alias: str
    epoch: int
    tag: bytes
    relay_ref: str | None = None

    @property
    def is_relay(self) -> bool:
        return self.relay_ref is not None


def epoch_for(timestamp: float, period_seconds: int) -> int:
    return int(timestamp // period_seconds)


def _header(alias: bytes, epoch: int, relay_ref: bytes | None) -> bytes:
    if relay_ref is None:
        return struct.pack(">B4sI", TOKEN_VERSION, alias, epoch)
    return struct.pack(">B4sI4s", RELAY_TOKEN_VERSION, alias, epoch, relay_ref)


def _tag(secret: bytes, session_id: UUID, header: bytes) -> bytes:
    return hmac.new(secret, header + session_id.bytes, hashlib.sha256).digest()[:_TAG_LENGTH]


def make_token(secret: bytes, session_id: UUID, alias_hex: str, epoch: int) -> bytes:
    header = _header(bytes.fromhex(alias_hex), epoch, None)
    return header + _tag(secret, session_id, header)


def make_relay_token(
    secret: bytes, session_id: UUID, alias_hex: str, epoch: int, relay_ref_hex: str
) -> bytes:
    header = _header(bytes.fromhex(alias_hex), epoch, bytes.fromhex(relay_ref_hex))
    return header + _tag(secret, session_id, header)


def parse_token(raw: bytes) -> ParsedToken | None:
    """Split a token into its parts, or return None if it is malformed."""
    if len(raw) == TOKEN_LENGTH and raw[0] == TOKEN_VERSION:
        _, alias, epoch = struct.unpack(">B4sI", raw[:9])
        return ParsedToken(alias=alias.hex(), epoch=epoch, tag=raw[9:])
    if len(raw) == RELAY_TOKEN_LENGTH and raw[0] == RELAY_TOKEN_VERSION:
        _, alias, epoch, ref = struct.unpack(">B4sI4s", raw[:13])
        return ParsedToken(alias=alias.hex(), epoch=epoch, tag=raw[13:], relay_ref=ref.hex())
    return None


def tag_is_valid(secret: bytes, session_id: UUID, token: ParsedToken) -> bool:
    ref = bytes.fromhex(token.relay_ref) if token.relay_ref is not None else None
    header = _header(bytes.fromhex(token.alias), token.epoch, ref)
    return hmac.compare_digest(_tag(secret, session_id, header), token.tag)


def epoch_is_fresh(token_epoch: int, now_epoch: int, grace_epochs: int) -> bool:
    """Accept the current epoch, up to `grace_epochs` old, and one ahead for clock skew."""
    return now_epoch - grace_epochs <= token_epoch <= now_epoch + 1
