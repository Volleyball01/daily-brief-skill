# -*- coding: utf-8 -*-
"""
daily_brief_theme.py - Editorial HTML layout for the Daily-Brief morning email.

The Daily-Brief writer produces Markdown with four fixed sections (weather,
news, deep reading, daily note). This module lays that Markdown out as a
single-column, table-based email with inline styles, so the design survives
clients that drop <style> blocks or <body> styles (Gmail, Outlook, mobile apps).

Rules:
- Content is never rewritten or dropped. Anything the parser does not
  recognise is rendered through a generic styled path.
- No images, web fonts or scripts. The <style> block only carries mobile and
  dark-mode refinements; the layout works without it.

Used via: send_mail.py --markdown --theme daily-brief
"""

from __future__ import annotations

import html
import re
import string
from typing import Callable, Dict, List, Optional, Tuple

MarkdownFn = Callable[[str], str]

# ---------------------------------------------------------------------------
# Design tokens
# ---------------------------------------------------------------------------

# Amber accent on warm paper (card ~5000K white). Alerts use coral so they stay
# distinct from the amber accent.
C = {
    "page": "#f4efe5",
    "card": "#fffcf6",
    "ink": "#1f1d1a",
    "text": "#3a3733",
    "muted": "#7d776e",
    "rule": "#ece4d6",
    "accent": "#9a6212",
    "link": "#8a5710",
    "btn_border": "#e2cfae",
    "panel": "#f8f1e3",
    "panel_border": "#ecdfc7",
    "tip": "#fffdf9",
    "reading": "#f7f0e3",
    "motto": "#fbf2e2",
    "warn_bg": "#fde8e4",
    "warn_text": "#a3352a",
    "sand_bg": "#f4e8cc",
    "sand_text": "#7a5a12",
    "rainbow_bg": "#edf2fa",
    "rainbow_text": "#3a5a8c",
    "unsure_bg": "#efebe4",
    "sky_panel": "#fbf6ec",
    "sky_night": "#e4dccd",
    "sky_day": "#f2c46a",
    "seg_off": "#ebe3d4",
    "humidity": "#7fa7c9",
}

# Category icons of the 本周时令 tiles (the skill's add-seasonal-line.ps1 labels).
SEASON_ICONS = {"蔬菜": "🥬", "水果": "🍊", "海鲜": "🐟", "观赏": "🍁", "风物": "🏮"}

# Scales for the 日照与环境 tiles. Hues follow the conventional AQI colours
# (US EPA: green, yellow, orange, red, purple, maroon) and the WHO UV index
# colours, softened to sit with the warm paper background.
US_AQI_LEVELS = [("良好", "#5cb85c"), ("中等", "#e0bf3a"), ("对敏感人群不健康", "#ee8e3a"),
                 ("不健康", "#e0533f"), ("非常不健康", "#9b4f9c"), ("危险", "#7a2f3b")]
UV_LEVELS = [("低", "#5cb85c"), ("中等", "#e0bf3a"), ("高", "#ee8e3a"), ("很高", "#e0533f"), ("极高", "#9b4f9c")]
# The grade word in the same hue as its segment, darker on paper and lighter in
# dark mode (each at least 5:1 against its tile).
LEVEL_TEXT = [("#2f7a34", "#7fcc7f"), ("#866700", "#e6c552"), ("#ad4f0c", "#f0a35e"),
              ("#b3261e", "#f08473"), ("#7d3f7e", "#cf98d0"), ("#7a2f3b", "#e38a96")]
# '良好 · 美标 AQI 42（白天预测最高）', as add-weather-extras.ps1 writes it.
_US_AQI_RE = re.compile(r"^\s*(\S+?)\s*·\s*美标\s*AQI\s*(\d+)")
# The tile shows a shorter name for the 101-150 category; the Markdown keeps the official one.
_US_AQI_SHORT = {"对敏感人群不健康": "敏感人群注意"}
# An item the script could not fill: 暂不可用 / 今日暂无数据 / 数据不足（…）.
_STATUS_RE = re.compile(r"^\s*(暂不可用|今日暂无数据|数据不足)")
SOURCE_LINKS = {"Open-Meteo": "https://open-meteo.com/", "Copernicus CAMS": "https://atmosphere.copernicus.eu/",
                "环境省そらまめ君": "https://soramame.env.go.jp/"}
# Station air line: '良好 · 今日日均 PM2.5 预计约 7 µg/m³（美标 AQI 41）· 八尾站截至 8 时近 6 小时实测',
# or near the 良好/中等 boundary '良好～中等 · 今日日均 PM2.5 预计约 9 µg/m³（接近美标 AQI 50）· …'.
# Schema 6 said '今日白天预计 PM2.5 约 7 µg/m³' (the daytime mean); both are read.
# Groups: grade, 日均 (None for the daytime wording), µg/m³, 接近, AQI.
_STATION_EST_RE = re.compile(r"^\s*(\S+?)\s*·\s*今日(?:(日均)\s*PM2\.5\s*预计约|白天预计\s*PM2\.5\s*约)\s*(\d+)\s*µg/m³（(接近)?美标\s*AQI\s*(\d+)）")
_AIR_BAND = "良好～中等"
# The earlier station wording (schema 5): '良好 · 美标 AQI 38 · 过去 24 小时 PM2.5 3–12 µg/m³（八尾站实测，截至 7 时）'.
_STATION_PM_RE = re.compile(r"过去\s*24\s*小时\s*PM2\.5\s*(\d+(?:[–-]\d+)?)")
# UV line: '中等 · 最高 4（11–14 时需防晒）' (or an older '中等 · 4').
_UV_RE = re.compile(r"^(?:最高\s*)?(\d+)(?:（(\d+[–-]\d+)\s*时需防晒）)?")

# ---------------------------------------------------------------------------
# Weather visuals: headline colour, rain bar, full-moon card
# ---------------------------------------------------------------------------

# The one-line weather is coloured by kind of weather. First match wins; notes in
# brackets and negations ("全天无雨", "无晴") are removed before matching.
# (pattern, icon, tone)
WX_RULES = [
    (r"雷|冰雹|雹|ひょう", "⛈️", "thunder"),
    (r"雪|ゆき|霰|冻雨|凍雨|霙|みぞれ", "❄️", "snow"),
    (r"暴风|暴風|强风|強風|大风|风大|风很大|風が強|龙卷|竜巻|台风(过境|登陆|直击|接近|来袭)|台風(上陸|接近)", "🌀", "wind"),
    # No rainbow rule here: the rainbow style follows the brief's "- 彩虹：" line
    # (finalize writes it when showers and low sunshine meet), never the wording.
    (r"(晴|はれ).*(雨|時雨|しぐれ)|(雨|時雨|しぐれ).*(晴|はれ)", "🌦️", "rain"),
    (r"雨|時雨|しぐれ", "🌧️", "rain"),
    (r"雾|霧|霾|沙尘|扬沙|浮尘|黄砂|黄沙|もや|かすみ", "🌫️", "grey"),
    (r"酷热|酷暑|暑热|炎热|高温|猛暑|极端高温", "🔥", "heat"),
    (r"寒潮|严寒|嚴寒|酷寒|冰冻|霜冻|大幅降温|真冬日", "🥶", "cold"),
    (r"(晴|はれ).*([云雲曇阴陰]|くもり)|([云雲曇阴陰]|くもり).*(晴|はれ)", "⛅", "partly"),
    (r"[阴陰曇]|くもり", "☁️", "grey"),
    (r"[云雲]", "⛅", "grey"),
    (r"晴|はれ", "☀️", "sun"),
]
# tone: (on paper, in dark mode)
WX_TONES = {
    "thunder": ("#5b4a9e", "#b3a6ee"), "snow": ("#7d93a8", "#bccbd9"), "wind": ("#2e6b75", "#7fc3cd"),
    "rain": ("#2f6496", "#8fbbe3"), "grey": ("#6f6a62", "#c2bcb2"), "heat": ("#c0392b", "#f08a7e"),
    "cold": ("#3f6e99", "#9cc1e4"), "partly": ("#b5651d", "#e8a866"), "sun": ("#d0711a", "#f0a85a"),
}
# Rainbow letters (on paper, in dark mode): at least 4:1 against the card in both.
RAINBOW = [("#c43a4d", "#e0707f"), ("#b8541f", "#e8873a"), ("#a86a00", "#d9a700"), ("#3f8a3b", "#6dbb67"),
           ("#2a78b5", "#5aa7e0"), ("#5b5fc7", "#8f93ee"), ("#8e4fb5", "#b583da")]
_WX_BRACKETS = re.compile(r"[（(][^）)]*[）)]")
_WX_NEGATION = re.compile(r"(无|不|少|没有)(雨|降水|晴|雪)")


def weather_style(text: str) -> Tuple[str, Optional[str]]:
    """(icon, tone) for the one-line weather; tone None = plain ink."""
    clean = _WX_NEGATION.sub("", _WX_BRACKETS.sub("", re.sub(r"<[^>]+>", "", text)))
    for pattern, icon, tone in WX_RULES:
        if re.search(pattern, clean):
            return icon, tone
    return "🌤️", None


# Rain probability: one continuous blue bar; each period's colour holds in the
# middle of its cell and blends into the next. Clients without gradients
# (Outlook desktop) get the wettest period's colour as a plain background.
RAIN_RAMP = ("#f1f5f8", "#c9dbe9", "#8fb3d1")   # 0 % → 50 % → 100 %


def _mix(a: str, b: str, f: float) -> str:
    pa = [int(a[i:i + 2], 16) for i in (1, 3, 5)]
    pb = [int(b[i:i + 2], 16) for i in (1, 3, 5)]
    return "#" + "".join(f"{round(x + (y - x) * f):02x}" for x, y in zip(pa, pb))


def rain_colour(pop: int) -> str:
    f = max(0, min(pop, 100)) / 100
    return _mix(RAIN_RAMP[0], RAIN_RAMP[1], f * 2) if f <= 0.5 else _mix(RAIN_RAMP[1], RAIN_RAMP[2], (f - 0.5) * 2)


# Full moon (lit ≥ 98 %, about two days a month): the 月相 tile becomes a night
# sky drawn in pure CSS (no images, so nothing turns into an attachment) with
# an emoji moon. The sky is seeded by the brief's date: every full moon gets
# its own sky, the same date always the same one. Clients without multiple
# gradient backgrounds show plain navy.
FULL_MOON_MIN = 98
_FULL_MOON_RE = re.compile(r"满月\s*·\s*(\d+)\s*%")


def css_starfield(seed: int, n: int = 120) -> str:
    """About 9 KB of background-image layers (the 'slim' starfield).

    Magnitudes follow a power law (many faint, few bright: N(<m) ∝ 10^(0.6 m)),
    brightness 10^(-0.4 m); bright stars keep a slight tint, a soft two-stop
    edge and a faint halo, faint ones are one plain soft dot. Then a faint
    glow band and the night gradient.
    """
    import math
    import random

    rng = random.Random(seed)
    mags = sorted(math.log10(1 + rng.random() * (10 ** 3.6 - 1)) / 0.6 for _ in range(n))
    layers = []
    for m in mags:   # bright first = drawn on top
        flux = 10 ** (-0.4 * m)
        size = 0.4 + 1.5 * flux ** 0.5
        a = min(1.0, 0.16 + 0.95 * flux ** 0.35)
        x, y = round(rng.uniform(0, 100)), round(rng.uniform(0, 100))
        temp = rng.gauss(0, 0.35)
        if m < 3.0:
            c = f"{int(225 + 25 * max(temp, 0))},{int(228 + 10 * (1 - abs(temp)))},{int(255 - 50 * max(temp, 0))}"
            layers.append(f"radial-gradient(circle at {x}% {y}%,rgba({c},{a:.1f}) 0,"
                          f"rgba({c},{a * .45:.1f}) {size:.1f}px,transparent {size * 2.2:.0f}px)")
            if m < 1.6:
                layers.append(f"radial-gradient(circle at {x}% {y}%,rgba({c},{a * .16:.2f}),transparent {size * 6:.0f}px)")
        else:
            layers.append(f"radial-gradient(circle at {x}% {y}%,rgba(230,236,255,{a:.1f}),transparent {size * 1.6:.1f}px)")
    layers.append("radial-gradient(ellipse 90% 30% at 35% 85%,rgba(150,170,225,.1),transparent 70%)")
    layers.append("linear-gradient(160deg,#121b33,#1d2b4d 55%,#28406a)")
    return ",".join(layers)


# Dark-mode overrides, applied through the <style> block by clients that support it.
DARK = {
    "page": "#141311",
    "card": "#1c1b18",
    "ink": "#f2efe9",
    "text": "#d6d1c8",
    "muted": "#9d978c",
    "rule": "#34312b",
    "accent": "#e3b56b",
    "link": "#ebc27f",
    "btn_border": "#5e4a26",
    "panel": "#26211a",
    "panel_border": "#3a3122",
    "tip": "#1f1b15",
    "reading": "#26221b",
    "motto": "#2b251b",
    "warn_bg": "#3a1e1a",
    "warn_text": "#f2a497",
    "sand_bg": "#3a3120",
    "sand_text": "#e5c98c",
    "rainbow_bg": "#1e2534",
    "rainbow_text": "#b6c8ea",
    "unsure_bg": "#2b2823",
    "sky_panel": "#211e19",
    "sky_night": "#36322b",
    "sky_day": "#b98c35",
    "seg_off": "#3a352d",
    "humidity": "#5d84a6",
}

