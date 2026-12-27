# 第三方数据与素材 / Third-party data

本项目的许可（见 [LICENSE](LICENSE)）只覆盖作者自己的代码、文档和素材。以下内容来自第三方，适用各自的条款。

| 文件 | 来源 | 说明 |
|---|---|---|
| `tests/fixtures/weather-sources/jma_r8_270000.json` | [気象庁ホームページ](https://www.jma.go.jp/) | 公开警报数据的测试样本；为测试对调了两个市的代码，不能当作真实警报 |
| `tests/fixtures/weather-sources/open_meteo.json` | [Open-Meteo](https://open-meteo.com/)，CC BY 4.0 | 天气预报的测试样本，坐标已改成示例值 |
| `config/seasonal/*.json` | 每条的 `source` 字段（大阪府、農林水産省、気象庁、国立天文台等） | 根据公开资料整理的时令日期 |
| `config/places/jp-kansai.json` | [tenki.jp](https://tenki.jp/) 的地点名称和页面地址 | 只作地点对照，不含天气内容 |

其余测试页面（tenki.jp、Walkerplus、Billboard JAPAN、Google Trends）是按页面结构手写的最小样本，名称和数值都是虚构的。

运行时抓取的天气、新闻、榜单和封面图片属于各自的来源，不随本仓库分发。使用时请遵守对应网站的条款。
