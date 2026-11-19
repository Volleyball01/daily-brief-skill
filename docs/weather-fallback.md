# Weather fallback（Collector 按需读取）

只在 `prompt/collector-runtime.md` §4 列出的情况下读取：天气脚本失败、地点 `scripted=false`、`missing` 的字段开配置来源页面后仍缺或无法确认、警报为 `unconfirmed` 或 `not_configured`。正常情况（脚本成功、字段齐全、警报 `active` / `none`）不读本文件。

## 什么时候走搜索流程

- 脚本失败（退出码非 0）：所有地点按搜索流程，不重试、不修脚本。
- `scripted=false`：该地点按搜索流程。
- `scripted=true` 但 `missing` 的字段（来源全失败时即全部）开配置的来源页面后仍缺或无法确认：用该地点的 `search_queries` 按搜索流程补这些字段。
- 警报 `not_configured` 按搜索流程查一次；`unconfirmed` 按下面的警报规则人工核实一次（先看 `note`）。

## 搜索流程

按 `weather.locations[]` 逐地点采集：使用条目的 `location` / `display_area`、`forecast_sources` / `warning_sources` 中的页面（有的话先开）和 `search_queries`（`nearby_reference` 只用于搜索定位，不写入简报）。每个地点打开最终来源页面，记录：天气状况、最高/最低气温、**分时段**降水概率、带伞建议、警报/注意报，以及会改变当天行动的显著风险（酷热、强风、雷雨、大的早晚温差）。

## 警报/注意报

看数据的发布/现况时刻，HTTP 200 不等于数据有效；取不到不等于没有警报，此时如实写"未能确认"，并在 collector-status 记录原因与所用来源。人工核实 JMA 警报时：

- 旧路径 `bosai/warning/data/warning/`（含 `map.json`）自 2026-05 下旬起停更，不要使用；JMA 没有市町村级的 JSON 文件，不要猜 URL；JMA 警报网页靠 JS 渲染，无法直接读取。
- 现行数据：`https://www.jma.go.jp/bosai/warning/data/r8/{府県コード}.json`（如大阪 `270000`）。它是一个数组，每个 `dataTypeCode` 只保留一份最新报告，不按时间排序。逐份在 `warning.class20Items` 中按 7 位市町村码（如八尾 `2721200`）汇总 `status` 为 `発表`/`継続` 的 kinds；`解除` 或 `発表警報・注意報はなし` 表示该类当前没有。某份报告日期较旧只说明该类近期没有新发布，不代表数据过时。
- code 含义不确定时，以 tenki.jp 市町村警报页（`tenki_warning` 来源）的名称为准；r8 失败时改用该页，并记录降级原因。

## 脚本怎样判定来源（核实时参考）

`weather-fetch.json` 的 `attempts[]` 对每次请求分开记录请求、解析、数据有效、时效四项和总体状态（`ok` / `attention` / `failed` / `unconfirmed`）。JMA r8 每类警报只保留最新一份报告，报告日期旧不算过期（`timely=n/a`）；部分报告结构不完整时（`coverage=partial`）没找到警报只能算 `unconfirmed`。代码表里没有的 JMA 代码保留为 `verified=false`，不单独作为结论：有 tenki 时用 tenki，否则为 `unconfirmed`。同一来源连续两次 `failed` 才降级 24 小时。