# Alternative accent families (settings panel: email.palette). Each overrides
# the accent-related tokens of the amber base above; amber is the default.
PALETTES: Dict[str, Tuple[Dict[str, str], Dict[str, str]]] = {
    "amber": ({}, {}),
    "teal": (
        {"accent": "#2f6f62", "link": "#2b6a5d", "btn_border": "#b9d5cc", "panel": "#eef5f1",
         "panel_border": "#d6e6df",
         "sky_panel": "#f6faf8", "sky_night": "#d7e5df", "seg_off": "#dde8e3"},
        {"accent": "#7fc7b5", "link": "#8fd3c1", "btn_border": "#2f5a50", "panel": "#1c2623",
         "panel_border": "#2b3a35", "tip": "#17201d",
         "sky_panel": "#19221f", "sky_night": "#2a3833", "seg_off": "#2c3a35"},
    ),
    "indigo": (
        {"accent": "#3b5b9a", "link": "#34558f", "btn_border": "#c3cfe6", "panel": "#eff2f9",
         "panel_border": "#dbe2f0",
         "sky_panel": "#f7f8fc", "sky_night": "#d9dfec", "seg_off": "#dfe4ef"},
        {"accent": "#9db4e6", "link": "#a9bff0", "btn_border": "#3a4d75", "panel": "#1d2230",
         "panel_border": "#2c3448", "tip": "#181c27",
         "sky_panel": "#1a1e29", "sky_night": "#2b3244", "seg_off": "#2d3446"},
    ),
}
DEFAULT_PALETTE = "amber"
_WX_DARK_CSS = "".join(f".db-wx-{k}{{color:{dark}!important;}}" for k, (_, dark) in WX_TONES.items()) + "".join(
    f".db-rb{i}{{color:{dark}!important;}}" for i, (_, dark) in enumerate(RAINBOW))
_BASE_LIGHT = dict(C)
_BASE_DARK = dict(DARK)


def use_palette(name: str) -> None:
    """Switch the active tokens (C / DARK) to a palette; unknown names fall back to amber."""
    light, dark = PALETTES.get(name, PALETTES[DEFAULT_PALETTE])
    C.clear()
    C.update(_BASE_LIGHT, **light)
    DARK.clear()
    DARK.update(_BASE_DARK, **dark)

FONT_SANS = (
    "-apple-system,BlinkMacSystemFont,'Segoe UI','PingFang SC','Hiragino Sans GB',"
    "'Microsoft YaHei','Noto Sans CJK SC','Noto Sans SC',Arial,sans-serif"
)
FONT_SERIF = (
    "'Noto Serif SC','Source Han Serif SC','Noto Serif CJK SC','Songti SC','STSong',"
    "Georgia,'Microsoft YaHei',serif"
)

CSS_TEMPLATE = string.Template("""
body{margin:0!important;padding:0!important;width:100%!important;-webkit-text-size-adjust:100%;-ms-text-size-adjust:100%;}
table{border-collapse:collapse;}
a{word-break:break-word;}
@media screen and (max-width:600px){
.db-outer{padding:0!important;}
.db-card{border-radius:0!important;}
.db-cover{border-radius:0!important;}
.db-px{padding-left:20px!important;padding-right:20px!important;}
.db-date{font-size:30px!important;}
.db-inner{padding-left:16px!important;padding-right:16px!important;}
.db-evmain{display:block!important;width:auto!important;padding:0!important;}
.db-evside{display:block!important;width:auto!important;border-left:0!important;padding:12px 0 0!important;text-align:left!important;}
.db-evbtn{padding-top:10px!important;height:auto!important;}
.db-evrows{margin:8px 0 0!important;}
}
@media (prefers-color-scheme:dark){
.db-page{background:$page!important;}
.db-card{background:$card!important;}
.db-ink{color:$ink!important;}
.db-text{color:$text!important;}
.db-muted{color:$muted!important;}
.db-rule{border-color:$rule!important;}
.db-panel{background:$panel!important;border-color:$panel_border!important;}
.db-tip{background:$tip!important;}
.db-reading{background:$reading!important;}
.db-motto{background:$motto!important;}
.db-accent{color:$accent!important;}
.db-bar{background:$accent!important;}
.db-warn{background:$warn_bg!important;color:$warn_text!important;}
.db-sand{background:$sand_bg!important;color:$sand_text!important;}
.db-rainbow{background:$rainbow_bg!important;color:$rainbow_text!important;}
.db-unsure{background:$unsure_bg!important;color:$text!important;}
$wx_dark
.db-link{color:$link!important;}
.db-btn{border-color:$btn_border!important;}
.db-sky{background:$sky_panel!important;}
.db-sky-night{background:$sky_night!important;}
.db-sky-day{background:$sky_day!important;}
.db-seg-off{background:$seg_off!important;}
.db-humidity{background:$humidity!important;}
.db-lv0{color:#7fcc7f!important;}
.db-lv1{color:#e6c552!important;}
.db-lv2{color:#f0a35e!important;}
.db-lv3{color:#f08473!important;}
.db-lv4{color:#cf98d0!important;}
.db-lv5{color:#e38a96!important;}
}
""")

KICKERS = {
    "weather": "OUTDOORS",  # 今日户外环境; WEATHER for the older 今日天气 heading
    "weather-old": "WEATHER",
    "news": "TOP STORIES",
    "reading": "WORTH READING",
    "motto": "A NOTE FOR TODAY",
    "events": "THIS WEEKEND",
    "music": "ON REPEAT",
    "trends": "WHAT PEOPLE SEARCHED",
}

# ---------------------------------------------------------------------------
# Small helpers
# ---------------------------------------------------------------------------


FRAGMENT_STYLES = {
    "p": "margin:0 0 12px;",
    "ul": "margin:0 0 12px;padding-left:22px;",
    "ol": "margin:0 0 12px;padding-left:24px;",
    "li": "margin:0 0 8px;",
    "h1": "margin:0 0 12px;font-size:20px;line-height:1.4;",
    "h2": "margin:0 0 12px;font-size:19px;line-height:1.4;",
    "h3": "margin:16px 0 8px;font-size:17px;line-height:1.45;",
    "h4": "margin:14px 0 6px;font-size:16px;line-height:1.45;",
    "h5": "margin:12px 0 6px;font-size:15px;",
    "h6": "margin:12px 0 6px;font-size:15px;",
    "blockquote": f"margin:0 0 12px;padding:4px 0 4px 14px;border-left:3px solid {C['rule']};",
    "strong": "font-weight:700;",
    "code": "font-family:Consolas,Menlo,monospace;font-size:14px;",
    "pre": "margin:0 0 12px;white-space:pre-wrap;font-family:Consolas,Menlo,monospace;font-size:13px;",
    "table": "border-collapse:collapse;width:100%;margin:0 0 12px;",
    "th": f"border:1px solid {C['rule']};padding:6px 8px;text-align:left;",
    "td": f"border:1px solid {C['rule']};padding:6px 8px;vertical-align:top;",
    "hr": f"border:0;border-top:1px solid {C['rule']};margin:16px 0;",
    "img": "max-width:100%;height:auto;",
}

_TAG_RE = re.compile(
    r"<(p|ul|ol|li|h[1-6]|blockquote|strong|code|pre|table|th|td|hr|img)(\s[^>]*)?>"
)
_A_RE = re.compile(r"<a\s")


def style_fragment(fragment: str) -> str:
    """Add inline styles to python-markdown output (block + inline tags)."""

    def repl(match: "re.Match[str]") -> str:
        tag = match.group(1)
        attrs = match.group(2) or ""
        return f'<{tag} style="{FRAGMENT_STYLES[tag]}"{attrs}>'

    out = _TAG_RE.sub(repl, fragment)
    out = _A_RE.sub(f'<a class="db-link" style="color:{C["link"]};text-decoration:underline;" ', out)
    return out


def _strip_p(fragment: str) -> str:
    frag = fragment.strip()
    if frag.startswith("<p>") and frag.endswith("</p>") and frag.count("<p>") == 1:
        return frag[3:-4]
    return frag


def _plain(md_text: str) -> str:
    """Markdown inline -> plain text, for the inbox preheader."""
    text = re.sub(r"\[([^\]]+)\]\([^)]*\)", r"\1", md_text)
    text = re.sub(r"[*_`]", "", text)
    return re.sub(r"\s+", " ", text).strip()


def _split_icon(heading: str) -> Tuple[str, str]:
    match = re.match(r"^([^\w\s]+)\s*(.*)$", heading)
    if match and match.group(2):
        return match.group(1), match.group(2).strip()
    return "", heading.strip()


def _kind(heading: str) -> str:
    # 今日户外环境 is the weather section (今日天气 in briefs before 2026-11-17).
    for key, kind in (("户外环境", "weather"), ("天气", "weather"), ("要闻", "news"), ("值得读", "reading"), ("寄语", "motto"),
                      ("周末活动", "events"), ("日本流行", "music"), ("搜索热点", "trends")):
        if key in heading:
            return kind
    return "generic"


def _row(inner: str, padding: str = "0 32px", extra: str = "") -> str:
    return f'<tr><td class="db-px" style="padding:{padding};{extra}">{inner}</td></tr>\n'


# ---------------------------------------------------------------------------
# Parsing
# ---------------------------------------------------------------------------


def split_sections(md_text: str) -> Tuple[Optional[str], List[str], List[Dict[str, object]]]:
    """Return (h1 title, lines before first ##, [{heading, lines}])."""
    title: Optional[str] = None
    preamble: List[str] = []
    sections: List[Dict[str, object]] = []
    current: Optional[Dict[str, object]] = None
    in_fence = False
    for line in md_text.replace("\r\n", "\n").split("\n"):
        if line.lstrip().startswith("```"):
            in_fence = not in_fence
        if not in_fence:
            if title is None and current is None and not any(s.strip() for s in preamble):
                h1 = re.match(r"^#\s+(.*\S)\s*$", line)
                if h1:
                    title = h1.group(1)
                    continue
            h2 = re.match(r"^##\s+(.*\S)\s*$", line)
            if h2:
                current = {"heading": h2.group(1), "lines": []}
                sections.append(current)
                continue
        (current["lines"] if current is not None else preamble).append(line)  # type: ignore[union-attr]
    return title, preamble, sections


_FIELD_RE = re.compile(r"^\s*[-*+]\s+([^：:\n*]{1,14})[：:]\s*(.*)$")


def _field(line: str) -> Optional[Tuple[str, str]]:
    """'- 天气：晴' -> ('天气', '晴')."""
    match = _FIELD_RE.match(line)
    if not match:
        return None
    key = match.group(1).strip()
    if not re.search(r"[一-鿿]", key):
        return None
    return key, match.group(2).strip()


def _has_value(line: Optional[str]) -> bool:
    """A reading from the script, not a status line."""
    return bool(line) and not _STATUS_RE.match(line)


# Link texts that name no source; the button then says only "阅读原文".
_GENERIC_SOURCE_LABELS = {"", "来源", "原文", "链接", "阅读原文", "详情", "source", "link"}

_ALERT_WORD_RE = re.compile(r"警报|警報|注意报|注意報|预警|警告|警戒")
_ALERT_NEGATION_RE = re.compile(r"无|没有|未发布|未生效|未见|なし|已解除|已取消|已到期|不涉及")
# Wording that states an alert is in force, even inside a list that began with 无.
_ALERT_IN_FORCE_RE = re.compile(r"生效中|正在生效|已生效|发布中|已发布|继续发布|発表中|発令中")


def is_plain_no_alert(text: str) -> bool:
    """True when the 预警 field is only a short "nothing in effect" verdict.

    Such a row is hidden. Anything longer (a second sentence, a note in
    brackets) stays visible, so a misjudged alert is never hidden with it.
    """
    core = text.replace("*", "").strip().rstrip("。.!！ ")
    if not core or len(core) > 25 or re.search(r"[。；;（(]", core):
        return False
    if re.search(r"无法|未能|失败|获取|缺|待确认|核实", core):
        return False  # "could not check" is not the same as "nothing in effect"
    return not is_active_alert(core) and bool(_ALERT_NEGATION_RE.search(core) or core in {"无", "暂无", "没有"})


def is_active_alert(text: str) -> bool:
    """True when the 预警 field reports a local alert in effect.

    Writers put the local verdict first ("无。…", "雷注意报生效中；…") and add
    notes about other areas afterwards, so only the first sentence is judged,
    with parenthetical notes removed. Within it, any comma clause that names an
    alert without a negation counts as active ("无大雨警报，但雷注意报生效中").
    Inside a clause, 、 separates list items and a negation covers the items
    after it ("无大雨、洪水警报", "无警报、注意报"), unless an item says it is
    in force ("无大雨警报、雷注意报生效中"). This verdict also decides whether
    a short row may be hidden (is_plain_no_alert).
    """
    plain = re.sub(r"[（(][^（）()]*[）)]", "", text.replace("*", ""))
    first = re.split(r"[。；;！!？?]", plain, maxsplit=1)[0]
    for clause in re.split(r"[，,]|但是?|——", first):
        negated = False
        for item in clause.split("、"):
            has_negation = bool(_ALERT_NEGATION_RE.search(item))
            if _ALERT_WORD_RE.search(item) and not has_negation and (not negated or _ALERT_IN_FORCE_RE.search(item)):
                return True
            negated = negated or has_negation
    return False


