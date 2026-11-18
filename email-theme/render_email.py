#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
render_email.py - render a Daily Brief Markdown file into the HTML email.

The email tool only sends: scripts/send-if-ready.ps1 runs this first, then
passes the HTML with --html-file and the cover with
--inline-image daily-brief-cover=<file>.

Usage:
  python render_email.py --brief <brief.md> --out <email.html>
         [--palette amber|teal|indigo] [--no-cover | --cover-file <jpg/png>]
         [--cover-out <path without extension>]

  Cover: today's Bing picture by default, a local .jpg/.png with --cover-file,
  none with --no-cover. When there is a cover and --cover-out is given, the
  picture is written to <cover-out>.<jpg|png> and "COVER_FILE=<path>" is
  printed; the HTML references it as cid:daily-brief-cover. A missing cover
  is only a warning.

  Exit 0 when the HTML was written; 1 on any rendering problem (the caller
  then sends the plain Markdown layout instead).
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path
from typing import Dict, Optional

sys.path.insert(0, str(Path(__file__).resolve().parent))

import daily_brief_cover  # noqa: E402
import daily_brief_theme  # noqa: E402

COVER_CID = "daily-brief-cover"
PALETTES = ("amber", "teal", "indigo")


def markdown_to_html(markdown_text: str) -> str:
    """Markdown -> HTML fragment, with the same options the email tool uses."""
    try:
        import markdown  # type: ignore[import-not-found]
    except ImportError as exc:
        raise RuntimeError("缺少 markdown 依赖，请运行：python -m pip install --user markdown") from exc
    return markdown.markdown(markdown_text, extensions=["extra", "sane_lists", "nl2br"], output_format="html5")


def render_html(markdown_text: str, cover: Optional[Dict[str, str]] = None, palette: str = "amber") -> str:
    """The complete Daily Brief email document. Raises on any problem."""
    return daily_brief_theme.render_daily_brief(markdown_text, markdown_to_html, cover=cover, palette=palette)


def load_cover(no_cover: bool, cover_file: Optional[str]):
    if no_cover:
        return None
    try:
        cover = daily_brief_cover.load_local_cover(Path(cover_file)) if cover_file else daily_brief_cover.fetch_bing_cover()
    except Exception:
        cover = None
    if cover is None:
        print("[WARN] cover image unavailable, rendering without it.", file=sys.stderr)
    return cover


def main() -> int:
    parser = argparse.ArgumentParser(description="Render a Daily Brief Markdown file into the HTML email.")
    parser.add_argument("--brief", required=True, help="The brief Markdown file.")
    parser.add_argument("--out", required=True, help="Where to write the HTML.")
    parser.add_argument("--palette", choices=PALETTES, default="amber")
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--no-cover", action="store_true", help="No cover picture.")
    group.add_argument("--cover-file", help="A local .jpg/.png as the cover instead of today's Bing picture.")
    parser.add_argument("--cover-out", help="Write the cover to <cover-out>.<jpg|png> (no cover is used without it).")
    args = parser.parse_args()

    markdown_text = Path(args.brief).read_text(encoding="utf-8")
    markdown_to_html("")  # a missing markdown package fails here, before any cover download
    cover = load_cover(args.no_cover or not args.cover_out, args.cover_file)
    cover_info = None
    cover_path = None
    if cover is not None:
        cover_path = Path(f"{args.cover_out}.{'jpg' if cover.subtype == 'jpeg' else cover.subtype}")
        cover_info = {"src": f"cid:{COVER_CID}", "title": cover.title, "credit": cover.credit}

    html_text = render_html(markdown_text, cover_info, args.palette)

    # The cover first: an HTML file on disk always has its picture next to it.
    if cover_path is not None:
        cover_path.parent.mkdir(parents=True, exist_ok=True)
        cover_path.write_bytes(cover.data)
        print(f"COVER_FILE={cover_path}")
    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_bytes(html_text.encode("utf-8"))
    print(f"EMAIL_HTML={out} ({len(html_text.encode('utf-8'))} bytes)")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except SystemExit:
        raise
    except Exception as exc:
        print(f"[ERROR] {exc}", file=sys.stderr)
        raise SystemExit(1)
