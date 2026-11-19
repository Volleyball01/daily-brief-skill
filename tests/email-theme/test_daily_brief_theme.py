# -*- coding: utf-8 -*-
"""
Regression tests for the daily-brief email layout.

Run:  pwsh -File tests/test-email-theme.ps1   (or: python -m unittest discover -s tests/email-theme -p "test_*.py")
"""

from __future__ import annotations

import html
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

THEME_DIR = Path(__file__).resolve().parents[2] / "email-theme"
FIXTURES = Path(__file__).resolve().parent / "daily-brief-fixtures"
sys.path.insert(0, str(THEME_DIR))

import daily_brief_theme  # noqa: E402
import render_email  # noqa: E402

FIELD_PREFIX_RE = re.compile(r"^\s*[-*+]\s+[^：:\n*]{1,14}[：:]", re.M)
MD_LINK_RE = re.compile(r"\[([^\]]+)\]\((https?://[^\s)]+)\)")


def render(md_text: str) -> str:
    return render_email.render_html(md_text)


def visible_text(page: str) -> str:
    body = page.split("<body", 1)[1]
    body = re.sub(r'<div style="display:none.*?</div>', "", body, count=1, flags=re.S)
    return html.unescape(re.sub(r"<[^>]+>", "", body))


def content_tokens(md_text: str) -> set:
    """CJK runs and Latin/number tokens a reader must still see in the email."""
    # intended display changes: "最高 22℃ / 最低 9℃" -> "22° / 9°", "09月" in the H1 -> "9月"
    text = re.sub(
        r"(?m)^(\s*[-*+]\s+气温[：:].*)$", lambda m: re.sub(r"最[高低]\s*(?=-?\d)", "", m.group(1)), md_text
    )
    text = re.sub(r"(?m)^(#\s.*)$", lambda m: re.sub(r"(?<!\d)0(\d)(?=[月日])", r"\1", m.group(1)), text)
    text = re.sub(r"(?s)<!--.*?-->", "", text)  # HTML comments are never shown, in any layout
    # a bare "nothing in effect" 预警 line is hidden on purpose
    text = re.sub(
        r"(?m)^\s*[-*+]\s+(?:预警|注意报)[^：:\n]*[：:]\s*(.*)$",
        lambda m: "" if daily_brief_theme.is_plain_no_alert(m.group(1)) else m.group(0),
        text,
    )
    text = MD_LINK_RE.sub(r"\1", text)
    text = FIELD_PREFIX_RE.sub("", text)
    text = re.sub(r"[*#`]", "", text)
    tokens = set(re.findall(r"[一-鿿]{2,}", text))
    tokens |= set(re.findall(r"[A-Za-z][A-Za-z0-9.%-]{2,}|\d+(?:\.\d+)?%?", text))
    return tokens


class FixtureIntegrityTest(unittest.TestCase):
    def test_every_fixture_keeps_all_text_and_links(self) -> None:
        fixtures = sorted(FIXTURES.glob("*.md"))
        self.assertGreaterEqual(len(fixtures), 3)
        for path in fixtures:
            with self.subTest(fixture=path.name):
                md_text = path.read_text(encoding="utf-8")
                page = render(md_text)
                self.assertIn('class="db-card"', page, "daily-brief layout must be used")
                text = visible_text(page)
                missing = sorted(t for t in content_tokens(md_text) if t not in text)
                self.assertEqual(missing, [], "content lost in rendering")
                for label, url in MD_LINK_RE.findall(md_text):
                    self.assertIn(f'href="{html.escape(url, quote=True)}"', page, url)
                credits = sum(page.count(f'href="{url}"') for url in daily_brief_theme.SOURCE_LINKS.values())
                self.assertEqual(
                    len(re.findall(r"<a\s", page)) - credits, len(MD_LINK_RE.findall(md_text)), "one anchor per Markdown link"
                )

    def test_email_safety_limits(self) -> None:
        for path in sorted(FIXTURES.glob("*.md")):
            with self.subTest(fixture=path.name):
                page = render(path.read_text(encoding="utf-8"))
                self.assertLess(len(page.encode("utf-8")), 90 * 1024, "stay well below Gmail's ~102KB clipping")
                style = re.search(r"<style>(.*?)</style>", page, re.S).group(1)
                self.assertLess(len(style.encode("utf-8")), 8 * 1024, "Gmail drops style blocks over 16KB")
                for banned in ("<script", "<img", "<link", "@import", "url("):
                    self.assertNotIn(banned, page)
                self.assertIn('<meta name="color-scheme" content="light dark">', page)
                self.assertIn("<!--[if mso]>", page)


class LayoutTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.edge = render((FIXTURES / "edge-cases.md").read_text(encoding="utf-8"))
        cls.today = render((FIXTURES / "2026-10-29-single-region.md").read_text(encoding="utf-8"))

    def test_masthead_date(self) -> None:
        self.assertIn(">10月29日</div>", self.today)
        self.assertIn("2026 · 星期四 · 早间简报", self.today)

    def test_news_titles_get_their_own_line_and_number(self) -> None:
        # every title is serif; the lead is labelled and one size larger
        self.assertRegex(self.today, r">01 · 头条</div><div class=\"db-ink\" style=\"font-family:'Noto Serif SC'[^\"]*font-size:22px[^>]*>西班牙高铁追尾事故")
        self.assertRegex(self.today, r">02</div><div class=\"db-ink\" style=\"font-family:'Noto Serif SC'[^\"]*font-size:19px[^>]*>美联储按兵不动")
        self.assertIn(">04</div>", self.today)
        # trailing source link becomes a button; a mid-sentence link stays inline
        self.assertRegex(self.today, r"<td class=\"db-btn\"[^>]*><a class=\"db-link\" href=\"https://english\.news\.cn/[^\"]*\"[^>]*>阅读原文 · 新华社 →</a>")
        self.assertRegex(self.edge, r"出现 <a class=\"db-link\"[^>]*>一个内联链接</a> 之后还有后文")
        self.assertIn("一条没有加粗标题的新闻，整段都是正文", self.edge)

    def test_headline_nav_under_masthead(self) -> None:
        nav = self.today.split("今日要闻 · 4 条", 1)
        self.assertEqual(len(nav), 2, "nav label with the item count")
        nav_block = nav[1].split("WEATHER", 1)[0]
        for title in ("西班牙高铁追尾事故", "美联储按兵不动", "日本「副首都」制度", "千叶县东北部发生 M5.4 地震"):
            self.assertIn(title, nav_block)
        self.assertNotIn("<a ", nav_block, "the nav has no links")
        single = render("# 2026年10月01日（星期四）早间简报\n\n## 📰 今日要闻\n\n1. **唯一一条** — 正文。\n")
        self.assertNotIn("今日要闻 · ", single, "no nav for a single story")

    def test_outdoors_section_heading(self) -> None:
        """今日户外环境 (with the season icon finalize writes) is the weather section; 今日天气 still works."""
        md_text = (FIXTURES / "2026-10-29-single-region.md").read_text(encoding="utf-8")
        old_heading = next(line for line in md_text.splitlines() if line.startswith("## ") and "今日天气" in line)
        page = render(md_text.replace(old_heading, "## 🍁 今日户外环境"))
        self.assertRegex(page, r">OUTDOORS</div><div class=\"db-ink\"[^>]*><span[^>]*>🍁</span>&nbsp;今日户外环境</div>")
        self.assertNotIn(">WEATHER<", page)
        self.assertIn('class="db-panel db-inner"', page, "rendered as the weather card")
        self.assertIn(">WEATHER</div>", self.today, "the older heading keeps its kicker")

    def test_rain_bar_and_tomorrow_line(self) -> None:
        self.assertIn('class="db-rainbar"', self.today, "the periods form one continuous bar")
        self.assertIn("linear-gradient(90deg,", self.today)
        self.assertIn(">午后</div>", self.today)
        self.assertIn("凌晨无降水；最大风速西南风 2m/s", self.today, "text around the periods is kept")
        self.assertIn(f'bgcolor="{daily_brief_theme.rain_colour(90)}"', self.edge,
                      "the wettest period's colour is the plain fallback (90% → the deepest blue)")
        self.assertIn(">明日预报</td>", self.today)
        self.assertIn("明天（10-30）有雨，20/14℃，降水概率 60-80%，记得带伞。", self.today)
        self.assertEqual(self.today.count("10-30）有雨"), 1, "the sentence moves, it is not duplicated")

    def test_rain_and_tomorrow_parsers(self) -> None:
        periods, rest = daily_brief_theme.parse_rain_periods("上午 0%／午后 30%／夜间 60-80%，凌晨无降水")
        self.assertEqual(periods, [("上午", "0%", 0), ("午后", "30%", 30), ("夜间", "60-80%", 80)])
        self.assertEqual(rest, "凌晨无降水")
        self.assertEqual(daily_brief_theme.parse_rain_periods("06—12时 70%，12—18时 90%，18—24时 80%")[0][0], ("06—12时", "70%", 70))
        # tenki.jp labels without 时 (briefs of 2026-11-11..15) still make a bar
        periods, rest = daily_brief_theme.parse_rain_periods("06-12 10%／12-18 20%／18-24 0%")
        self.assertEqual(periods, [("06-12时", "10%", 10), ("12-18时", "20%", 20), ("18-24时", "0%", 0)])
        self.assertEqual(rest, "")
        self.assertIsNone(daily_brief_theme.parse_rain_periods("10-20%／30-40%"), "a percent range is not a period")
        self.assertIsNone(daily_brief_theme.parse_rain_periods("0%"), "a single value stays text")
        self.assertIsNone(daily_brief_theme.parse_rain_periods("白天各时段无降水；夜间后期转小雨"))
        # free-form wording is left alone instead of being cut into wrong labels
        self.assertIsNone(daily_brief_theme.parse_rain_periods("06–12 时基本无雨，12–18 时 10%，18–24 时 10%"))
        self.assertIsNone(daily_brief_theme.parse_rain_periods("白天 06-12时 与 12-18时 各 20%，晚间 18-24时 0%"))
        periods, rest = daily_brief_theme.parse_rain_periods("上午 10%、午后 0%、傍晚 18-24时 30%；明日凌晨起转雨")
        self.assertEqual([p[0] for p in periods], ["上午", "午后"])
        self.assertEqual(rest, "傍晚 18-24时 30%；明日凌晨起转雨", "the rest is kept verbatim")
        advice, tomorrow = daily_brief_theme.split_tomorrow("基本不用带伞。明天（10-30）有雨，记得带伞。")
        self.assertEqual((advice, tomorrow), ("基本不用带伞。", "明天（10-30）有雨，记得带伞。"))
        self.assertEqual(daily_brief_theme.split_tomorrow("全天带伞。"), ("全天带伞。", None))

    def test_weather_source_footer(self) -> None:
        self.assertRegex(self.today, r"数据来源</span>&nbsp;&nbsp;<a class=\"db-link\" href=\"https://tenki\.jp/[^\"]*\"[^>]*>tenki\.jp 八尾市</a></td>")
        self.assertNotIn("Open-Meteo", self.today, "no environment lines, no Open-Meteo credit")
        self.assertNotIn(">天气详情</td>", self.today, "the text after the rain periods is no labelled row")
        self.assertRegex(self.today, r'class="db-rainbar".*?</table></td></tr></table><div class="db-muted"[^>]*>凌晨无降水；最大风速西南风 2m/s</div>',
                         "it is a caption right under the rain bar")
        self.assertIn(">降水概率</div>", self.today, "the rain bar is full width under a small heading")
        self.assertNotIn("border:1px solid #ecdfc7", self.today, "the weather panel has no outline")
        self.assertNotIn(">数据来源</div>", self.today, "the source is a quiet footer, not a labelled block")

    def test_cover_and_palettes(self) -> None:
        md_text = (FIXTURES / "2026-10-29-single-region.md").read_text(encoding="utf-8")
        cover = {"src": "cid:daily-brief-cover", "title": "展翅高飞的时节", "credit": "沙丘鹤 (© 摄影师)"}
        page = daily_brief_theme.render_daily_brief(md_text, render_email.markdown_to_html, cover=cover)
        self.assertIn('<img class="db-cover" src="cid:daily-brief-cover"', page)
        self.assertIn("展翅高飞的时节 ｜ 沙丘鹤 (© 摄影师)", page)
        self.assertNotIn('class="db-bar"', page, "the cover replaces the top accent bar")
        self.assertNotIn("<img", self.today, "no cover, no image")
        self.assertIn("color:#9a6212;", self.today, "amber accent by default")
        for name, accent in (("teal", "#2f6f62"), ("indigo", "#3b5b9a"), ("unknown", "#9a6212")):
            page = daily_brief_theme.render_daily_brief(md_text, render_email.markdown_to_html, palette=name)
            self.assertIn(f"color:{accent};", page, name)
        daily_brief_theme.use_palette(daily_brief_theme.DEFAULT_PALETTE)

    EXTRAS = (
        "- 日出日落：06:14 / 17:07\n- 月相：🌖 亏凸月 · 90%\n- 空气质量：良好 · 美标 AQI 33（白天预测最高）\n"
        "- 紫外线：中等 · 5\n- 湿度：44–88%\n"
        "- 环境数据来源：Open-Meteo 模型预报（空气质量、紫外线、湿度）；空气质量为 Copernicus CAMS 模型预报的美标 AQI，非监测站实测\n"
    )

    def page_with(self, extras: str) -> str:
        """The 2026-10-29 brief with extras lines after the region's source line, as the script writes them."""
        md_text = (FIXTURES / "2026-10-29-single-region.md").read_text(encoding="utf-8")
        source_line = next(line for line in md_text.splitlines() if line.startswith("- 来源：[tenki.jp 八尾市]"))
        return render(md_text.replace(source_line, source_line + "\n" + extras.rstrip("\n")))

    @staticmethod
    def tiles(page: str) -> list:
        """(label, big text, small text) of every tile in the 日照与环境 grid."""
        cells = re.findall(r'<td width="49%" valign="top" class="db-card"[^>]*>(.*?)</td>', page, re.S)
        out = []
        for cell in cells:
            divs = [re.sub(r"<[^>]+>", "", d) for d in re.findall(r"<div[^>]*>(.*?)</div>", cell, re.S)]
            out.append(tuple(divs[:3]) if len(divs) >= 3 else tuple(divs + [""] * (3 - len(divs))))
        return out

    WEEKDAY_COLUMNS = """## 🎡 本周末活动

11/21–11/23 · 提前看好，需要预约的早点订。

- 连休：11/21（六）–11/23（一）共 3 天 · 11/23 勤劳感谢日
- 周末天气：tenki.jp 预报｜[tenki.jp 近畿 2周天气](https://tenki.jp/week/6/)
- 天气·八尾：11/21（六）🌤️ 晴时有云 4–13℃ 降水 40%｜11/22（日）🌧️ 雨 3–11℃ 降水 70%
- 天气·大阪：11/21（六）🌤️ 晴时有云 7–13℃ 降水 40%｜11/22（日）☀️ 晴 5–13℃ 降水 10%
- 天气·坏行：这一行格式不对

1. **テスト秋まつり**（测试秋日祭）— 11/22（日）10:00–16:00 · 大阪市北区 · 测试公园。地方美食摊位集中的秋日市集。[活动页](https://www.walkerplus.com/event/ar0727e000001/)
   - 天气：大阪市北区｜11/22（日）☀️ 晴 5–13℃ 降水 10%｜[tenki.jp 大阪市北区](https://tenki.jp/forecast/6/30/6200/27127/10days.html)
2. **テスト灯り展**（测试灯光展）— 11/21（六）–11/23（一）· 箕面市 · 测试寺。夜间特别点灯。需预约：网上预约，11/20 截止。[活动页](https://www.walkerplus.com/event/ar0727e000002/)
   - 天气：箕面市｜11/21（六）🌤️ 晴时有云 3–13℃ 降水 40%｜11/22（日）🌧️ 雨 2–11℃ 降水 70%｜[tenki.jp 箕面市](https://tenki.jp/forecast/6/30/6200/27220/10days.html)
3. **テスト展覧会**（测试展览）— 11/1（日）–12/6（日）9:00–17:00 · 某地 · 测试馆。长期展览。[活动页](https://www.walkerplus.com/event/ar0727e000003/)

更多：[Walkerplus 大阪府本周末](https://www.walkerplus.com/event_list/weekend/ar0727/)

## 🎵 本周日本流行

[Billboard JAPAN Hot 100](https://www.billboard-japan.com/charts/detail?a=hot100) · 11/11 公布

1. **テスト曲A** · 歌手A · [MV](https://www.youtube.com/watch?v=aaaa)
2. **テスト曲B** · 歌手B
3. **テスト曲C** · 歌手C

## 🔎 本周搜索热点

Google 日本过去 7 天搜索量上升最多的话题里挑了三个：

1. **话题甲** — 甲的说明。[NHK](https://www3.nhk.or.jp/news/a)
2. **话题乙** — 乙的说明。[共同社](https://www.kyodo.co.jp/b)
3. **话题丙** — 丙的说明。[朝日新闻](https://www.asahi.com/c)

数据：[Google Trends 日本 · 过去 7 天](https://trends.google.com/trending?geo=JP&hl=ja&hours=168)

"""

    def test_weekday_columns(self) -> None:
        md_text = (FIXTURES / "2026-10-29-single-region.md").read_text(encoding="utf-8")
        i = md_text.index("## 💬")
        page = render(md_text[:i] + self.WEEKDAY_COLUMNS + md_text[i:])
        text = visible_text(page)
        for kicker in ("THIS WEEKEND", "ON REPEAT", "WHAT PEOPLE SEARCHED"):
            self.assertIn(kicker, page)
        self.assertLess(text.index("今日值得读"), text.index("本周末活动"))
        self.assertLess(text.index("本周搜索热点"), text.index("今日寄语"))
        # events: one card each, facts split out, booking pill, detail button, footer link
        self.assertEqual(page.count("活动详情 →"), 3)
        self.assertIn(">时间</td>", page)
        self.assertIn("11/22（日）10:00–16:00", text)
        self.assertIn(">地点</td>", page)
        self.assertIn("大阪市北区 · 测试公园", text)
        self.assertIn("需预约  网上预约，11/20 截止", text)
        card = page.split("测试灯光展", 1)[1].split("活动详情 →", 1)[0]
        self.assertLess(card.index("需预约"), card.index(">时间</td>"), "the reminder sits between the name and the time")
        self.assertEqual(len(re.findall(r'class="db-evside db-evbtn db-rule"[^>]*><table[^>]*><tr><td class="db-btn"[^>]*><a[^>]*>活动详情 →</a>', page)), 3,
                         "every card has the detail button in the bottom cell of the right column")
        self.assertEqual(page.count('rowspan="2"'), 3, "the text spans both rows on the left")
        self.assertEqual(text.count("需预约"), 1, "only the second event needs booking")
        # weekend weather (lines written by the skill's finalize)
        self.assertIn("连休  11/21（六）–11/23（一）共 3 天 · 11/23 勤劳感谢日", text)
        grid = page.split(">周末天气</td>", 1)[1].split("测试秋日祭", 1)[0]
        self.assertIn('href="https://tenki.jp/week/6/"', grid)
        self.assertIn("tenki.jp 近畿 2周天气 →", visible_text("<body>" + grid))
        self.assertIn("周六  11/21", text)
        self.assertIn("周日  11/22", text)
        self.assertLess(grid.index(">八尾</td>"), grid.index(">大阪</td>"), "rows in the configured order")
        self.assertRegex(grid, r'font-weight:700;">70%</span>', "rain from 50% stands out")
        self.assertNotIn("坏行", text, "a row that does not parse is dropped")
        self.assertNotIn("天气·", text)
        self.assertNotIn("周末天气：", text)
        first = page.split("测试秋日祭", 1)[1].split("活动详情 →", 1)[0]
        self.assertIn('href="https://tenki.jp/forecast/6/30/6200/27127/10days.html"', first, "the tile links to the city")
        self.assertRegex(first, r'>22</div>', "big day")
        self.assertIn(">周日</div>", first)
        self.assertIn(">晴</div>", first, "weather text under the temperatures")
        second = page.split("测试灯光展", 1)[1].split("活动详情 →", 1)[0]
        self.assertIn(">21–23</div>", second, "the event's real range")
        self.assertRegex(second, r'>六</td>.*>日</td>', "one row per weekend day")
        self.assertNotIn(">一</td>", second, "only Saturday and Sunday")
        self.assertNotIn("周六–", second)
        third = page.split("测试展览", 1)[1].split("活动详情 →", 1)[0]
        self.assertNotIn("tenki.jp", third, "no weather line, no tile")
        self.assertIn("测试秋日祭", text)
        self.assertIn('href="https://www.walkerplus.com/event_list/weekend/ar0727/"', page)
        self.assertNotIn("1. **", page, "no raw Markdown list")
        # music: ranks, artists, one MV pill
        self.assertEqual(page.count("▶ MV"), 1)
        self.assertRegex(page, r'font-size:26px[^>]*>1</td>')
        self.assertIn("歌手B", text)
        self.assertNotIn("· ·", text)
        # trends: topic, why, source link, data footer
        self.assertRegex(page, r'href="https://www3\.nhk\.or\.jp/news/a"[^>]*font-weight:600[^>]*>NHK</a>', "the source is a bold name")
        columns = page.split("THIS WEEKEND", 1)[1].split("A NOTE FOR TODAY", 1)[0]
        self.assertNotIn("text-decoration:underline", columns, "links read as bold names, not underlined link text")
        self.assertIn("数据来源</span>", columns)
        self.assertIn("更多</span>", columns)
        self.assertIn(">Billboard JAPAN Hot 100</a>", columns, "the chart name is a bold link")
        self.assertNotIn("↗", columns, "no arrows")
        self.assertIn("丙的说明。", text)
        self.assertIn("Google Trends 日本 · 过去 7 天", text)
        # an unexpected format still shows its text
        odd = render(md_text[:i] + "## 🎵 本周日本流行\n\n这周榜单暂缺。\n\n" + md_text[i:])
        self.assertIn("这周榜单暂缺。", visible_text(odd))

    def test_events_edge_cases(self) -> None:
        md_text = (FIXTURES / "2026-10-29-single-region.md").read_text(encoding="utf-8")
        i = md_text.index("## 💬")
        section = """## 🎡 本周末活动

1/2–1/3 · 新年第一个周末。

1. **新春の灯り**（新春灯光）— 12/28（日）–1/5（一）17:00–21:00 · 箕面市 · 某寺。年末年初点灯。无需预约，自由入场。[活动页](https://www.walkerplus.com/event/x/)
   - 天气：箕面市｜1/2（六）☀️ 晴 1–9℃ 降水 10%｜1/3（日）☀️ 晴 0–8℃ 降水 0%｜[tenki.jp 箕面市](https://tenki.jp/forecast/6/30/6200/27220/10days.html)
2. **初売り市**（新年市集）— 1/2（六）–1/3（日）10:00 · 大阪市北区 · 某街。说明。需预约：网上预约。[活动页](https://www.walkerplus.com/event/y/)
   - 天气：大阪市北区｜1/2（六）☀️ 晴 2–10℃ 降水 10%｜1/3（日）☀️ 晴 1–9℃ 降水 0%｜[tenki.jp 大阪市北区](https://tenki.jp/forecast/6/30/6200/27127/10days.html)
3. **冬の展示**（冬季展览）— ～1/3（周日・祝，各馆时间不同）· 京都市上京区 · 某馆。说明。[活动页](https://www.walkerplus.com/event/z/)
   - 天气：京都市上京区｜1/2（六）☀️ 晴 1–8℃ 降水 10%｜1/3（日）☀️ 晴 0–7℃ 降水 0%｜[tenki.jp 京都市上京区](https://tenki.jp/forecast/6/29/6110/26102/10days.html)
4. **新年マルシェ**（新年市集二）— 1/2（周六・休）–1/3（日）10:00 · 大阪市北区 · 某广场。说明。[活动页](https://www.walkerplus.com/event/w/)
   - 天气：大阪市北区｜1/2（六）☀️ 晴 2–10℃ 降水 10%｜1/3（日）☀️ 晴 1–9℃ 降水 0%｜[tenki.jp 大阪市北区](https://tenki.jp/forecast/6/30/6200/27127/10days.html)

"""
        page = render(md_text[:i] + section + md_text[i:])
        text = visible_text(page)
        first = page.split("新春灯光", 1)[1].split("活动详情 →", 1)[0]
        self.assertNotIn(">需预约<", first, "「无需预约」 is not a booking reminder")
        self.assertIn("无需预约，自由入场。", visible_text("<body>" + first), "the sentence stays in the text")
        self.assertIn(">开放中</div>", first, "started in December, before the January weekend")
        self.assertIn(">至 1/5</div>", first)
        second = page.split("新年市集", 1)[1].split("活动详情 →", 1)[0]
        self.assertIn("需预约", second)
        self.assertIn(">2–3</div>", second)
        third = page.split("冬季展览", 1)[1].split("活动详情 →", 1)[0]
        self.assertIn(">开放中</div>", third, "「～1/3」 is running already")
        self.assertIn(">至 1/3</div>", third)
        fourth = page.split("新年市集二", 1)[1].split("活动详情 →", 1)[0]
        self.assertIn(">2–3</div>", fourth, "a longer weekday part 「（周六・休）」 still reads as a range")
        # The event's line lacks 1/2 (no forecast), but the table starts on 1/2: it opens on
        # the weekend, so not 「开放中」.
        table = "- 周末天气：tenki.jp 预报｜[tenki.jp 近畿 2周天气](https://tenki.jp/week/6/)\n- 天气·大阪：1/2（六）☀️ 晴 2–10℃ 降水 10%｜1/3（日）☀️ 晴 1–9℃ 降水 0%\n\n"
        gap = section.replace("1/2–1/3 · 新年第一个周末。\n\n", "1/2–1/3 · 新年第一个周末。\n\n" + table).replace(
            "   - 天气：大阪市北区｜1/2（六）☀️ 晴 2–10℃ 降水 10%｜1/3（日）☀️ 晴 1–9℃ 降水 0%｜[tenki.jp 大阪市北区](https://tenki.jp/forecast/6/30/6200/27127/10days.html)\n\n",
            "   - 天气：大阪市北区｜1/3（日）☀️ 晴 1–9℃ 降水 0%｜[tenki.jp 大阪市北区](https://tenki.jp/forecast/6/30/6200/27127/10days.html)\n\n")
        self.assertNotEqual(gap, section)
        fourth = render(md_text[:i] + gap + md_text[i:]).split("新年市集二", 1)[1].split("活动详情 →", 1)[0]
        self.assertNotIn(">开放中</div>", fourth, "opens on the table's first day though its own line starts on 1/3")
        self.assertIn(">2–3</div>", fourth)
        listed = render(md_text[:i] + section.replace("1/2（周六・休）–1/3（日）", "1/2（六）・3（日）") + md_text[i:])
        fourth = listed.split("新年市集二", 1)[1].split("活动详情 →", 1)[0]
        self.assertIn(">2·3</div>", fourth, "listed days show both days")
        self.assertEqual(text.count("需预约  "), 1)

    def test_season_panel(self) -> None:
        def season_tiles(page: str) -> list:
            panel = page.split(">本周时令</td>", 1)[1].split("今日建议", 1)[0]
            cells = re.findall(r'<td (?:width="49%" |colspan="3" )valign="top" class="db-card"[^>]*>(.*?)</td>', panel, re.S)
            return [(re.sub(r"<[^>]+>|&nbsp;", "", c.split("</div>")[0]), "colspan" in m)
                    for c, m in zip(cells, re.findall(r'<td ((?:width="49%" |colspan="3" ))valign="top" class="db-card"', panel))]

        four = "- 时令：立冬 → 小雪 11/22 · 11/16–11/22｜蔬菜：莲藕、红薯｜水果：柿子｜海鲜：牡蛎｜观赏：红叶、银杏转黄\n"
        page = self.page_with(self.EXTRAS + four)
        self.assertLess(page.index("日照与环境"), page.index(">本周时令<"), "after 日照与环境")
        self.assertLess(page.index(">本周时令<"), page.index("今日建议"), "before 今日建议")
        self.assertIn("立冬 → 小雪 11/22</span>&nbsp;&nbsp;11/16–11/22", page, "term and week in the heading")
        self.assertEqual(season_tiles(page), [("🥬蔬菜", False), ("🍊水果", False), ("🐟海鲜", False), ("🍁观赏", False)], "2×2")
        self.assertNotIn(">时令</td>", page, "not repeated as a plain row")

        three = "- 时令：启蛰 · 3/16–3/22｜蔬菜：油菜花｜水果：草莓｜海鲜：梭子蟹\n"
        self.assertEqual(season_tiles(self.page_with(three)), [("🥬蔬菜", True), ("🍊水果", False), ("🐟海鲜", False)],
                         "odd: the first spans the row when there is no 观赏/风物")
        five = "- 时令：1/3–1/9｜蔬菜：萝卜｜水果：草莓｜海鲜：牡蛎｜观赏：梅花｜风物：十日戎\n"
        page = self.page_with(five)
        self.assertEqual(season_tiles(page)[0], ("🍁观赏", True), "观赏 spans the row")
        self.assertEqual(len(season_tiles(page)), 5)
        self.assertNotIn("&nbsp;&nbsp;1/3–1/9", page.split(">本周时令</td>", 1)[1].split("</tr>")[0].replace("</span>", ""),
                         "no term without a table: the week only")
        self.assertNotIn("本周时令", self.page_with(self.EXTRAS), "no line, no panel")

    def test_sky_panel(self) -> None:
        page = self.page_with(self.EXTRAS)
        self.assertIn(">日照与环境</div>", page)
        self.assertLess(page.index("日照与环境"), page.index("今日建议"), "the panel sits above 今日建议")
        self.assertRegex(page, r"日出 <b>06:14</b>.*白昼 10 小时 53 分.*日落 <b>17:07</b>")
        self.assertIn('class="db-sky-day" width="45.3%"', page, "daylight segment spans 653 of 1440 minutes")
        self.assertEqual(self.tiles(page)[:4], [("月相", "🌖 亏凸月", "亮面 90%"), ("湿度", "44–88%", "白天范围"),
                                                ("空气质量", "良好", "AQI 33"), ("紫外线", "中等", "指数 5")])
        self.assertIn("background:#5cb85c;", page, "良好 lights the first (green) AQI segment")
        self.assertIn("background:#e0bf3a;", page, "中等 lights the second (yellow) UV segment")
        self.assertNotIn("环境数据来源", page, "the Markdown source line is not shown as a row")
        for wording in ("白天预测最高", "预测", "模型", "非监测站", "美标"):
            self.assertNotIn(wording, visible_text(page).split("日照与环境")[1].split("今日要闻")[0], f"no '{wording}' in the card")
        self.assertNotIn(">日出日落</td>", page, "extras are not repeated as plain rows")
        # the panel follows the palette; sun yellow, humidity blue and the AQI/UV scales do not
        md_text = (FIXTURES / "2026-10-29-single-region.md").read_text(encoding="utf-8").replace(
            "- 来源：[tenki.jp 八尾市]", self.EXTRAS + "- 来源：[tenki.jp 八尾市]")
        for name, panel in (("amber", "#fbf6ec"), ("teal", "#f6faf8"), ("indigo", "#f7f8fc")):
            themed = daily_brief_theme.render_daily_brief(md_text, render_email.markdown_to_html, palette=name)
            self.assertIn(f'class="db-sky" style="background:{panel};', themed, name)
            self.assertIn("background:#f2c46a;", themed, f"{name}: daylight stays sun yellow")
        daily_brief_theme.use_palette(daily_brief_theme.DEFAULT_PALETTE)

    STATION_EXTRAS = (
        "- 日出日落：06:14 / 17:07\n- 月相：🌖 亏凸月 · 90%\n"
        "- 空气质量：良好 · 今日日均 PM2.5 预计约 7 µg/m³（美标 AQI 41）· 八尾站截至 6 时近 6 小时实测\n"
        "- 紫外线：中等 · 最高 4（11–14 时需防晒）\n- 湿度：44–88%\n- 黄砂：今天少量，明天较多（tenki.jp 黄砂预报）\n"
        "- 环境数据来源：空气质量按环境省そらまめ君 八尾站 PM2.5 实测推算；Open-Meteo 模型预报（紫外线、湿度）\n"
    )

    def with_condition(self, text: str, rainbow: str = "") -> str:
        md_text = (FIXTURES / "2026-10-29-single-region.md").read_text(encoding="utf-8")
        line = next(l for l in md_text.splitlines() if l.startswith("- 天气："))
        md_text = md_text.replace(line, f"- 天气：{text}")
        if rainbow:
            source_line = next(l for l in md_text.splitlines() if l.startswith("- 来源：[tenki.jp 八尾市]"))
            md_text = md_text.replace(source_line, source_line + f"\n- 彩虹：{rainbow}")
        return render(md_text)

    def test_headline_icon_and_colour_by_weather(self) -> None:
        style = daily_brief_theme.weather_style
        cases = {
            "晴": ("☀️", "sun"), "晴时多云": ("⛅", "partly"), "多云": ("⛅", "grey"), "阴": ("☁️", "grey"),
            "曇り": ("☁️", "grey"), "间歇性降雨，天色偏阴": ("🌧️", "rain"), "晴转雨": ("🌦️", "rain"),
            "雷阵雨转多云": ("⛈️", "thunder"), "雨转晴": ("🌦️", "rain"), "晴间阵雨，云多": ("🌦️", "rain"),
            "太阳雨": ("🌧️", "rain"),  # the wording never picks the rainbow; the 彩虹 line does
            "雨夹雪": ("❄️", "snow"), "暴风雨（台风6号接近）": ("🌀", "wind"), "晴，酷暑": ("🔥", "heat"),
            "寒潮，最低 -3℃": ("🥶", "cold"), "雾霾": ("🌫️", "grey"), "天气不明": ("🌤️", None),
            # notes in brackets and negations do not pick the colour
            "多云（台风「科罗旺」东移减弱远离）": ("⛅", "grey"), "晴，全天基本无雨": ("☀️", "sun"),
            "多云，全天无晴": ("⛅", "grey"), "中雨转中到大雨（受台风\"沙德尔\"残余环流影响）": ("🌧️", "rain"),
        }
        for text, want in cases.items():
            self.assertEqual(style(text), want, text)
        page = self.with_condition("晴转雨")
        self.assertRegex(page, r'>🌦️</td><td[^>]*font-size:23px[^>]*><span class="db-wx-rain" style="color:#2f6496;">晴转雨</span>')
        self.assertIn(".db-wx-rain{color:#8fbbe3!important;}", page, "each colour has a lighter dark-mode twin")
        # rainbow: only with the brief's 彩虹 line; one colour per character, punctuation stays ink
        page = self.with_condition("雨转晴，午后放晴")
        self.assertNotIn("🌈", page, "no 彩虹 line, no rainbow")
        page = self.with_condition("雨转晴，午后放晴", "16–17 时阵雨间有阳光，东北方天空可能见到彩虹")
        self.assertRegex(page, r'>🌈</td><td[^>]*font-size:23px')
        self.assertRegex(page, r'class="db-rainbow"[^>]*>.*?>🌈</td><td[^>]*>16–17 时阵雨间有阳光，东北方天空可能见到彩虹</td>', "the hint is spelled out under the rain bar, 彩虹 said once")
        self.assertIn(">Open-Meteo</a>", page.split(">数据来源</span>", 1)[1].split("</td>", 1)[0], "the hint is credited to Open-Meteo")
        self.assertIn(".db-rainbow{background:#1e2534!important;", page, "a dark-mode version")
        head = page.split('font-size:23px', 1)[1].split("</td>", 1)[0]
        self.assertIn('<span class="db-rb0" style="color:#c43a4d;">雨</span>', head)
        self.assertIn('<span class="db-rb6" style="color:#8e4fb5;">晴</span>', head, "the last character gets the last colour")
        self.assertIn(".db-rb2{color:#d9a700!important;}", page, "each rainbow colour has a dark-mode twin")
        self.assertIn('class="db-ink" style="color:#1f1d1a;">，</span>', head)

    def test_unconfirmed_alert_is_a_quiet_block(self) -> None:
        md_text = (FIXTURES / "2026-10-29-single-region.md").read_text(encoding="utf-8")
        line = next(l for l in md_text.splitlines() if l.startswith("- 预警"))
        page = render(md_text.replace(line, "- 预警/注意报：未能确认（气象厅页面读取失败）"))
        self.assertRegex(page, r'class="db-unsure"[^>]*>.*?>？</td>.*?>未能确认（气象厅页面读取失败）</td>')
        self.assertNotIn('class="db-warn"', page, "not shown in the alert colour")

    def test_full_moon_card(self) -> None:
        moon = lambda line: self.page_with(self.EXTRAS.replace("🌖 亏凸月 · 90%", line))
        page = moon("🌕 满月 · 99%")
        self.assertIn(">今晚满月</div>", page)
        self.assertIn(">亮面 99%</div>", page)
        self.assertIn('bgcolor="#1b2745"', page, "plain navy where gradients are not drawn")
        self.assertNotIn("<img", page, "pure HTML: no image, nothing turns into an attachment")
        self.assertNotIn(">月相</div><div class=\"db-ink\"", page, "the ordinary moon tile is replaced")
        self.assertEqual(moon("🌕 满月 · 99%"), page, "the same date always draws the same sky")
        sky = daily_brief_theme.css_starfield(20261124)
        self.assertLess(len(sky.encode()), 11 * 1024, "about 9 KB")
        self.assertGreater(sky.count("radial-gradient"), 120)
        self.assertNotEqual(sky, daily_brief_theme.css_starfield(20261224), "another full moon, another sky")
        for line in ("🌕 满月 · 97%", "🌔 盈凸月 · 90%"):
            self.assertNotIn("今晚满月", moon(line), f"{line}: ordinary tile")

    def test_station_air_uv_window_and_yellow_sand(self) -> None:
        page = self.page_with(self.STATION_EXTRAS)
        tiles = dict((t[0], t[1:]) for t in self.tiles(page))
        self.assertEqual(tiles["空气质量 · PM2.5"], ("良好", "今日日均 AQI 预计 41"),
                         "station estimate: the label names PM2.5, the sub-line says it is today's 24-hour mean")
        self.assertNotIn("空气质量", tiles, "no second air tile")
        band = self.page_with(self.STATION_EXTRAS.replace("良好 · 今日日均 PM2.5 预计约 7 µg/m³（美标 AQI 41）",
                                                            "良好～中等 · 今日日均 PM2.5 预计约 9 µg/m³（接近美标 AQI 50）"))
        self.assertEqual(dict((t[0], t[1:]) for t in self.tiles(band))["空气质量 · PM2.5"], ("良好～中等", "今日日均 AQI 预计 50 上下"))
        self.assertIn('class="db-lv1"', band, "the boundary grade takes the 中等 colour")
        daytime = self.page_with(self.STATION_EXTRAS.replace("良好 · 今日日均 PM2.5 预计约 7 µg/m³（美标 AQI 41）",
                                                               "良好 · 今日白天预计 PM2.5 约 7 µg/m³（美标 AQI 41）"))
        self.assertEqual(dict((t[0], t[1:]) for t in self.tiles(daytime))["空气质量 · PM2.5"], ("良好", "今日白天预计 AQI 41"),
                         "schema 6 briefs (daytime estimate) keep their own wording")
        older = self.page_with(self.STATION_EXTRAS.replace("良好 · 今日日均 PM2.5 预计约 7 µg/m³（美标 AQI 41）· 八尾站截至 6 时近 6 小时实测",
                                                             "良好 · 美标 AQI 47 · 过去 24 小时 PM2.5 5–11 µg/m³（八尾站实测，截至 7 时）"))
        self.assertEqual(dict((t[0], t[1:]) for t in self.tiles(older))["空气质量"], ("良好", "AQI 47 · PM2.5 5–11"), "older briefs still render")
        self.assertEqual(tiles["紫外线"], ("中等", "指数 4 · 11–14 时防晒"), "UV peak and its strong hours")
        self.assertRegex(page, r'class="db-sand"[^>]*>.*?>🏜️</td>.*?>黄砂 · 今天少量，明天较多（tenki\.jp 黄砂预报）</td>', "yellow sand as a sand-tinted block")
        footer = page.split(">数据来源</span>", 1)[1].split("</td>", 1)[0]
        self.assertIn('href="https://soramame.env.go.jp/"', footer, "the station source is credited")
        self.assertIn(">Open-Meteo</a>", footer)
        self.assertIn(">Copernicus CAMS</a>", footer, "the UV index still comes from CAMS")
        # measured air alone: no model credits at all
        alone = self.STATION_EXTRAS.replace("中等 · 最高 4（11–14 时需防晒）", "暂不可用").replace("44–88%", "暂不可用")
        footer = self.page_with(alone).split(">数据来源</span>", 1)[1].split("</td>", 1)[0]
        self.assertNotIn("Open-Meteo", footer)
        self.assertNotIn("Copernicus", footer)
        self.assertIn("そらまめ君", footer)
        # a UV line without strong hours, and no yellow-sand line
        page = self.page_with(self.STATION_EXTRAS.replace("中等 · 最高 4（11–14 时需防晒）", "低 · 最高 2")
                              .replace("- 黄砂：今天少量，明天较多（tenki.jp 黄砂预报）\n", ""))
        self.assertEqual(dict((t[0], t[1:]) for t in self.tiles(page))["紫外线"], ("低", "指数 2"))
        self.assertNotIn('class="db-sand"', page)

    def test_source_footer_names_only_the_sources_used(self) -> None:
        tenki = '<a class="db-link" href="https://tenki.jp/forecast/6/30/6200/27212/"'
        page = self.page_with(self.EXTRAS)
        footer = page.split(">数据来源</span>", 1)[1].split("</td>", 1)[0]
        self.assertRegex(footer, r'tenki\.jp 八尾市</a>&nbsp;&nbsp;·&nbsp;&nbsp;<a class="db-link" href="https://open-meteo\.com/"[^>]*>Open-Meteo</a>'
                                 r'&nbsp;&nbsp;·&nbsp;&nbsp;<a class="db-link" href="https://atmosphere\.copernicus\.eu/"[^>]*>Copernicus CAMS</a>$')
        self.assertIn(tenki, footer)
        self.assertNotIn("↗", footer)
        def footer_of(extras: str) -> str:
            return self.page_with(extras).split(">数据来源</span>", 1)[1].split("</td>", 1)[0]
        # the UV index also comes from the CAMS-based air-quality API
        footer = footer_of(self.EXTRAS.replace("良好 · 美标 AQI 33（白天预测最高）", "暂不可用"))
        self.assertIn(">Open-Meteo</a>", footer)
        self.assertIn(">Copernicus CAMS</a>", footer, "UV alone still credits CAMS")
        # air alone credits CAMS too
        footer = footer_of(self.EXTRAS.replace("中等 · 5", "暂不可用").replace("44–88%", "暂不可用"))
        self.assertIn(">Open-Meteo</a>", footer)
        self.assertIn(">Copernicus CAMS</a>", footer, "air alone credits CAMS")
        # humidity alone: Open-Meteo only
        footer = footer_of(self.EXTRAS.replace("良好 · 美标 AQI 33（白天预测最高）", "暂不可用").replace("中等 · 5", "今日暂无数据"))
        self.assertIn(">Open-Meteo</a>", footer)
        self.assertNotIn("Copernicus", footer, "humidity comes from the weather forecast API, not CAMS")
        # no environment value at all: no Open-Meteo, no CAMS
        page = self.page_with("- 日出日落：06:14 / 17:07\n- 月相：🌖 亏凸月 · 90%\n- 空气质量：暂不可用\n- 紫外线：暂不可用\n- 湿度：暂不可用\n")
        self.assertNotIn("Open-Meteo", page)
        self.assertNotIn("Copernicus", page)

    def test_air_and_uv_tiles_share_one_design(self) -> None:
        air = [("良好", 42, "良好", "#5cb85c", 0), ("中等", 82, "中等", "#e0bf3a", 1),
               ("对敏感人群不健康", 138, "敏感人群注意", "#ee8e3a", 2), ("不健康", 168, "不健康", "#e0533f", 3),
               ("非常不健康", 245, "非常不健康", "#9b4f9c", 4), ("危险", 512, "危险", "#7a2f3b", 5)]
        for grade, value, shown, bar, level in air:
            with self.subTest(air=grade):
                page = self.page_with(f"- 空气质量：{grade} · 美标 AQI {value}（白天预测最高）\n")
                self.assertIn(("空气质量", shown, f"AQI {value}"), self.tiles(page))
                text, _ = daily_brief_theme.LEVEL_TEXT[level]
                self.assertRegex(page, f'class="db-lv{level}" style="[^"]*color:{text};[^"]*">{shown}</div>')
                self.assertIn(f"background:{bar};", page, "the matching segment is lit")
                self.assertNotIn("数据不全", page)
        self.assertNotIn("敏感不健康", self.page_with("- 空气质量：对敏感人群不健康 · 美标 AQI 138（白天预测最高）\n"))
        for grade, value, bar, level in (("低", 2, "#5cb85c", 0), ("中等", 4, "#e0bf3a", 1), ("高", 7, "#ee8e3a", 2),
                                         ("很高", 9, "#e0533f", 3), ("极高", 11, "#9b4f9c", 4)):
            with self.subTest(uv=grade):
                page = self.page_with(f"- 紫外线：{grade} · {value}\n")
                self.assertIn(("紫外线", grade, f"指数 {value}"), self.tiles(page))
                self.assertRegex(page, f'class="db-lv{level}" style="[^"]*">{grade}</div>')
                self.assertIn(f"background:{bar};", page)

    def test_level_colours_read_in_both_modes(self) -> None:
        def contrast(a: str, b: str) -> float:
            def lum(h: str) -> float:
                c = [int(h[i:i + 2], 16) / 255 for i in (1, 3, 5)]
                c = [x / 12.92 if x <= 0.03928 else ((x + 0.055) / 1.055) ** 2.4 for x in c]
                return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]
            hi, lo = sorted((lum(a), lum(b)), reverse=True)
            return (hi + 0.05) / (lo + 0.05)
        page = self.page_with(self.EXTRAS)
        for i, (light, dark) in enumerate(daily_brief_theme.LEVEL_TEXT):
            self.assertGreaterEqual(contrast(light, daily_brief_theme.C["card"]), 4.5, f"level {i} on paper")
            self.assertGreaterEqual(contrast(dark, daily_brief_theme.DARK["card"]), 4.5, f"level {i} in dark mode")
            self.assertIn(f".db-lv{i}{{color:{dark}!important;}}", page, "dark mode lightens the grade word")

    def test_partial_air_day_is_flagged(self) -> None:
        page = self.page_with("- 空气质量：对敏感人群不健康 · 美标 AQI 138（预测仅覆盖白天 13/16 小时，为已覆盖时段最高值）\n")
        self.assertIn(("空气质量", "敏感人群注意", "AQI 138 · 数据不全"), self.tiles(page))
        self.assertNotIn('class="db-warn"', page, "no extra badge: the note sits in the small grey line")
        self.assertIn("background:#ee8e3a;", page)
        self.assertNotIn("13/16", visible_text(page), "the coverage stays in the Markdown")

    def test_missing_items_keep_their_tile(self) -> None:
        cases = [
            ("空气质量", "数据不足（白天仅 8/16 小时有预测）", "数据不足"),
            ("空气质量", "今日暂无数据", "今日暂无数据"),
            ("空气质量", "暂不可用", "暂不可用"),
            ("紫外线", "今日暂无数据", "今日暂无数据"),
            ("紫外线", "暂不可用", "暂不可用"),
            ("湿度", "今日暂无数据", "今日暂无数据"),
            ("湿度", "暂不可用", "暂不可用"),
        ]
        for label, line, shown in cases:
            with self.subTest(label=label, line=line):
                extras = self.EXTRAS.replace({"空气质量": "良好 · 美标 AQI 33（白天预测最高）", "紫外线": "中等 · 5", "湿度": "44–88%"}[label], line)
                page = self.page_with(extras)
                tiles = self.tiles(page)
                self.assertEqual(len(tiles), 4, "the other tiles stay")
                self.assertIn((label, shown, ""), tiles)
                cell = next(c for c in re.findall(r'class="db-card"[^>]*>(.*?)</td>', page, re.S) if f">{label}</div>" in c)
                self.assertNotIn('height="5"', cell, "no scale without a reading")
                self.assertNotRegex(cell, r"AQI \d|指数 \d", "never a number without data")
                if len(shown) >= 6:
                    self.assertIn("font-size:15px", cell, "six characters step down a size for one line at 360px")

    def test_all_environment_data_missing(self) -> None:
        page = self.page_with("- 日出日落：06:14 / 17:07\n- 月相：🌖 亏凸月 · 90%\n- 空气质量：暂不可用\n- 紫外线：今日暂无数据\n- 湿度：暂不可用\n")
        self.assertEqual(self.tiles(page), [("月相", "🌖 亏凸月", "亮面 90%"), ("环境数据", "暂无", "")])
        self.assertIn('class="db-sky-day"', page, "the daylight bar stays")
        self.assertNotIn('height="5"', page.split(">日照与环境</div>", 1)[1].split("今日建议", 1)[0], "no scale bars")

    def test_sky_panel_tolerates_odd_values(self) -> None:
        md_text = (FIXTURES / "2026-10-29-single-region.md").read_text(encoding="utf-8").replace(
            "- 来源：[tenki.jp 八尾市]", "- 日出日落：极昼\n- 空气质量：数据缺失\n- 来源：[tenki.jp 八尾市]")
        page = render(md_text)
        self.assertIn("日出日落 极昼", page)
        self.assertIn(">数据缺失</div>", page)
        self.assertNotIn('class="db-sky-day"', page, "no daylight bar without times")

    def test_plain_no_alert_rows_are_hidden(self) -> None:
        hidden = ["无", "无。", "**无**", "当前无警报·注意报发布", "本地无生效预警", "目前未发布警报或注意报。"]
        shown = [
            "本地无生效预警（上海市当日 26 条生效预警集中在邵阳等市，与本地无关）",  # has a note
            "八尾市目前无警报或注意报发布；明日傍晚起可能有雨",  # second sentence
            "无警报；雷注意报（生效中）",  # an alert hides after the semicolon: must stay visible
            "大雨警报、雷注意报（生效中）", "数据暂无法获取", "补记无法回溯核实当日发布情况",
        ]
        for text in hidden:
            self.assertTrue(daily_brief_theme.is_plain_no_alert(text), text)
        for text in shown:
            self.assertFalse(daily_brief_theme.is_plain_no_alert(text), text)
        self.assertNotIn('class="db-warn"', self.today, "today's 预警 is just 无。")
        self.assertNotIn('class="db-unsure"', self.today)
        self.assertIn('class="db-warn"', self.edge, "an active alert is always shown")
        for text in ("无大雨警报、雷注意报生效中", "无大雨、雷注意报生效中"):
            self.assertFalse(daily_brief_theme.is_plain_no_alert(text), text)
            md_text = (FIXTURES / "2026-10-29-single-region.md").read_text(encoding="utf-8")
            alert_line = next(line for line in md_text.splitlines() if line.startswith("- 预警"))
            page = render(md_text.replace(alert_line, f"- 预警/注意报：{text}"))
            self.assertRegex(page, f'class="db-warn"[^>]*>.*?>⚠</td>.*?>{re.escape(text)}</td>', f"{text}: shown in full in the alert block")

    def test_reading_source_is_a_button(self) -> None:
        self.assertRegex(self.today, r"href=\"https://www\.nngroup\.com/articles/ai-in-ux-survey-26\"[^>]*>阅读原文 · Nielsen Norman Group →</a>")

    def test_generic_link_text_is_not_shown_as_a_source(self) -> None:
        md_text = (
            "# 2026年10月31日（星期六）早间简报\n\n## 📰 今日要闻\n\n"
            "1. **标题一** — 正文一。[来源](https://example.com/a)\n"
            "2. **标题二** — 正文二。[**原文**](https://example.com/b)\n"
            "3. **标题三** — 正文三。[NHK](https://example.com/c)\n"
        )
        page = render(md_text)
        self.assertRegex(page, r'href="https://example\.com/a"[^>]*>阅读原文 →</a>')
        self.assertRegex(page, r'href="https://example\.com/b"[^>]*>阅读原文 →</a>')
        self.assertRegex(page, r'href="https://example\.com/c"[^>]*>阅读原文 · NHK →</a>')
        self.assertNotIn("阅读原文 · 来源", page)
        self.assertIn("正文一。", page)

    def test_weather_regions_and_temperatures(self) -> None:
        for region in ("大阪·八尾", "上海·浦东", "杭州·西兴"):
            self.assertIn(region, self.edge)
        self.assertIn(">22°</span>", self.today)
        self.assertIn("&nbsp;/&nbsp;9°", self.today)
        self.assertIn("暂缺（来源未更新）", self.edge, "unparsed temperature is shown as text")
        self.assertIn("（体感偏冷）", self.edge, "text around the temperature is kept")

    def test_alert_highlight_only_when_something_is_in_effect(self) -> None:
        self.assertEqual(self.edge.count('class="db-warn"'), 1)
        self.assertNotIn('class="db-warn"', self.today)

    def test_alert_judgement_cases(self) -> None:
        quiet = [
            "无", "无。", "无，", "（无）", "**无**", "目前无预警", "本地无预警。", "当前没有生效的预警",
            "暂未发布预警", "大雨警报已解除", "本地及江苏全省均无生效预警", "数据暂无法获取",
            "https://tenki.jp/bousai/warn/6/30/2721200/",
            "本地无生效预警（上海市当日 26 条生效预警集中在邵阳等市，与本地无关）",
            "大阪府目前无气象警报（6月14日14:53已解除此前注意报）。",
            "无发布中的警报、注意报（大阪府全域均为解除状态）",
            "无生效预警。中央气象台今日生效预警集中在山东、贵州等地，均不涉及湖南。",
            "滨江本地无生效预警；中央气象台 9 月 5 日 06 时继续发布台风蓝色预警",
            "无。昨天发布一整天的地质灾害注意报已解除，八尾市目前没有发布中的警报、注意报。",
            "当前可读警报页面显示“发表なし”，未见八尾市特别警报或注意报",
            "无大雨、洪水警报", "无大雨、洪水、暴风警报", "无大雨警报、注意报", "无大雨警报、雷注意报",
        ]
        active = [
            "无大雨警报，但雷注意报生效中", "大雨警报、雷注意报（大阪府八尾市，生效中）。", "暴雨蓝色预警",
            "大雨警报未解除", "干燥预警（大阪府·八尾市，持续中）——空气持续干燥，注意用火安全。",
            # active alerts that the first version missed because a later "均未发布" looked like a negation
            "强风注意报发布中（截至今晨 05:00）。相关河流的泛滥警报和注意报均未发布",
            "雷注意报已发布（昨天上午 10:11 起生效；大雨、洪水等更高级别警报均未发布）。",
            "地质灾害注意报（2 级）发布中——昨天的雷注意报已解除，府内无 3 级以上警报。",
            "八尾市目前生效干燥注意報；紫外线强度强", "大阪府发布土砂灾害警戒；紫外线极强",
            "大阪府——大雨注意报（土砂灾害警戒）生效中。台风7号已于昨晚转为温带低气压",
            # mixed lists joined by 、: the negation covers its own item only
            "无大雨警报、雷注意报生效中", "无大雨、洪水警报、雷注意报生效中",
            "无大雨、雷注意报生效中", "大雨警报已解除、雷注意报发布中",
        ]
        for text in quiet:
            self.assertFalse(daily_brief_theme.is_active_alert(text), text)
        for text in active:
            self.assertTrue(daily_brief_theme.is_active_alert(text), text)

    def test_deep_reading_card_and_disabled_note(self) -> None:
        self.assertIn('class="db-reading db-inner"', self.today)
        self.assertIn("研究机构报告", self.today)
        self.assertIn("今日未启用深度阅读推荐。", self.edge)

    def test_motto_and_preheader(self) -> None:
        self.assertIn('class="db-motto db-inner"', self.edge)
        self.assertIn("祝周六愉快！", self.edge)
        self.assertRegex(self.today, r'<div style="display:none[^>]*>今日要闻：西班牙高铁追尾事故')

    def test_unknown_sections_and_unstructured_markdown_still_render(self) -> None:
        md_text = "# 随便一个标题\n\n开头一段。\n\n## 🔍 自检\n\n- 项目 A\n- 项目 B\n\n## 📰 今日要闻\n\n没有编号的一段话。\n"
        page = render(md_text)
        text = visible_text(page)
        for token in ("随便一个标题", "开头一段", "自检", "项目 A", "项目 B", "没有编号的一段话"):
            self.assertIn(token, text)