_RAIN_PAIR_RE = re.compile(
    # "06-12时 30%" and the bare "06-12 30%" (tenki.jp's own labels); without
    # 时 a space must follow, so "10-20%" is never read as a period.
    r"\s*(\d{1,2}\s*[—–~～-]\s*\d{1,2}(?:\s*时|(?=\s))|上午|下午|午后|午前|中午|白天|夜间|晚间|夜里|傍晚|早晨|清晨|凌晨|早间|入夜)"
    r"\s*(\d{1,3})(?:\s*[-–~～]\s*(\d{1,3}))?\s*%"
)
_RAIN_GAP_RE = re.compile(r"\s*[／/、，,]\s*")
_RAIN_SEPARATORS = " ，,、／/；;。"


def parse_rain_periods(text: str) -> Optional[Tuple[List[Tuple[str, str, int]], str]]:
    """'上午 0%／午后 30%／夜间 30%，凌晨无降水' -> ([(label, '30%', 30), ...], '凌晨无降水').

    Reads "period + percent" pairs from the start of the text and stops at the
    first part that is not one; that rest is kept verbatim. Only 2–4 pairs make
    a bar, otherwise the whole text stays as it is.
    """
    periods: List[Tuple[str, str, int]] = []
    pos = 0
    while True:
        match = _RAIN_PAIR_RE.match(text, pos)
        if not match:
            break
        low, high = match.group(2), match.group(3)
        shown = f"{low}-{high}%" if high else f"{low}%"
        label = re.sub(r"\s+", "", match.group(1))
        if label[-1:].isdigit():
            label += "时"  # bare "06-12" is shown as "06-12时", like the other cells
        periods.append((label, shown, int(high or low)))
        pos = match.end()
        gap = _RAIN_GAP_RE.match(text, pos)
        if gap:
            pos = gap.end()
    if not 2 <= len(periods) <= 4:
        return None
    return periods, text[pos:].strip(_RAIN_SEPARATORS)


_TOMORROW_RE = re.compile(r"(?:^|(?<=[。；;]))\s*((?:明天|明日)[^。；;]*[。；;]?)")


def split_tomorrow(advice: str) -> Tuple[str, Optional[str]]:
    """Move the first '明天…' sentence out of the advice text."""
    match = _TOMORROW_RE.search(advice)
    if not match:
        return advice, None
    rest = (advice[: match.start(1)] + advice[match.end(1):]).strip()
    return rest, match.group(1).strip()


def parse_weather(lines: List[str]) -> List[Dict[str, object]]:
    regions: List[Dict[str, object]] = []
    current: Optional[Dict[str, object]] = None
    for line in lines:
        h3 = re.match(r"^###\s+(.*\S)\s*$", line)
        if h3:
            current = {"name": h3.group(1), "fields": [], "notes": []}
            regions.append(current)
            continue
        if not line.strip():
            continue
        if current is None:
            current = {"name": "", "fields": [], "notes": []}
            regions.append(current)
        field = _field(line)
        fields: List[List[str]] = current["fields"]  # type: ignore[assignment]
        if field:
            fields.append([field[0], field[1]])
        elif fields and line[:1] in (" ", "\t"):
            fields[-1][1] += " " + line.strip()
        else:
            current["notes"].append(line.strip())  # type: ignore[union-attr]
    return regions


def parse_numbered(lines: List[str]) -> List[Tuple[str, object]]:
    """Ordered list items as ('item', {num, text}); anything else as ('md', text)."""
    blocks: List[Tuple[str, object]] = []
    current: Optional[Dict[str, object]] = None
    loose: List[str] = []
    prev_blank = True

    def flush_loose() -> None:
        if any(s.strip() for s in loose):
            blocks.append(("md", "\n".join(loose).strip("\n")))
        loose.clear()

    for line in lines:
        match = re.match(r"^\s{0,3}(\d+)[.)]\s+(.*)$", line)
        if match:
            flush_loose()
            current = {"num": int(match.group(1)), "text": match.group(2).strip()}
            blocks.append(("item", current))
        elif not line.strip():
            pass
        elif current is not None and (line[:1] in (" ", "\t") or not prev_blank):
            current["text"] = f"{current['text']}\n{line.strip()}"
        else:
            current = None
            loose.append(line)
        prev_blank = not line.strip()
    flush_loose()
    return blocks


_SINGLE_LINK_RE = re.compile(r"\[([^\[\]]+)\]\((https?://[^\s()]+)\)")
_TITLE_RE = re.compile(r"^\*\*(.+?)\*\*\s*(?:[—–]+|--|：|:)?\s*(.*)$", re.S)
_TRAIL_LINK_RE = re.compile(r"^(.*?)\s*\[([^\[\]]+)\]\((https?://[^\s()]+)\)\s*[。.]?\s*$", re.S)


def split_title(text: str) -> Tuple[Optional[str], str]:
    match = _TITLE_RE.match(text.strip())
    if not match:
        return None, text.strip()
    return match.group(1).strip(), match.group(2).strip()


def split_trailing_link(text: str) -> Tuple[str, Optional[Tuple[str, str]]]:
    match = _TRAIL_LINK_RE.match(text.strip())
    if not match:
        return text.strip(), None
    return match.group(1).strip(), (match.group(2), match.group(3))


_LIST_ITEM_RE = re.compile(r"^\s*(\d+)[.、]\s+(.*\S)\s*$")
_BOLD_HEAD_RE = re.compile(r"^\*\*(.+?)\*\*\s*(?:[（(]([^）)]*)[）)])?\s*(.*)$")


_WEEKEND_HEAD_RE = re.compile(r"^[-*]\s+周末天气[：:]\s*(.*)$")
_HOLIDAY_RUN_RE = re.compile(r"^[-*]\s+连休[：:]\s*(.+?)\s*$")
_WEEKEND_CITY_RE = re.compile(r"^[-*]\s+天气·([^：:]+)[：:]\s*(.*)$")
_EVENT_WX_RE = re.compile(r"^\s+[-*]\s+天气[：:]\s*(.*)$")
_WEEKEND_DAY_RE = re.compile(
    r"^(\d{1,2}/\d{1,2})（(.)）\s*(\S+)\s+(\S+)\s+(-?\d+)\s*[–~-]\s*(-?\d+)\s*℃\s*降水\s*(\d{1,3})%$"
)
_MD_LINK_RE_FULL = re.compile(r"\[([^\]]+)\]\((https?://[^\s)]+)\)")


# An event's 时间: a range 「11/21（六）–11/23（周一・祝）」, or 「～11/23（一）」 on until a day.
_EVENT_RANGE_RE = re.compile(r"^(\d{1,2})/(\d{1,2})（[^）]*）\s*[–~～-]\s*(?:(\d{1,2})/)?(\d{1,2})（[^）]*）")
_EVENT_UNTIL_RE = re.compile(r"^[～~]\s*(\d{1,2})/(\d{1,2})（[^）]*）")


def parse_weather_days(text: str) -> Tuple[Dict[str, Tuple[str, str, str, str, str, str]], Optional[Tuple[str, str]]]:
    """「11/21（六）🌤️ 晴时多云 7–13℃ 降水 40%｜…｜[名称](url)」 → {date: (weekday, icon, desc, lo, hi, pop)}, link.

    Any day segment that does not parse makes the whole line count as absent.
    """
    days: Dict[str, Tuple[str, str, str, str, str, str]] = {}
    link = None
    for part in (p.strip() for p in text.split("｜") if p.strip()):
        lm = _MD_LINK_RE_FULL.fullmatch(part)
        if lm:
            link = (lm.group(1), lm.group(2))
            continue
        dm = _WEEKEND_DAY_RE.match(part)
        if not dm:
            return {}, None
        date, wd, icon, desc, lo, hi, pop = dm.groups()
        days[date] = (wd, icon, desc, lo, hi, pop)
    return days, link


def split_list_section(lines: List[str]) -> Tuple[List[str], List[Tuple[int, str]], List[str]]:
    """(intro lines, numbered items, footer lines) of a weekday-column section."""
    intro: List[str] = []
    items: List[Tuple[int, str]] = []
    footer: List[str] = []
    for line in lines:
        if not line.strip():
            continue
        m = _LIST_ITEM_RE.match(line)
        if m:
            items.append((int(m.group(1)), m.group(2)))
        elif items:
            if line.startswith((" ", "\t")) and not footer:
                n, text = items[-1]
                items[-1] = (n, text + " " + line.strip())
            else:
                footer.append(line.strip())
        else:
            intro.append(line.strip())
    return intro, items, footer


def parse_reading(lines: List[str]) -> Optional[List[Dict[str, object]]]:
    items: List[Dict[str, object]] = []
    current: Optional[Dict[str, object]] = None
    for line in lines:
        if not line.strip():
            continue
        top = re.match(r"^[-*+]\s+(.*)$", line)
        if top:
            title, rest = split_title(top.group(1))
            if title is None:
                return None
            current = {"title": title, "extra": rest, "fields": []}
            items.append(current)
            continue
        field = _field(line)
        if current is None:
            return None
        if field and line[:1] in (" ", "\t"):
            current["fields"].append([field[0], field[1]])  # type: ignore[union-attr]
        elif current["fields"]:
            current["fields"][-1][1] += " " + line.strip()  # type: ignore[index]
        else:
            current["extra"] = f"{current['extra']} {line.strip()}".strip()
    return items or None


# ---------------------------------------------------------------------------
# Rendering
# ---------------------------------------------------------------------------


