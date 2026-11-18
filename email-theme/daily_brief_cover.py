# -*- coding: utf-8 -*-
"""
daily_brief_cover.py - Bing image of the day as the Daily-Brief email cover.

Fetched at send time and embedded in the message (cid:), so clients that block
remote images still show it. Any failure returns None and the email goes out
without a cover; a missing picture must never stop the brief.
"""

from __future__ import annotations

import json
import urllib.request
from dataclasses import dataclass
from pathlib import Path
from typing import Optional

BING_API = "https://www.bing.com/HPImageArchive.aspx?format=js&idx=0&n=1&mkt=zh-CN"
BING_HOST = "https://www.bing.com"
IMAGE_SIZE = "1280x720"  # about 1.6x the 790px email width; about 100 KB
MAX_BYTES = 3_000_000  # keeps the message well within mailbox size limits
USER_AGENT = "daily-brief-email/1.0"


@dataclass
class Cover:
    data: bytes
    subtype: str  # MIME image subtype, e.g. "jpeg"
    title: str
    credit: str


def _get(url: str, timeout: float) -> bytes:
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(request, timeout=timeout) as response:  # noqa: S310 - fixed https host
        return response.read(MAX_BYTES + 1)


def load_local_cover(path: Path) -> Optional[Cover]:
    """A local .jpg/.png as the cover (no caption), or None if missing/too large/not an image."""
    try:
        data = path.read_bytes()
    except OSError:
        return None
    if len(data) > MAX_BYTES:
        return None
    if data.startswith(b"\xff\xd8"):
        subtype = "jpeg"
    elif data.startswith(b"\x89PNG\r\n\x1a\n"):
        subtype = "png"
    else:
        return None
    return Cover(data=data, subtype=subtype, title="", credit="")


def fetch_bing_cover(timeout: float = 8.0) -> Optional[Cover]:
    """Today's Bing picture, or None on any problem (network, format, size)."""
    try:
        meta = json.loads(_get(BING_API, timeout).decode("utf-8"))
        image = meta["images"][0]
        data = _get(f"{BING_HOST}{image['urlbase']}_{IMAGE_SIZE}.jpg", timeout)
        if not data.startswith(b"\xff\xd8") or len(data) > MAX_BYTES:
            return None
        return Cover(
            data=data,
            subtype="jpeg",
            title=str(image.get("title") or "").strip(),
            credit=str(image.get("copyright") or "").strip(),
        )
    except Exception:
        return None