class RenderEmailTest(unittest.TestCase):
    """email-theme/render_email.py: the renderer send-if-ready runs before sending."""

    MD = (FIXTURES / "2026-10-29-single-region.md").read_text(encoding="utf-8")
    SCRIPT = THEME_DIR / "render_email.py"

    def run_cli(self, *args: str) -> subprocess.CompletedProcess:
        return subprocess.run([sys.executable, str(self.SCRIPT), *args], capture_output=True, text=True, encoding="utf-8")

    def test_cover_failure_never_blocks(self) -> None:
        import daily_brief_cover

        with mock.patch.object(daily_brief_cover, "_get", side_effect=OSError("offline")):
            self.assertIsNone(daily_brief_cover.fetch_bing_cover())
            self.assertIsNone(render_email.load_cover(False, None))
        with mock.patch.object(daily_brief_cover, "_get", return_value=b"not json"):
            self.assertIsNone(daily_brief_cover.fetch_bing_cover())
        self.assertIsNone(render_email.load_cover(True, None))

    def test_local_cover_file(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            jpg = Path(tmp) / "a.jpg"
            jpg.write_bytes(b"\xff\xd8\xff\xe0fake")
            cover = render_email.load_cover(False, str(jpg))
            self.assertEqual((cover.subtype, cover.title, cover.credit), ("jpeg", "", ""))
            png = Path(tmp) / "b.png"
            png.write_bytes(b"\x89PNG\r\n\x1a\nfake")
            self.assertEqual(render_email.load_cover(False, str(png)).subtype, "png")
            text = Path(tmp) / "c.jpg"
            text.write_text("not an image", encoding="utf-8")
            self.assertIsNone(render_email.load_cover(False, str(text)))
            self.assertIsNone(render_email.load_cover(False, str(Path(tmp) / "missing.jpg")))

    def test_cli_writes_html_and_cover(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            jpg = Path(tmp) / "pic.jpg"
            jpg.write_bytes(b"\xff\xd8\xff\xe0fake")
            out = Path(tmp) / "day" / "email.html"
            r = self.run_cli("--brief", str(FIXTURES / "2026-10-29-single-region.md"), "--out", str(out),
                             "--palette", "teal", "--cover-file", str(jpg), "--cover-out", str(Path(tmp) / "cover"))
            self.assertEqual(r.returncode, 0, r.stderr)
            cover = Path(tmp) / "cover.jpg"
            self.assertIn(f"COVER_FILE={cover}", r.stdout)
            self.assertEqual(cover.read_bytes(), jpg.read_bytes())
            page = out.read_bytes()
            self.assertNotIn(b"\r\n", page, "the HTML is written with \n line ends")
            cover_info = {"src": "cid:daily-brief-cover", "title": "", "credit": ""}
            self.assertEqual(page.decode("utf-8"), render_email.render_html(self.MD, cover_info, "teal"))

    def test_cli_without_cover(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "email.html"
            r = self.run_cli("--brief", str(FIXTURES / "edge-cases.md"), "--out", str(out), "--no-cover",
                             "--cover-out", str(Path(tmp) / "cover"))
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertNotIn("COVER_FILE=", r.stdout)
            self.assertNotIn("cid:", out.read_text(encoding="utf-8"))
            self.assertEqual(list(Path(tmp).glob("cover.*")), [])

    def test_cli_failure_exits_1_and_writes_nothing(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "email.html"
            r = self.run_cli("--brief", str(Path(tmp) / "missing.md"), "--out", str(out), "--no-cover")
            self.assertEqual(r.returncode, 1)
            self.assertIn("[ERROR]", r.stderr)
            self.assertFalse(out.exists())


if __name__ == "__main__":
    unittest.main()