class _Renderer:
    def __init__(self, md: MarkdownFn, seed: int = 0) -> None:
        self.md = md
        self.seed = seed   # full-moon starfield; the brief's date as YYYYMMDD

    def inline(self, text: str) -> str:
        return style_fragment(_strip_p(self.md(text)))

    def block(self, text: str) -> str:
        return style_fragment(self.md(text))

    # -- pieces --------------------------------------------------------------

    def masthead(self, title: Optional[str], cover: Optional[Dict[str, str]] = None) -> str:
        if cover:
            # Notion-style cover: full card width, 16:9, with a one-line credit under it.
            caption = " ｜ ".join(p for p in (cover.get("title", ""), cover.get("credit", "")) if p)
            bar = (
                f'<tr><td style="padding:0;font-size:0;line-height:0;">'
                f'<img class="db-cover" src="{html.escape(cover["src"], quote=True)}" width="790" '
                f'alt="{html.escape(cover.get("title") or "今日封面", quote=True)}" style="display:block;width:100%;'
                f'max-width:790px;height:auto;border:0;outline:none;border-radius:16px 16px 0 0;"></td></tr>\n'
            )
            if caption:
                bar += _row(
                    f'<div class="db-muted" style="font-family:{FONT_SANS};font-size:11.5px;line-height:1.5;'
                    f'color:{C["muted"]};">{html.escape(caption)}</div>',
                    "8px 32px 0",
                )
        else:
            bar = (
                f'<tr><td class="db-bar" height="4" style="height:4px;line-height:4px;font-size:0;'
                f'background:{C["accent"]};border-radius:16px 16px 0 0;">&nbsp;</td></tr>\n'
            )
        match = re.match(
            r"^(\d{4})年(\d{1,2})月(\d{1,2})日\s*[（(]\s*((?:星期|周).)\s*[)）]\s*(.*)$",
            title or "",
        )
        kicker = (
            f'<div class="db-accent" style="font-family:{FONT_SANS};font-size:12px;line-height:1.4;'
            f'letter-spacing:3px;font-weight:700;color:{C["accent"]};">DAILY BRIEF</div>'
        )
        if match:
            year, month, day, weekday, suffix = match.groups()
            big = f"{int(month)}月{int(day)}日"
            sub = " · ".join(p for p in (year, weekday, suffix.strip() or None) if p)
        else:
            big = title or "早间简报"
            sub = ""
        big_size = "36px" if match else "26px"
        inner = (
            kicker
            + f'<div class="db-ink db-date" style="font-family:{FONT_SERIF};font-size:{big_size};'
            f'line-height:1.25;font-weight:700;color:{C["ink"]};margin-top:10px;">{html.escape(big)}</div>'
        )
        if sub:
            inner += (
                f'<div class="db-muted" style="font-family:{FONT_SANS};font-size:15px;line-height:1.6;'
                f'color:{C["muted"]};margin-top:6px;">{html.escape(sub)}</div>'
            )
        rule = (
            f'<tr><td class="db-px" style="padding:0 32px;"><div class="db-rule" style="border-top:1px solid {C["rule"]};'
            f'height:0;line-height:0;font-size:0;">&nbsp;</div></td></tr>\n'
        )
        return bar + _row(inner, "26px 32px 26px" if cover else "34px 32px 26px") + rule

    def section_header(self, heading: str, kind: str, first: bool) -> str:
        icon, label = _split_icon(heading)
        kicker = KICKERS.get("weather-old" if kind == "weather" and "户外环境" not in label else kind)
        inner = ""
        if kicker:
            inner += (
                f'<div class="db-accent" style="font-family:{FONT_SANS};font-size:11px;line-height:1.4;'
                f'letter-spacing:2.5px;font-weight:700;color:{C["accent"]};">{kicker}</div>'
            )
        icon_html = f'<span style="font-weight:400;">{html.escape(icon)}</span>&nbsp;' if icon else ""
        inner += (
            f'<div class="db-ink" style="font-family:{FONT_SERIF};font-size:22px;line-height:1.4;'
            f'font-weight:700;color:{C["ink"]};margin-top:4px;">{icon_html}{self.inline(label)}</div>'
        )
        top = "30px" if first else "40px"
        return _row(inner, f"{top} 32px 16px")

    def weather(self, heading: str, lines: List[str]) -> str:
        regions = parse_weather(lines)
        if not regions:
            return self.generic_body(lines)
        out = ""
        for index, region in enumerate(regions):
            out += _row(self.weather_card(region), f"{'0' if index == 0 else '14px'} 32px 0")
        return out

    def weather_card(self, region: Dict[str, object]) -> str:
        fields: List[List[str]] = region["fields"]  # type: ignore[assignment]
        notes: List[str] = region["notes"]  # type: ignore[assignment]
        used = set()

        def take(predicate: Callable[[str], bool]) -> Optional[str]:
            for idx, (key, value) in enumerate(fields):
                if idx not in used and predicate(key):
                    used.add(idx)
                    return value
            return None

        condition = take(lambda k: k == "天气")
        temp_raw = take(lambda k: "气温" in k)
        rain = take(lambda k: "降水" in k)
        advice = take(lambda k: "伞" in k or "建议" in k)
        alert = take(lambda k: "预警" in k or "注意报" in k)
        sand = take(lambda k: k == "黄砂")
        rainbow = take(lambda k: k == "彩虹")
        season = take(lambda k: k == "时令")
        # The Markdown names the Open-Meteo items in its own line; the email
        # keeps the short credit below instead of repeating that line.
        take(lambda k: k == "环境数据来源")
        source = take(lambda k: "来源" in k)
        sky = {
            "sun": take(lambda k: k == "日出日落"),
            "moon": take(lambda k: k == "月相"),
            "air": take(lambda k: k == "空气质量"),
            "uv": take(lambda k: k == "紫外线"),
            "humidity": take(lambda k: k == "湿度"),
        }

        temps_html = ""
        temp_residual: Optional[str] = temp_raw
        if temp_raw:
            tm = re.search(r"最高\s*(-?\d+(?:\.\d+)?)\s*[℃°]\D*?最低\s*(-?\d+(?:\.\d+)?)\s*[℃°]", temp_raw)
            if tm:
                hi, lo = tm.group(1), tm.group(2)
                temps_html = (
                    f'<span class="db-ink" style="font-family:{FONT_SANS};font-size:30px;line-height:1;'
                    f'font-weight:700;color:{C["ink"]};">{hi}°</span>'
                    f'<span class="db-muted" style="font-family:{FONT_SANS};font-size:18px;color:{C["muted"]};">'
                    f'&nbsp;/&nbsp;{lo}°</span>'
                )
                rest = (temp_raw[: tm.start()] + temp_raw[tm.end():]).strip(" ，,。;；/")
                temp_residual = rest or None

        name = str(region["name"] or "")
        head = (
            '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr>'
            f'<td valign="bottom" class="db-muted" style="font-family:{FONT_SANS};font-size:14px;line-height:1.4;'
            f'font-weight:700;letter-spacing:1px;color:{C["muted"]};">{self.inline(name) if name else "&nbsp;"}</td>'
            f'<td valign="bottom" align="right" style="white-space:nowrap;padding-left:12px;">{temps_html}</td>'
            "</tr></table>"
        )
        body = ""
        if condition:
            body += self.headline(condition, rainbow=bool(rainbow))
        for note in notes:
            body += (
                f'<div class="db-muted" style="font-family:{FONT_SANS};font-size:13px;line-height:1.7;'
                f'color:{C["muted"]};margin-top:4px;">{self.inline(note)}</div>'
            )

        # 降水概率 (full-width bar, the text after the periods as a caption under it)
        # → 天气预警 / 黄砂 (full-width blocks) → other fields as label rows,
        # then 日照与环境, 本周时令, 今日建议, 明日预报, source footer.
        rows: List[Tuple[str, str]] = []  # (label, content html); label "" = full width
        if temp_residual:
            rows.append(("气温", self.inline(temp_residual)))
        if rain:
            rain_bar = parse_rain_periods(rain)
            if rain_bar:
                caption = ""
                if rain_bar[1]:
                    caption = (
                        f'<div class="db-muted" style="font-family:{FONT_SANS};font-size:13px;line-height:1.6;'
                        f'color:{C["muted"]};margin-top:6px;padding:0 2px;">{self.inline(rain_bar[1])}</div>'
                    )
                rows.append(("", self.small_heading("降水概率") + self.rain_bar(rain_bar[0]) + caption))
            else:
                rows.append(("降水概率", self.inline(rain)))
        if alert and not is_plain_no_alert(alert):
            if is_active_alert(alert):
                rows.append(("", self.icon_block("⚠", self.inline(alert), "db-warn", C["warn_bg"], C["warn_text"], bold=True)))
            else:
                rows.append(("", self.icon_block("？", self.inline(alert), "db-unsure", C["unsure_bg"], C["text"])))
        if sand:
            rows.append(("", self.icon_block("🏜️", "黄砂 · " + self.inline(sand), "db-sand", C["sand_bg"], C["sand_text"])))
        if rainbow:
            rows.append(("", self.icon_block("🌈", self.inline(rainbow), "db-rainbow", C["rainbow_bg"], C["rainbow_text"])))
        for idx, (key, value) in enumerate(fields):
            if idx not in used:
                rows.append((key, self.inline(value)))
        if rows:
            body += (
                '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="margin-top:12px;">'
                + "".join(self.full_row(content) if not label else self.weather_row(label, content) for label, content in rows)
                + "</table>"
            )
        body += self.sky_panel(sky)
        if season:
            body += self.season_panel(season)

        tomorrow = None
        if advice:
            advice, tomorrow = split_tomorrow(advice)
        if advice:
            body += (
                '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" '
                'style="margin-top:14px;border-collapse:separate;">'
                f'<tr><td class="db-tip" style="background:{C["tip"]};border-left:3px solid {C["accent"]};'
                f'border-radius:0 8px 8px 0;padding:12px 14px;">'
                f'<div class="db-accent" style="font-family:{FONT_SANS};font-size:12px;line-height:1.4;font-weight:700;'
                f'letter-spacing:1px;color:{C["accent"]};">今日建议</div>'
                f'<div class="db-text" style="font-family:{FONT_SANS};font-size:15px;line-height:1.8;color:{C["text"]};'
                f'margin-top:4px;">{self.inline(advice)}</div>'
                "</td></tr></table>"
            )
        if tomorrow:
            body += (
                '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="margin-top:12px;">'
                + self.weather_row("明日预报", self.inline(tomorrow), strong=True)
                + "</table>"
            )
        # Open-Meteo (CC BY 4.0) asks for a link next to its data. Air quality and
        # the UV index come from its CAMS-based air-quality API, so either one also
        # credits Copernicus CAMS; humidity comes from its weather forecast API.
        # Only sources actually shown are named.
        credits = []
        station = _has_value(sky["air"]) and "实测" in (sky["air"] or "")
        model_air = _has_value(sky["air"]) and not station
        if model_air or rainbow or any(_has_value(sky[k]) for k in ("uv", "humidity")):
            credits.append("Open-Meteo")
        if model_air or _has_value(sky["uv"]):
            credits.append("Copernicus CAMS")
        if station:
            credits.append("环境省そらまめ君")
        if source or credits:
            # Quiet footer inside the card: thin divider, label, then the linked source names.
            link = _SINGLE_LINK_RE.fullmatch(source.strip()) if source else None
            parts = []
            if link:
                parts.append(self.source_link(link.group(2), self.inline(link.group(1))))
            elif source:
                parts.append(self.inline(source))
            parts += [self.source_link(SOURCE_LINKS[name], html.escape(name)) for name in credits]
            source_html = "&nbsp;&nbsp;·&nbsp;&nbsp;".join(parts)
            body += (
                '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="margin-top:14px;">'
                f'<tr><td class="db-rule" style="border-top:1px solid {C["panel_border"]};padding-top:10px;'
                f'font-family:{FONT_SANS};font-size:12.5px;line-height:1.6;color:{C["muted"]};">'
                f'<span class="db-muted" style="color:{C["muted"]};letter-spacing:1px;">数据来源</span>'
                f"&nbsp;&nbsp;{source_html}</td></tr></table>"
            )
        return (
            '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="border-collapse:separate;">'
            f'<tr><td class="db-panel db-inner" style="background:{C["panel"]};'
            f'border-radius:12px;padding:18px 20px 18px;">{head}{body}</td></tr></table>'
        )

    def headline(self, condition: str, rainbow: bool = False) -> str:
        """The one-line weather: weather icon + large serif, coloured by kind of weather.

        rainbow: the brief has a 彩虹 line; the line then gets 🌈 and per-character colours.
        """
        icon, tone = ("🌈", "rainbow") if rainbow else weather_style(condition)
        if tone == "rainbow":
            # Per-character colours (gradient text is not supported by email clients).
            chars = list(html.unescape(re.sub(r"<[^>]+>", "", self.inline(condition))))
            marks = [i for i, ch in enumerate(chars) if ch.strip() and ch not in "，,。、；;：:（）()"]
            out = []
            for i, ch in enumerate(chars):
                if i in marks:
                    k = marks.index(i) * (len(RAINBOW) - 1) // max(len(marks) - 1, 1)
                    out.append(f'<span class="db-rb{k}" style="color:{RAINBOW[k][0]};">{html.escape(ch)}</span>')
                else:
                    out.append(f'<span class="db-ink" style="color:{C["ink"]};">{html.escape(ch)}</span>')
            text = "".join(out)
        elif tone:
            text = f'<span class="db-wx-{tone}" style="color:{WX_TONES[tone][0]};">{self.inline(condition)}</span>'
        else:
            text = f'<span class="db-ink" style="color:{C["ink"]};">{self.inline(condition)}</span>'
        return (
            '<table role="presentation" cellpadding="0" cellspacing="0" border="0" style="margin-top:12px;"><tr>'
            f'<td valign="middle" style="font-size:30px;line-height:1;padding-right:10px;">{icon}</td>'
            f'<td valign="middle" style="font-family:{FONT_SERIF};font-size:23px;line-height:1.35;font-weight:700;">'
            f"{text}</td></tr></table>"
        )

    def small_heading(self, text: str) -> str:
        return (f'<div class="db-accent" style="font-family:{FONT_SANS};font-size:12px;line-height:1.4;font-weight:700;'
                f'letter-spacing:1px;color:{C["accent"]};margin-bottom:6px;">{html.escape(text)}</div>')

    def full_row(self, content_html: str) -> str:
        return f'<tr><td colspan="2" style="padding:8px 0 4px;">{content_html}</td></tr>'

    def icon_block(self, icon: str, content_html: str, cls: str, bg: str, color: str, bold: bool = False) -> str:
        """Full-width block, icon in its own cell so wrapped lines align with the first."""
        # Background and colour sit on the table only; the cells inherit them, so the
        # dark-mode class needs to override one element.
        size, weight = ("16px", 700) if bold else ("15px", 600)
        return (
            f'<table role="presentation" class="{cls}" width="100%" cellpadding="0" cellspacing="0" border="0" '
            f'bgcolor="{bg}" style="border-collapse:separate;background:{bg};color:{color};border-radius:10px;"><tr>'
            f'<td valign="top" width="34" style="width:34px;padding:8px 0 8px 14px;font-size:22px;line-height:1.3;">{icon}</td>'
            f'<td valign="top" style="padding:10px 14px 10px 8px;font-family:{FONT_SANS};font-size:{size};'
            f'line-height:1.6;font-weight:{weight};">{content_html}</td></tr></table>'
        )

    def moon_card(self, lit: str) -> str:
        """The full-moon tile (a whole <td>): CSS starfield, emoji moon, pale-gold serif."""
        return (
            '<td width="49%" valign="middle" bgcolor="#1b2745" style="width:49%;background-color:#1b2745;'
            f'background-image:{css_starfield(self.seed)};border-radius:10px;padding:0;">'
            '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr>'
            f'<td valign="middle" style="padding:10px 0 10px 12px;font-family:{FONT_SANS};">'
            '<div style="font-size:12px;line-height:1.4;color:#b9c3d8;">月相</div>'
            f'<div style="font-family:{FONT_SERIF};font-size:18px;line-height:1.4;font-weight:700;color:#efd796;'
            'margin-top:4px;white-space:nowrap;">今晚满月</div>'
            f'<div style="font-size:12px;line-height:1.5;color:#b9c3d8;">亮面 {html.escape(lit)}%</div></td>'
            '<td valign="middle" align="right" width="72" style="width:72px;padding:0 6px 0 0;">'
            '<div style="font-size:52px;line-height:1;text-align:center;">🌕</div></td>'
            "</tr></table></td>"
        )

    def source_link(self, url: str, label_html: str) -> str:
        return (
            f'<a class="db-link" href="{html.escape(url, quote=True)}" style="color:{C["link"]};'
            f'text-decoration:none;font-weight:600;white-space:nowrap;">{label_html}</a>'
        )

    # -- 日照与环境: daylight bar + four tiles (moon, humidity, air, UV) ---------

    def sky_panel(self, sky: Dict[str, Optional[str]]) -> str:
        """Sunrise/sunset as a 24-hour daylight bar, then a 2×2 grid of tiles.

        Values come from the brief lines written by add-weather-extras.ps1. An
        item the script could not fill shows its status (暂不可用 …) instead of
        disappearing; when none of the Open-Meteo items has a value they share
        one 环境数据 tile. A value that does not parse is shown as plain text.
        """
        if not any(sky.values()):
            return ""
        inner = (
            f'<div class="db-accent" style="font-family:{FONT_SANS};font-size:12px;line-height:1.4;font-weight:700;'
            f'letter-spacing:1px;color:{C["accent"]};">日照与环境</div>'
        )
        if sky["sun"]:
            inner += self.daylight(sky["sun"])
        tiles: List[object] = []   # tile content, or ("cell", <td>…</td>) for a whole custom cell
        if sky["moon"]:
            full = _FULL_MOON_RE.search(sky["moon"])
            if full and int(full.group(1)) >= FULL_MOON_MIN:
                tiles.append(("cell", self.moon_card(full.group(1))))
            else:
                main, _, sub = sky["moon"].partition(" · ")
                tiles.append(self.tile("月相", main, f"亮面 {sub}" if sub else ""))
        env = [k for k in ("humidity", "air", "uv") if sky[k]]
        if env and not any(_has_value(sky[k]) for k in env):
            tiles.append(self.status_tile("环境数据", "暂无"))
        else:
            for key in env:
                tiles.append(self.env_tile(key, sky[key] or ""))
        if tiles:
            if len(tiles) % 2:
                tiles.append("")
            cell = (
                '<td width="49%" valign="top" class="db-card" style="width:49%;background:{bg};'
                'border-radius:10px;padding:10px 12px;">{content}</td>'
            )
            spacer_col = '<td width="8" style="width:8px;font-size:0;line-height:0;">&nbsp;</td>'
            spacer_row = '<tr><td colspan="3" height="8" style="height:8px;font-size:0;line-height:0;">&nbsp;</td></tr>'
            grid_rows = []
            def as_cell(t: object) -> str:
                if isinstance(t, tuple):
                    return t[1]
                return cell.format(bg=C["card"], content=t) if t else '<td width="49%" style="width:49%;">&nbsp;</td>'
            for i in range(0, len(tiles), 2):
                grid_rows.append(f"<tr>{as_cell(tiles[i])}{spacer_col}{as_cell(tiles[i + 1])}</tr>")
            inner += (
                '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" '
                f'style="margin-top:12px;border-collapse:separate;">{spacer_row.join(grid_rows)}</table>'
            )
        return (
            '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" '
            'style="margin-top:14px;border-collapse:separate;">'
            f'<tr><td class="db-sky" style="background:{C["sky_panel"]};border-radius:10px;padding:12px 14px 14px;">'
            f"{inner}</td></tr></table>"
        )

    # -- 本周时令: Monday line from the skill's add-seasonal-line.ps1 -----------

    def season_panel(self, text: str) -> str:
        """「立冬 → 小雪 11/22 · 11/16–11/22｜蔬菜：a、b｜…」 as a panel of tiles.

        Heading: 本周时令 on the left, the solar term (serif) and the week on the
        right. One tile per category that has items; categories without items
        are absent (never 「无」, never an empty cell). With an odd number of
        tiles one spans the row: 观赏, else 风物, else the first. A line that
        does not parse is shown as plain text in the panel.
        """
        head, _, rest = text.partition("｜")
        term, _, span = head.rpartition(" · ")
        if not span:
            term, span = "", head
        items: List[Tuple[str, str]] = []
        for part in rest.split("｜") if rest else []:
            key, sep, value = part.partition("：")
            if sep and key.strip() and value.strip():
                items.append((key.strip(), value.strip()))
        right = ""
        if term.strip():
            right += (f'<span class="db-ink" style="font-family:{FONT_SERIF};font-size:15px;font-weight:700;'
                      f'color:{C["ink"]};">{html.escape(term.strip())}</span>&nbsp;&nbsp;')
        right += html.escape(span.strip())
        inner = (
            '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr>'
            f'<td class="db-accent" style="font-family:{FONT_SANS};font-size:12px;line-height:1.4;font-weight:700;'
            f'letter-spacing:1px;color:{C["accent"]};">本周时令</td>'
            f'<td align="right" class="db-muted" style="font-family:{FONT_SANS};font-size:12px;line-height:1.4;'
            f'color:{C["muted"]};">{right}</td></tr></table>'
        )
        if not items:
            inner += (f'<div class="db-text" style="font-family:{FONT_SANS};font-size:15px;line-height:1.7;'
                      f'color:{C["text"]};margin-top:8px;">{self.inline(rest or head)}</div>')
        else:
            def tile(key: str, value: str) -> str:
                icon = SEASON_ICONS.get(key, "")
                return (
                    f'<div class="db-muted" style="font-family:{FONT_SANS};font-size:12px;line-height:1.4;color:{C["muted"]};">'
                    f'{icon + "&nbsp;" if icon else ""}{html.escape(key)}</div>'
                    f'<div class="db-ink" style="font-family:{FONT_SANS};font-size:15px;line-height:1.6;font-weight:600;'
                    f'color:{C["ink"]};margin-top:4px;">{self.inline(value)}</div>'
                )
            wide = None
            if len(items) % 2:
                keys = [k for k, _ in items]
                wide = next((k for k in ("观赏", "风物") if k in keys), keys[0])
            pad = "border-radius:10px;padding:10px 12px;"
            spacer_col = '<td width="8" style="width:8px;font-size:0;line-height:0;">&nbsp;</td>'
            spacer_row = '<tr><td colspan="3" height="8" style="height:8px;font-size:0;line-height:0;">&nbsp;</td></tr>'
            grid = []
            if wide:
                grid.append(f'<tr><td colspan="3" valign="top" class="db-card" style="background:{C["card"]};{pad}">'
                            f"{tile(wide, dict(items)[wide])}</td></tr>")
            pairs = [it for it in items if it[0] != wide]
            for i in range(0, len(pairs), 2):
                a, b = pairs[i], pairs[i + 1]
                grid.append(
                    f'<tr><td width="49%" valign="top" class="db-card" style="width:49%;background:{C["card"]};{pad}">{tile(*a)}</td>'
                    f'{spacer_col}<td width="49%" valign="top" class="db-card" style="width:49%;background:{C["card"]};{pad}">{tile(*b)}</td></tr>'
                )
            inner += (
                '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" '
                f'style="margin-top:12px;border-collapse:separate;">{spacer_row.join(grid)}</table>'
            )
        return (
            '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" '
            'style="margin-top:14px;border-collapse:separate;">'
            f'<tr><td class="db-sky" style="background:{C["sky_panel"]};border-radius:10px;padding:12px 14px 14px;">'
            f"{inner}</td></tr></table>"
        )

    def daylight(self, text: str) -> str:
        match = re.match(r"^\s*(\d{1,2}):(\d{2})\s*/\s*(\d{1,2}):(\d{2})\s*$", text)
        if not match:
            return f'<div class="db-text" style="font-family:{FONT_SANS};font-size:15px;color:{C["text"]};margin-top:8px;">日出日落 {self.inline(text)}</div>'
        rise = int(match.group(1)) * 60 + int(match.group(2))
        sset = int(match.group(3)) * 60 + int(match.group(4))
        if not 0 <= rise < sset <= 1440:
            return f'<div class="db-text" style="font-family:{FONT_SANS};font-size:15px;color:{C["text"]};margin-top:8px;">日出日落 {html.escape(text)}</div>'
        day = sset - rise
        widths = [rise, day, 1440 - sset]
        pct = [round(w / 1440 * 100, 1) for w in widths]
        segments = "".join(
            f'<td class="{cls}" width="{p}%" height="8" style="width:{p}%;height:8px;line-height:8px;font-size:0;'
            f'background:{color};{radius}">&nbsp;</td>'
            for p, cls, color, radius in (
                (pct[0], "db-sky-night", C["sky_night"], "border-radius:4px 0 0 4px;"),
                (pct[1], "db-sky-day", C["sky_day"], ""),
                (pct[2], "db-sky-night", C["sky_night"], "border-radius:0 4px 4px 0;"),
            )
            if p > 0
        )
        label = f'font-family:{FONT_SANS};font-size:13px;line-height:1.5;color:{C["text"]};'
        return (
            '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="margin-top:10px;"><tr>'
            f'<td class="db-text" style="{label}">日出 <b>{match.group(1)}:{match.group(2)}</b></td>'
            f'<td align="center" class="db-muted" style="font-family:{FONT_SANS};font-size:12px;line-height:1.5;color:{C["muted"]};">'
            f"白昼 {day // 60} 小时 {day % 60:02d} 分</td>"
            f'<td align="right" class="db-text" style="{label}">日落 <b>{match.group(3)}:{match.group(4)}</b></td>'
            "</tr></table>"
            '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" '
            f'style="margin-top:6px;border-collapse:separate;"><tr>{segments}</tr></table>'
        )

    def env_tile(self, key: str, line: str) -> str:
        """Humidity, air or UV: a reading, or the status the script wrote."""
        label = {"humidity": "湿度", "air": "空气质量", "uv": "紫外线"}[key]
        status = _STATUS_RE.match(line)
        if status:
            return self.status_tile(label, status.group(1))
        if key == "humidity":
            return self.tile(label, line, "白天范围", self.humidity_bar(line))
        if key == "air":
            est = _STATION_EST_RE.match(line)
            if est:  # station estimate of today's PM2.5 (24-hour mean; daytime in older briefs)
                # The grade is PM2.5 alone, so the label says so; the AQI is that same
                # concentration converted, so the tile shows it once. The Markdown keeps
                # the µg/m³ figure and how fresh the readings are.
                grade, daily, near, aqi = est.group(1), bool(est.group(2)), bool(est.group(4)), est.group(5)
                if daily:
                    sub = f"今日日均 AQI 预计 {aqi}" + (" 上下" if near else "")
                else:
                    sub = "今日白天预计 " + ("接近 " if near else "") + f"AQI {aqi}"
                # 良好～中等 sits on the 中等 colour: the cautious side of the boundary.
                tone = "中等" if grade == _AIR_BAND else grade
                return self.level_tile("空气质量 · PM2.5", tone, _US_AQI_SHORT.get(grade, grade), sub, US_AQI_LEVELS)
            us = _US_AQI_RE.match(line)
            if not us:
                return self.tile(label, line)
            grade = us.group(1)
            # The Markdown keeps the forecast window and coverage; the tile only notes a partial day.
            pm = _STATION_PM_RE.search(line)
            if pm:  # measured: AQI of the 24-hour mean and the hourly range
                sub = f"AQI {us.group(2)} · PM2.5 {pm.group(1)}"
            else:
                sub = f"AQI {us.group(2)}" + (" · 数据不全" if "预测仅覆盖" in line else "")  # one line from 360px
            return self.level_tile(label, grade, _US_AQI_SHORT.get(grade, grade), sub, US_AQI_LEVELS)
        grade, _, rest = line.partition(" · ")
        uv = _UV_RE.match(rest)
        if uv:
            sub = f"指数 {uv.group(1)}" + (f" · {uv.group(2)} 时防晒" if uv.group(2) else "")
        else:
            sub = f"指数 {rest}" if rest else ""
        return self.level_tile(label, grade, grade, sub, UV_LEVELS)

    def level_tile(self, label: str, grade: str, shown: str, sub: str, levels: List[Tuple[str, str]]) -> str:
        names = [name for name, _ in levels]
        if grade not in names:
            return self.tile(label, shown, sub)
        i = names.index(grade)
        return self.tile(label, shown, sub, self.scale_bar(grade, levels), tone=(i, LEVEL_TEXT[i][0]))

    def status_tile(self, label: str, status: str) -> str:
        return self.tile(label, status, tone="status")

    def tile(self, label: str, value: str, sub: str = "", extra: str = "", tone: object = None) -> str:
        # Six characters (敏感人群注意, 今日暂无数据) step down a size to stay on one line at 360px.
        size = "15px" if len(value) >= 6 else "17px"
        if tone == "status":
            cls, color = "db-text", C["text"]
        elif isinstance(tone, tuple):
            cls, color = f"db-lv{tone[0]}", tone[1]
        else:
            cls, color = "db-ink", C["ink"]
        out = (
            f'<div class="db-muted" style="font-family:{FONT_SANS};font-size:12px;line-height:1.4;color:{C["muted"]};">{html.escape(label)}</div>'
            f'<div class="{cls}" style="font-family:{FONT_SANS};font-size:{size};line-height:1.4;font-weight:700;'
            f'color:{color};margin-top:4px;">{self.inline(value)}</div>'
        )
        if sub:
            out += f'<div class="db-muted" style="font-family:{FONT_SANS};font-size:12px;line-height:1.5;color:{C["muted"]};">{html.escape(sub)}</div>'
        return out + extra

    def scale_bar(self, level: str, levels: List[Tuple[str, str]]) -> str:
        """Segmented scale; the current level is coloured, the rest stay neutral."""
        names = [name for name, _ in levels]
        if level not in names:
            return ""
        gap = '<td width="2" style="width:2px;font-size:0;line-height:0;">&nbsp;</td>'
        cells = gap.join(
            f'<td class="{"" if name == level else "db-seg-off"}" height="5" style="height:5px;line-height:5px;font-size:0;'
            f'background:{color if name == level else C["seg_off"]};border-radius:3px;">&nbsp;</td>'
            for name, color in levels
        )
        return (
            '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" '
            f'style="margin-top:8px;border-collapse:separate;"><tr>{cells}</tr></table>'
        )

    def humidity_bar(self, text: str) -> str:
        match = re.match(r"^\s*(\d{1,3})\s*[–\-~]\s*(\d{1,3})\s*%\s*$", text)
        if not match:
            return ""
        low, high = sorted((min(int(match.group(1)), 100), min(int(match.group(2)), 100)))
        parts = [(low, C["seg_off"], "db-seg-off"), (max(high - low, 2), C["humidity"], "db-humidity"), (100 - high, C["seg_off"], "db-seg-off")]
        cells = "".join(
            f'<td class="{cls}" width="{w}%" height="5" style="width:{w}%;height:5px;line-height:5px;font-size:0;background:{color};">&nbsp;</td>'
            for w, color, cls in parts if w > 0
        )
        return (
            '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" '
            f'style="margin-top:8px;border-radius:3px;overflow:hidden;"><tr>{cells}</tr></table>'
        )

    def weather_row(self, label: str, content_html: str, strong: bool = False) -> str:
        """One label/content row; strong labels (明日预报) use the accent colour."""
        label_style = (
            f'font-weight:700;color:{C["accent"]};' if strong else f'color:{C["muted"]};'
        )
        return (
            "<tr>"
            f'<td valign="top" width="66" class="{"db-accent" if strong else "db-muted"}" style="width:66px;'
            f'font-family:{FONT_SANS};font-size:13px;line-height:1.8;{label_style}padding:3px 0;white-space:nowrap;">'
            f"{html.escape(label)}</td>"
            f'<td valign="top" class="db-text" style="font-family:{FONT_SANS};font-size:15px;line-height:1.75;'
            f'color:{C["text"]};padding:3px 0 3px 10px;">{content_html}</td>'
            "</tr>"
        )

    def rain_bar(self, periods: List[Tuple[str, str, int]]) -> str:
        """One continuous blue bar; each period holds its colour mid-cell and blends at the edges.

        The text keeps fixed dark colours (no dark-mode class): the bar stays light
        in dark mode too. bgcolor = the wettest period, for clients without gradients.
        """
        n = len(periods)
        cols = [rain_colour(level) for _, _, level in periods]
        stops = []
        for i, c in enumerate(cols):
            stops += [f"{c} {(i + 0.22) / n * 100:.0f}%", f"{c} {(i + 0.78) / n * 100:.0f}%"]
        grad = f"linear-gradient(90deg,{cols[0]} 0%,{','.join(stops)},{cols[-1]} 100%)"
        wettest = cols[max(range(n), key=lambda i: periods[i][2])]
        cells = "".join(
            f'<td align="center" width="{100 // n}%" style="padding:8px 4px;">'
            f'<div style="font-family:{FONT_SANS};font-size:12px;line-height:1.4;color:#5f6b76;">{html.escape(label)}</div>'
            f'<div style="font-family:{FONT_SANS};font-size:17px;line-height:1.35;font-weight:700;color:#1f2a33;">{html.escape(shown)}</div></td>'
            for label, shown, _ in periods
        )
        return (
            '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="border-collapse:separate;">'
            f'<tr><td class="db-rainbar" bgcolor="{wettest}" style="background:{wettest};background-image:{grad};border-radius:10px;">'
            '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0">'
            f"<tr>{cells}</tr></table></td></tr></table>"
        )

    def news(self, lines: List[str]) -> str:
        blocks = parse_numbered(lines)
        if not any(kind == "item" for kind, _ in blocks):
            return self.generic_body(lines)
        out = ""
        first = True
        for kind, payload in blocks:
            if kind == "md":
                out += _row(self.text_block(str(payload)), "0 32px 12px")
                continue
            item: Dict[str, object] = payload  # type: ignore[assignment]
            title, body = split_title(str(item["text"]))
            body, source = split_trailing_link(body)
            # The first story is set as the lead: a label and a larger serif title.
            number = f"{int(item['num']):02d}"  # type: ignore[arg-type]
            inner = (
                f'<div class="db-accent" style="font-family:{FONT_SANS};font-size:14px;line-height:1.4;'
                f'font-weight:700;letter-spacing:1px;color:{C["accent"]};">{number}{" · 头条" if first else ""}</div>'
            )
            if title:
                title_size = "22px" if first else "19px"
                inner += (
                    f'<div class="db-ink" style="font-family:{FONT_SERIF};font-size:{title_size};line-height:1.5;'
                    f'font-weight:700;color:{C["ink"]};margin-top:6px;">{self.inline(title)}</div>'
                )
            if body:
                inner += (
                    f'<div class="db-text" style="font-family:{FONT_SANS};font-size:15.5px;line-height:1.85;'
                    f'color:{C["text"]};margin-top:10px;">{self.inline(body)}</div>'
                )
            if source:
                inner += self.source_button(source[0], source[1])
            border = "" if first else f"border-top:1px solid {C['rule']};"
            out += (
                f'<tr><td class="db-px" style="padding:0 32px;">'
                f'<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr>'
                f'<td class="db-rule" style="{border}padding:{"4px" if first else "22px"} 0 22px;">{inner}</td>'
                "</tr></table></td></tr>\n"
            )
            first = False
        return out

    def reading(self, lines: List[str]) -> str:
        items = parse_reading(lines)
        if not items:
            text = "\n".join(lines).strip()
            if not text:
                return ""
            note = (
                '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0">'
                f'<tr><td class="db-reading db-muted db-inner" style="background:{C["reading"]};border-radius:12px;'
                f'padding:16px 20px;font-family:{FONT_SANS};font-size:15px;line-height:1.8;color:{C["muted"]};">'
                f"{self.block(text)}</td></tr></table>"
            )
            return _row(note, "0 32px")
        out = ""
        for index, item in enumerate(items):
            fields: List[List[str]] = item["fields"]  # type: ignore[assignment]
            values: Dict[str, str] = {}
            others: List[List[str]] = []
            for key, value in fields:
                slot = next((s for s in ("类型", "推荐理由", "适合用途", "来源") if s in key and s not in values), None)
                if slot:
                    values[slot] = value
                else:
                    others.append([key, value])
            inner = ""
            if "类型" in values:
                inner += (
                    f'<div class="db-accent" style="font-family:{FONT_SANS};font-size:12px;line-height:1.6;'
                    f'font-weight:700;letter-spacing:.5px;color:{C["accent"]};">{self.inline(values["类型"])}</div>'
                )
            inner += (
                f'<div class="db-ink" style="font-family:{FONT_SERIF};font-size:20px;line-height:1.5;'
                f'font-weight:700;color:{C["ink"]};margin-top:8px;">{self.inline(str(item["title"]))}</div>'
            )
            if item["extra"]:
                inner += (
                    f'<div class="db-text" style="font-family:{FONT_SANS};font-size:15px;line-height:1.8;'
                    f'color:{C["text"]};margin-top:6px;">{self.inline(str(item["extra"]))}</div>'
                )
            if "推荐理由" in values:
                inner += (
                    f'<div class="db-text" style="font-family:{FONT_SANS};font-size:15.5px;line-height:1.85;'
                    f'color:{C["text"]};margin-top:12px;">{self.inline(values["推荐理由"])}</div>'
                )
            for label, value in ([["适合用途", values["适合用途"]]] if "适合用途" in values else []) + others:
                inner += (
                    f'<div class="db-text" style="font-family:{FONT_SANS};font-size:14px;line-height:1.8;'
                    f'color:{C["text"]};margin-top:12px;"><span class="db-ink" style="font-weight:700;color:{C["ink"]};">'
                    f"{html.escape(label)}</span>&nbsp;&nbsp;{self.inline(value)}</div>"
                )
            if "来源" in values:
                link = _SINGLE_LINK_RE.fullmatch(values["来源"].strip())
                if link:
                    inner += self.source_button(link.group(1), link.group(2))
                else:
                    inner += (
                        f'<div class="db-muted" style="font-family:{FONT_SANS};font-size:13px;line-height:1.6;'
                        f'color:{C["muted"]};margin-top:12px;">来源：{self.inline(values["来源"])}</div>'
                    )
            card = (
                '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0">'
                f'<tr><td class="db-reading db-inner" style="background:{C["reading"]};border-left:3px solid {C["accent"]};'
                f'border-radius:0 12px 12px 0;padding:20px 22px;">{inner}</td></tr></table>'
            )
            out += _row(card, f"{'0' if index == 0 else '14px'} 32px 0")
        return out

    def motto(self, lines: List[str]) -> str:
        text = "\n".join(lines).strip()
        if not text:
            return ""
        inner = (
            f'<div class="db-accent" style="font-family:{FONT_SERIF};font-size:40px;line-height:.9;'
            f'color:{C["accent"]};height:22px;">&ldquo;</div>'
            f'<div class="db-ink" style="font-family:{FONT_SANS};font-size:16.5px;line-height:1.95;'
            f'color:{C["ink"]};">{self.block(text)}</div>'
        )
        card = (
            '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0">'
            f'<tr><td class="db-motto db-inner" style="background:{C["motto"]};border-radius:14px;'
            f'padding:20px 24px 10px;">{inner}</td></tr></table>'
        )
        return _row(card, "0 32px")

    # -- weekday columns (skill docs/local-columns.md) -------------------------

    def _quiet(self, text: str) -> str:
        """Inline Markdown whose links read as bold names (like the weather footer), never underlined link text."""
        return self.inline(text).replace("text-decoration:underline;", "text-decoration:none;font-weight:600;white-space:nowrap;")

    def _column_caption(self, lines: List[str], top: str = "0") -> str:
        """Footer line of a column: 「更多：[…](…)」/「数据：[…](…)」 as a quiet label + linked names."""
        if not lines:
            return ""
        text = " ".join(lines)
        m = re.match(r"^(更多|数据|数据来源)[：:]\s*(.*)$", text)
        if m:
            label = "数据来源" if m.group(1).startswith("数据") else m.group(1)
            inner = (f'<span class="db-muted" style="color:{C["muted"]};letter-spacing:1px;">{label}</span>'
                     f"&nbsp;&nbsp;{self._quiet(m.group(2))}")
        else:
            inner = self._quiet(text)
        return _row(
            f'<div class="db-muted" style="font-family:{FONT_SANS};font-size:12.5px;line-height:1.7;color:{C["muted"]};">'
            f"{inner}</div>", f"{top} 32px 0")

    def _pill_link(self, label: str, url: str) -> str:
        return (
            '<table role="presentation" cellpadding="0" cellspacing="0" border="0" style="border-collapse:separate;"><tr>'
            f'<td class="db-btn" style="border:1px solid {C["btn_border"]};border-radius:999px;padding:4px 12px;white-space:nowrap;">'
            f'<a class="db-link" href="{html.escape(url, quote=True)}" style="font-family:{FONT_SANS};font-size:12.5px;'
            f'line-height:1.5;font-weight:600;color:{C["link"]};text-decoration:none;white-space:nowrap;">{label}</a>'
            "</td></tr></table>"
        )

    def _weather_cell(self, wx: Tuple[str, str, str, str, str, str], big: str = "15px") -> str:
        """「🌤️ 13°/7° 40%」: icon, high (bold) / low, rain chance (highlighted from 50%)."""
        _, icon, _, lo, hi, pop = wx
        wet = int(pop) >= 50
        pop_cls, pop_style = ("db-link", f'color:{C["link"]};font-weight:700;') if wet else ("db-muted", f'color:{C["muted"]};')
        return (
            f'<span style="white-space:nowrap;">{html.escape(icon)}&nbsp;'
            f'<span class="db-ink" style="font-family:{FONT_SERIF};font-size:{big};font-weight:700;color:{C["ink"]};">{html.escape(hi)}°</span>'
            f'<span class="db-muted" style="color:{C["muted"]};">/{html.escape(lo)}°</span>'
            f'&nbsp;&nbsp;<span class="{pop_cls}" style="font-size:12.5px;{pop_style}">{html.escape(pop)}%</span></span>'
        )

    def _weekend_grid(self, cities: List[Tuple[str, Dict[str, Tuple[str, str, str, str, str, str]]]],
                      link: Optional[Tuple[str, str]]) -> str:
        """Station-screen table above the event cards: one row per city, one column per weekend day."""
        dates: List[str] = []
        for _, days in cities:
            dates += [d for d in days if d not in dates]
        right = ""
        if link:
            right = (f'<a class="db-link" href="{html.escape(link[1], quote=True)}" style="color:{C["link"]};'
                     f'text-decoration:none;font-weight:600;white-space:nowrap;">{self.inline(link[0])} →</a>')
        head = (
            '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr>'
            f'<td class="db-accent" style="font-family:{FONT_SANS};font-size:12px;line-height:1.4;font-weight:700;'
            f'letter-spacing:1px;color:{C["accent"]};">周末天气</td>'
            f'<td align="right" style="font-family:{FONT_SANS};font-size:12px;line-height:1.4;">{right}</td></tr></table>'
        )
        weekday = {}
        for _, days in cities:
            for d, wx in days.items():
                weekday.setdefault(d, wx[0])
        cell = f"font-family:{FONT_SANS};font-size:14px;line-height:1.5;padding:7px 0;"
        rows = ('<tr><td class="db-muted" style="' + cell + f'color:{C["muted"]};font-size:12px;padding-top:0;"></td>'
                + "".join(f'<td class="db-muted" style="{cell}color:{C["muted"]};font-size:12px;padding-top:0;">'
                          f'周{html.escape(weekday[d])}&nbsp;&nbsp;{html.escape(d)}</td>' for d in dates)
                + "</tr>")
        for city, days in cities:
            line = f'border-top:1px solid {C["rule"]};'
            rows += (f'<tr><td width="22%" class="db-ink db-rule" style="{cell}{line}width:22%;font-weight:600;color:{C["ink"]};">'
                     f"{html.escape(city)}</td>"
                     + "".join(f'<td class="db-text db-rule" style="{cell}{line}color:{C["text"]};">'
                               f'{self._weather_cell(days[d]) if d in days else "—"}</td>' for d in dates)
                     + "</tr>")
        grid = ('<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" '
                f'style="margin-top:10px;">{rows}</table>')
        return (
            '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="border-collapse:separate;">'
            f'<tr><td class="db-sky" style="background:{C["sky_panel"]};border-radius:10px;padding:12px 16px 8px;">'
            f"{head}{grid}</td></tr></table>"
        )

    def _event_tile(self, days: Dict[str, Tuple[str, str, str, str, str, str]],
                    link: Optional[Tuple[str, str]], when: str, first_day: Optional[str] = None) -> str:
        """Right column of an event card: the date in calendar style plus that day's weather.

        One weekend day: month, big day, weekday, 「🌤 13°/5° 40%」 and the description.
        Several days: month, big range (or 「开放中 · 至 12/10」 when it started before
        the weekend), then one weather row per weekend day the event is on. The whole
        tile links to the city's forecast.
        """
        dates = list(days)
        first, last = dates[0], dates[-1]
        month = first.split("/")[0]
        big = first.split("/")[1]
        label = f"{month}月"
        dm = _EVENT_RANGE_RE.match(when.strip())
        um = _EVENT_UNTIL_RE.match(when.strip())
        first_month = int(month)

        def key(d: str) -> Tuple[int, int, int]:
            # M/D has no year: a month more than half a year from the weekend's is in the year before or after.
            m, dd = (int(x) for x in d.split("/"))
            return (-1 if m - first_month > 6 else 1 if first_month - m > 6 else 0, m, dd)

        if um:  # 「～11/23」: running already, until that day
            label, big = "开放中", f"至 {um.group(1)}/{um.group(2)}"
        elif dm:
            start = f"{dm.group(1)}/{dm.group(2)}"
            end = f"{dm.group(3) or dm.group(1)}/{dm.group(4)}"
            if key(start) < key(first_day or first):  # already running before the weekend
                label, big = "开放中", f"至 {end}"
            else:
                big = f"{start.split('/')[1]}–{end.split('/')[1]}"
                if end.split("/")[0] != month:
                    label = f"{month}–{end.split('/')[0]}月"
        elif len(dates) > 1:  # listed days 「11/21（六）・22（日）」: the days it is on, rows below show each
            big = "·".join(d.split("/")[1] for d in dates) if len(dates) == 2 else f"{first.split('/')[1]}–{last.split('/')[1]}"
            if last.split("/")[0] != month:
                label = f"{month}–{last.split('/')[0]}月"
        long_run = label == "开放中"
        sans = f"font-family:{FONT_SANS};"
        inner = (
            f'<div class="db-muted" style="{sans}font-size:11.5px;line-height:1.4;letter-spacing:1px;color:{C["muted"]};">{label}</div>'
            f'<div class="db-ink" style="font-family:{FONT_SERIF};font-size:{"20px" if long_run else "28px" if len(dates) > 1 else "32px"};'
            f'line-height:1.15;font-weight:700;color:{C["ink"]};white-space:nowrap;margin-top:2px;">{html.escape(big)}</div>'
        )
        if len(dates) == 1:
            wx = days[first]
            inner += (
                f'<div class="db-accent" style="{sans}font-size:12.5px;line-height:1.5;font-weight:700;color:{C["accent"]};'
                f'margin-top:2px;">周{html.escape(wx[0])}</div>'
                f'<div style="{sans}font-size:13px;line-height:1.5;margin-top:6px;">{self._weather_cell(wx, "18px")}</div>'
                f'<div class="db-muted" style="{sans}font-size:12px;line-height:1.5;color:{C["muted"]};">{html.escape(wx[2])}</div>'
            )
        else:
            rows = "".join(
                f'<tr><td class="db-accent" style="{sans}font-size:12px;line-height:1.6;font-weight:700;color:{C["accent"]};'
                f'padding:1px 6px 1px 0;">{html.escape(wx[0])}</td>'
                f'<td style="{sans}font-size:13px;line-height:1.6;padding:1px 0;">{self._weather_cell(wx, "14px")}</td></tr>'
                for wx in days.values()
            )
            inner += ('<table role="presentation" class="db-evrows" cellpadding="0" cellspacing="0" border="0" align="center" '
                      f'style="margin:8px auto 0;">{rows}</table>')
        if link:
            inner = (f'<a href="{html.escape(link[1], quote=True)}" style="display:block;text-decoration:none;color:inherit;">'
                     f"{inner}</a>")
        return inner

    def events(self, lines: List[str]) -> str:
        """本周末活动: weekend-weather table, then one card per event.

        Item format: **名称**（中文意思）— 时间 · 地点。亮点。需预约：…。[活动页](url)
        Lines written by finalize (all optional; a line that does not parse is dropped):
          - 连休：11/21（六）–11/23（一）共 3 天 · 11/23 勤劳感谢日   a note above the table
          - 周末天气：tenki.jp 预报｜[链接名](url)        table heading link
          - 天气·城市：11/21（六）🌤️ 晴时有云 3–13℃ 降水 40%｜11/22（日）…   one table row
             - 天气：箕面市｜11/21（六）…｜[链接名](url)     indented under an item: that event's tile
        An item that does not match is shown as text in its card.
        """
        head_link: Optional[Tuple[str, str]] = None
        holiday = ""
        cities: List[Tuple[str, Dict[str, Tuple[str, str, str, str, str, str]]]] = []
        item_wx: Dict[int, Tuple[str, Dict[str, Tuple[str, str, str, str, str, str]], Optional[Tuple[str, str]]]] = {}
        kept: List[str] = []
        count = 0
        for line in lines:
            if _LIST_ITEM_RE.match(line):
                count += 1
            elif count and (m := _EVENT_WX_RE.match(line)):
                place, _, rest = m.group(1).partition("｜")
                days, link = parse_weather_days(rest)
                if days and place.strip():
                    item_wx[count - 1] = (place.strip(), days, link)
                continue
            elif m := _HOLIDAY_RUN_RE.match(line):
                holiday = m.group(1)
                continue
            elif m := _WEEKEND_HEAD_RE.match(line):
                lm = _MD_LINK_RE_FULL.search(m.group(1))
                head_link = (lm.group(1), lm.group(2)) if lm else None
                continue
            elif m := _WEEKEND_CITY_RE.match(line):
                days, _ = parse_weather_days(m.group(2))
                if days:
                    cities.append((m.group(1).strip(), days))
                continue
            kept.append(line)
        intro, items, footer = split_list_section(kept)
        if not items:
            return self.generic_body(kept)
        # First day the weather covers (the table's first column): an event that starts
        # before it is 「开放中」, even when its own line lacks that day's forecast.
        first_day = next(iter(cities[0][1]), None) if cities else None
        out = ""
        if intro:
            span, sep, rest = intro[0].partition(" · ")
            cap = (f'<span class="db-ink" style="font-family:{FONT_SERIF};font-size:17px;font-weight:700;color:{C["ink"]};">'
                   f"{self.inline(span)}</span>")
            if sep:
                cap += f'&nbsp;&nbsp;<span class="db-muted" style="color:{C["muted"]};">{self.inline(rest)}</span>'
            for extra in intro[1:]:
                cap += f'<div class="db-muted" style="color:{C["muted"]};">{self.inline(extra)}</div>'
            out += _row(f'<div style="font-family:{FONT_SANS};font-size:13.5px;line-height:1.7;">{cap}</div>', "0 32px 12px")
        if holiday:
            out += _row(
                '<table role="presentation" cellpadding="0" cellspacing="0" border="0" style="border-collapse:separate;">'
                f'<tr><td class="db-sand" bgcolor="{C["sand_bg"]}" style="background:{C["sand_bg"]};color:{C["sand_text"]};'
                f'border-radius:8px;padding:5px 10px;font-family:{FONT_SANS};font-size:13px;line-height:1.6;">'
                f"<b>连休</b>&nbsp;&nbsp;{self.inline(holiday)}</td></tr></table>", "0 32px 12px")
        if cities:
            out += _row(self._weekend_grid(cities, head_link), "0 32px 12px")
        for index, (_, text) in enumerate(items):
            body, link = split_trailing_link(text)
            m = _BOLD_HEAD_RE.match(body)
            name, gloss, rest = (m.group(1), m.group(2) or "", m.group(3)) if m else ("", "", body)
            rest = rest.lstrip("—–- ").strip()
            meta, _, desc = rest.partition("。")
            when, where = (re.split(r"\s*·\s+", meta, maxsplit=1) + [""])[:2]
            booking = ""
            # Only the format's own 「需预约：…」 sentence; 「无需预约」「不需预约」 is just text.
            bm = re.search(r"(?:^|(?<=[。，；\s]))需预约[：:]\s*([^。]*)。?", desc)
            if bm:
                booking = bm.group(1).strip()
                desc = (desc[: bm.start()] + desc[bm.end():]).strip()
            inner = ""
            if name:
                inner += (f'<div class="db-ink" style="font-family:{FONT_SERIF};font-size:17.5px;line-height:1.45;font-weight:700;'
                          f'color:{C["ink"]};">{self.inline(name)}</div>')
            if gloss:
                inner += (f'<div class="db-muted" style="font-family:{FONT_SANS};font-size:13px;line-height:1.6;'
                          f'color:{C["muted"]};margin-top:2px;">{self.inline(gloss)}</div>')
            if bm:
                # The reminder sits under the name, before time and place.
                inner += (
                    '<table role="presentation" cellpadding="0" cellspacing="0" border="0" style="margin-top:10px;border-collapse:separate;">'
                    f'<tr><td class="db-sand" bgcolor="{C["sand_bg"]}" style="background:{C["sand_bg"]};color:{C["sand_text"]};'
                    f'border-radius:8px;padding:5px 10px;font-family:{FONT_SANS};font-size:13px;line-height:1.6;">'
                    f'<b>需预约</b>{"&nbsp;&nbsp;" + self.inline(booking) if booking else ""}</td></tr></table>'
                )
            facts = [(k, v.strip()) for k, v in (("时间", when), ("地点", where)) if v.strip()] if m else []
            if facts:
                inner += ('<table role="presentation" cellpadding="0" cellspacing="0" border="0" style="margin-top:10px;">'
                          + "".join(
                              f'<tr><td valign="top" class="db-muted" style="font-family:{FONT_SANS};font-size:12.5px;line-height:1.7;'
                              f'color:{C["muted"]};padding:1px 10px 1px 0;white-space:nowrap;">{k}</td>'
                              f'<td valign="top" class="db-text" style="font-family:{FONT_SANS};font-size:14px;line-height:1.7;'
                              f'color:{C["text"]};padding:1px 0;">{self.inline(v)}</td></tr>' for k, v in facts)
                          + "</table>")
            note = desc.strip() if m else rest
            if note:
                inner += (f'<div class="db-text" style="font-family:{FONT_SANS};font-size:15px;line-height:1.8;'
                          f'color:{C["text"]};margin-top:8px;">{self.inline(note)}</div>')
            tile = self._event_tile(item_wx[index][1], item_wx[index][2], when, first_day) if index in item_wx else ""
            button = self._pill_link("活动详情 →", link[1]) if link else ""
            if tile or button:
                # Left cell spans both rows; on the right the tile is centred in the
                # upper row and the button sits in the bottom row, so every card has
                # its button in the same corner. Clients that ignore rowspan heights
                # just stack the two.
                side = f'border-left:1px solid {C["rule"]};padding-left:16px;'
                inner = (
                    '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0">'
                    f'<tr><td rowspan="2" valign="top" class="db-evmain" style="padding:0 16px 0 0;">{inner}</td>'
                    f'<td width="128" valign="middle" align="center" class="db-evside db-rule" style="width:128px;{side}'
                    f'padding-bottom:10px;">{tile}</td></tr>'
                    f'<tr><td width="128" height="1" valign="bottom" align="center" class="db-evside db-evbtn db-rule" '
                    f'style="width:128px;{side}">{button}</td></tr></table>'
                )
            card = (
                '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="border-collapse:separate;">'
                f'<tr><td class="db-reading db-inner" style="background:{C["reading"]};border-radius:12px;padding:16px 18px;">'
                f"{inner}</td></tr></table>"
            )
            out += _row(card, f"{'0' if index == 0 else '10px'} 32px 0")
        return out + self._column_caption(footer, "12px")

    def music(self, lines: List[str]) -> str:
        """本周日本流行: ranked rows (big rank, title, artist, MV pill). Item: **歌名** · 歌手 · [MV](url)"""
        intro, items, footer = split_list_section(lines)
        if not items:
            return self.generic_body(lines)
        rows = ""
        for index, (rank, text) in enumerate(items):
            body, link = split_trailing_link(text)
            body = body.rstrip(" ·")
            m = _BOLD_HEAD_RE.match(body)
            title, artist = (m.group(1), m.group(3).lstrip("·・ ").strip()) if m else (body, "")
            if m and m.group(2):
                title += f"（{m.group(2)}）"
            mv = self._pill_link("▶ MV", link[1]) if link else ""
            border = "" if index == 0 else f'border-top:1px solid {C["panel_border"]};'
            rows += (
                f'<tr><td valign="top" width="40" class="db-accent db-rule" style="width:40px;{border}padding:12px 0;'
                f'font-family:{FONT_SERIF};font-size:26px;line-height:1.1;font-weight:700;color:{C["accent"]};">{rank}</td>'
                f'<td valign="top" class="db-rule" style="{border}padding:12px 8px 12px 4px;">'
                f'<div class="db-ink" style="font-family:{FONT_SANS};font-size:16px;line-height:1.5;font-weight:700;'
                f'color:{C["ink"]};word-break:break-word;">{self.inline(title)}</div>'
                + (f'<div class="db-muted" style="font-family:{FONT_SANS};font-size:13.5px;line-height:1.6;color:{C["muted"]};'
                   f'margin-top:2px;">{self.inline(artist)}</div>' if artist else "")
                + "</td>"
                f'<td valign="middle" align="right" width="64" class="db-rule" style="width:64px;{border}padding:12px 0;">{mv}</td></tr>'
            )
        caption = ""
        if intro:
            caption = (f'<div class="db-muted" style="font-family:{FONT_SANS};font-size:12.5px;line-height:1.6;'
                       f'color:{C["muted"]};margin-bottom:4px;">{self._quiet(" ".join(intro))}</div>')
        card = (
            '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="border-collapse:separate;">'
            f'<tr><td class="db-reading db-inner" style="background:{C["reading"]};border-radius:12px;padding:14px 18px 6px;">'
            f'{caption}<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0">{rows}</table>'
            "</td></tr></table>"
        )
        return _row(card, "0 32px") + self._column_caption(footer, "10px")

    def trends(self, lines: List[str]) -> str:
        """本周搜索热点: numbered topics with a one-line why and the source. Item: **话题** — 说明。[来源](url)"""
        intro, items, footer = split_list_section(lines)
        if not items:
            return self.generic_body(lines)
        rows = ""
        for index, (rank, text) in enumerate(items):
            body, link = split_trailing_link(text)
            m = _BOLD_HEAD_RE.match(body)
            topic, summary = (m.group(1), m.group(3).lstrip("—–- ").strip()) if m else ("", body)
            if m and m.group(2):
                topic += f"（{m.group(2)}）"
            src = ""
            if link:
                src = (f'<div style="margin-top:6px;"><a class="db-link" href="{html.escape(link[1], quote=True)}" '
                       f'style="font-family:{FONT_SANS};font-size:12.5px;line-height:1.5;font-weight:600;color:{C["link"]};'
                       f'text-decoration:none;">{self.inline(link[0])}</a></div>')
            border = "" if index == 0 else f'border-top:1px solid {C["panel_border"]};'
            rows += (
                f'<tr><td valign="top" width="30" class="db-rule" style="width:30px;{border}padding:14px 0 12px;">'
                f'<div class="db-bar" style="width:22px;height:22px;line-height:22px;border-radius:11px;background:{C["accent"]};'
                f'color:#ffffff;text-align:center;font-family:{FONT_SANS};font-size:12px;font-weight:700;">{rank}</div></td>'
                f'<td valign="top" class="db-rule" style="{border}padding:12px 0 12px 6px;">'
                + (f'<div class="db-ink" style="font-family:{FONT_SANS};font-size:16px;line-height:1.5;font-weight:700;'
                   f'color:{C["ink"]};">{self.inline(topic)}</div>' if topic else "")
                + f'<div class="db-text" style="font-family:{FONT_SANS};font-size:15px;line-height:1.75;color:{C["text"]};'
                  f'margin-top:2px;">{self.inline(summary)}</div>{src}</td></tr>'
            )
        card = (
            '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="border-collapse:separate;">'
            f'<tr><td class="db-reading db-inner" style="background:{C["reading"]};border-radius:12px;padding:6px 18px;">'
            f'<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0">{rows}</table>'
            "</td></tr></table>"
        )
        out = self._column_caption(intro)
        return out + _row(card, f"{'12px' if intro else '0'} 32px 0") + self._column_caption(footer, "10px")

    def source_button(self, label_md: str, url: str) -> str:
        """Outlined "阅读原文 · 来源名 →" button; padding sits on the cell so Outlook keeps it.

        A generic link text such as [来源] names no source, so the button just
        says "阅读原文 →" rather than inventing one.
        """
        name = label_md.replace("*", "").strip()
        label = "阅读原文" if name.lower() in _GENERIC_SOURCE_LABELS else f"阅读原文 · {self.inline(label_md)}"
        return (
            '<table role="presentation" cellpadding="0" cellspacing="0" border="0" style="margin-top:14px;border-collapse:separate;"><tr>'
            f'<td class="db-btn" style="border:1px solid {C["btn_border"]};border-radius:999px;padding:6px 14px;">'
            f'<a class="db-link" href="{html.escape(url, quote=True)}" style="font-family:{FONT_SANS};font-size:13px;'
            f'line-height:1.5;font-weight:600;color:{C["link"]};text-decoration:none;">'
            f"{label} →</a></td></tr></table>"
        )

    def text_block(self, text: str) -> str:
        return (
            f'<div class="db-text" style="font-family:{FONT_SANS};font-size:15.5px;line-height:1.8;'
            f'color:{C["text"]};">{self.block(text)}</div>'
        )

    def generic_body(self, lines: List[str]) -> str:
        text = "\n".join(lines).strip()
        return _row(self.text_block(text), "0 32px") if text else ""

    def news_nav(self, titles: List[str]) -> str:
        """Compact list of today's headlines right under the masthead."""
        if len(titles) < 2:
            return ""
        lines = "".join(
            "<tr>"
            f'<td valign="top" width="28" class="db-accent" style="width:28px;font-family:{FONT_SANS};font-size:13px;'
            f'line-height:1.75;font-weight:700;color:{C["accent"]};padding:3px 0;">{index:02d}</td>'
            f'<td valign="top" class="db-ink" style="font-family:{FONT_SANS};font-size:14.5px;line-height:1.75;'
            f'color:{C["ink"]};padding:3px 0;">{self.inline(title)}</td>'
            "</tr>"
            for index, title in enumerate(titles, 1)
        )
        inner = (
            f'<div class="db-muted" style="font-family:{FONT_SANS};font-size:12px;line-height:1.4;font-weight:700;'
            f'letter-spacing:1px;color:{C["muted"]};margin-bottom:6px;">今日要闻 · {len(titles)} 条</div>'
            f'<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0">{lines}</table>'
        )
        rule = (
            f'<tr><td class="db-px" style="padding:0 32px;"><div class="db-rule" style="border-top:1px solid {C["rule"]};'
            f'height:0;line-height:0;font-size:0;">&nbsp;</div></td></tr>\n'
        )
        return _row(inner, "22px 32px 20px") + rule

    def footer(self) -> str:
        return (
            f'<tr><td class="db-px" style="padding:36px 32px 30px;">'
            f'<div class="db-rule" style="border-top:1px solid {C["rule"]};height:0;line-height:0;font-size:0;">&nbsp;</div>'
            f'<div class="db-muted" style="font-family:{FONT_SANS};font-size:12px;line-height:1.7;color:{C["muted"]};'
            f'margin-top:16px;text-align:center;">Daily Brief · 早间简报</div>'
            "</td></tr>\n"
        )


def _news_titles(sections: List[Dict[str, object]]) -> List[str]:
    """Bold titles of the first news section, as Markdown inline text."""
    for section in sections:
        if _kind(str(section["heading"])) != "news":
            continue
        titles = []
        for kind, payload in parse_numbered(section["lines"]):  # type: ignore[arg-type]
            if kind == "item":
                title, _ = split_title(str(payload["text"]))  # type: ignore[index]
                if title:
                    titles.append(title)
        if titles:
            return titles
    return []


def _preheader(sections: List[Dict[str, object]]) -> str:
    titles = _news_titles(sections)
    return "今日要闻：" + "｜".join(_plain(t) for t in titles[:3]) if titles else ""


def render_daily_brief(
    md_text: str,
    md: MarkdownFn,
    cover: Optional[Dict[str, str]] = None,
    palette: str = DEFAULT_PALETTE,
) -> str:
    """Render Daily-Brief Markdown to a complete HTML email document.

    cover: optional {"src", "title", "credit"}; src is a cid: or relative URL.
    palette: amber (default), teal or indigo.
    """
    use_palette(palette)
    title, preamble, sections = split_sections(md_text)
    day = re.search(r"(\d{4})年(\d{1,2})月(\d{1,2})日", title or "")
    renderer = _Renderer(md, seed=int(f"{day.group(1)}{int(day.group(2)):02d}{int(day.group(3)):02d}") if day else 0)

    rows = renderer.masthead(title, cover)
    rows += renderer.news_nav(_news_titles(sections))
    if any(s.strip() for s in preamble):
        rows += _row(renderer.text_block("\n".join(preamble).strip()), "24px 32px 0")
    for index, section in enumerate(sections):
        heading = str(section["heading"])
        lines: List[str] = section["lines"]  # type: ignore[assignment]
        kind = _kind(heading)
        rows += renderer.section_header(heading, kind, index == 0)
        if kind == "weather":
            rows += renderer.weather(heading, lines)
        elif kind == "news":
            rows += renderer.news(lines)
        elif kind == "reading":
            rows += renderer.reading(lines)
        elif kind == "motto":
            rows += renderer.motto(lines)
        elif kind in ("events", "music", "trends"):
            rows += getattr(renderer, kind)(lines)
        else:
            rows += renderer.generic_body(lines)
    rows += renderer.footer()

    preheader = html.escape(_preheader(sections))
    page_title = html.escape(title or "早间简报")
    return f"""<!doctype html>
<html lang="zh-CN" xmlns="http://www.w3.org/1999/xhtml" xmlns:o="urn:schemas-microsoft-com:office:office">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="X-UA-Compatible" content="IE=edge">
<meta name="color-scheme" content="light dark">
<meta name="supported-color-schemes" content="light dark">
<meta name="format-detection" content="telephone=no,date=no,address=no,email=no">
<title>{page_title}</title>
<!--[if mso]><style>table,td,div,span,a{{font-family:'Microsoft YaHei',Arial,sans-serif!important;}}</style><![endif]-->
<style>{CSS_TEMPLATE.substitute(DARK, wx_dark=_WX_DARK_CSS)}</style>
</head>
<body class="db-page" style="margin:0;padding:0;background:{C['page']};">
<div style="display:none;max-height:0;max-width:0;overflow:hidden;opacity:0;mso-hide:all;font-size:1px;line-height:1px;color:{C['page']};">{preheader}&#8199;&#847;&#8199;&#847;&#8199;&#847;&#8199;&#847;&#8199;&#847;</div>
<table role="presentation" class="db-page" width="100%" cellpadding="0" cellspacing="0" border="0" bgcolor="{C['page']}" style="background:{C['page']};">
<tr><td class="db-outer" align="center" style="padding:28px 12px;">
<!--[if mso]><table role="presentation" width="790" cellpadding="0" cellspacing="0" border="0" align="center"><tr><td><![endif]-->
<table role="presentation" class="db-card" width="100%" cellpadding="0" cellspacing="0" border="0" bgcolor="{C['card']}" style="max-width:790px;margin:0 auto;background:{C['card']};border-radius:16px;font-family:{FONT_SANS};">
{rows}</table>
<!--[if mso]></td></tr></table><![endif]-->
</td></tr>
</table>
</body>
</html>"""
