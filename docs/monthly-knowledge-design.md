# Monthly Knowledge Design

> 月报二阶知识库设计文档
> 创建：2026-07-01
> 关联 PR：月报二阶知识库设计

## 概述

月报（studio_job_67）生成月度回顾 Markdown 后，将跨周综合判断沉淀为二阶知识，写入独立文件 `knowledge/monthly_knowledge.jsonl`。

### 一阶 vs 二阶

| | 一阶知识（周报） | 二阶知识（月报） |
|---|---|---|
| **文件** | `knowledge/events.jsonl` | `knowledge/monthly_knowledge.jsonl` |
| **定位** | 发生了什么 | 这些事连起来意味着什么 |
| **粒度** | 单周事件 | 跨周综合 / 趋势 / 观察框架 |
| **写入条件** | 周报生成后追加 | 月报生成后列出候选，经确认落库 |
| **消费者** | 日报去重、上下文 | 月报跨月接力、日报按需查询（远期）、人类回顾 |

## Schema

每条记录为一行合法 JSON，写入 `<output.root>/knowledge/monthly_knowledge.jsonl`。

### 必填字段

| 字段 | 类型 | 说明 |
|---|---|---|
| `period` | string | `YYYY-MM`，目标月份 |
| `granularity` | string | 固定值 `"month"` |
| `type` | string | `insight` / `trend` / `watchlist` / `open_question` / `forecast` |
| `topic` | string | 主题名（2-8 字） |
| `thesis` | string | 本月主线判断，一句话 |
| `shifts` | string[] | 跨周方向变化（转变，不是事件列表） |
| `source_periods` | string[] | 引用的周次，如 `["2026-W23", "2026-W25"]` |
| `structural_gain` | string | 说明比单周事件多了什么理解 |

### 可选字段

| 字段 | 类型 | 说明 |
|---|---|---|
| `carry` | string[] | 跨月接力：上月判断被验证/修正了什么 |
| `open` | string[] | 未闭合线索，下月继续追踪 |
| `note` | string | 元认知注释：写这条时的把握程度 |
| `source_files` | string[] | 引用的周报/月报文件名 |
| `confidence` | string | `high` / `medium` / `low` |
| `span_days` | integer | 覆盖天数，≥14 |

### 示例

```jsonl
{"period":"2026-06","granularity":"month","type":"insight","topic":"波斯湾冲突弧线","thesis":"美伊冲突走完从谈判破裂到脆弱停火的完整弧线，海峡控制权结构性矛盾未被协议覆盖。","shifts":["美伊关系从军事对抗转向外交谈判框架","停火协议签署后执行脆弱性暴露"],"carry":["（首月，无上月 carry）"],"open":["7月多哈会谈能否落实海峡通行与核检查","革命卫队'再封锁'声明是否升级"],"note":"波斯湾部分把握较大，周报素材充分（W23-W26）。","source_periods":["2026-W23","2026-W24","2026-W25","2026-W26"],"structural_gain":"将四周分散的冲突事件综合为一条从升级到脆弱均衡的连续弧线，周报单周视角无法提供此全局叙事。","confidence":"high","span_days":28}
```

## Type 枚举

| Type | 说明 | 何时使用 |
|---|---|---|
| `insight` | 跨周综合判断 | 串联多个周次事件，识别弧线或结构关系 |
| `trend` | 趋势判断 | 方向性变化，如"X 在持续恶化" |
| `watchlist` | 后续观察变量 | 本月尚不确定、下月需要验证的假设 |
| `open_question` | 开放问题 | 以问题而非结论结尾的线索 |
| `forecast` | 预测 | 必须标注置信度，不伪装为事实 |

## 硬约束

月报 agent 在生成知识候选时必须满足：

1. **来源锚定**：每条记录必须引用 ≥2 个不同周次的一阶来源（周报 events 或周报 Markdown）
2. **时间跨度**：覆盖范围 ≥14 天（`span_days` ≥ 14），除非有 `exception_reason`
3. **类型标记**：`type` 必须属于上述枚举
4. **结构性增益**：`structural_gain` 必须说明这条记录比单个周报事件多了什么理解
5. **禁止伪事实**：`type: forecast` 的记录不得伪装为确定性陈述

## 候选输出协议

月报 agent 不得直接写入 `monthly_knowledge.jsonl`。流程：

1. 月报生成 Markdown 后，在通知发送之前，输出拟追加的候选条目
2. 候选以 Markdown 代码块内嵌 JSONL 预览格式列出
3. 等待人类确认或自动化 validator 检查
4. 确认后由独立步骤（或下次月报执行时）落库

此协议的设计目标是让Agent A描述的"越权舒适感"失效——显式列出候选的行为本身就是一个意识检查点。

## 与周报知识库的关系

| | `events.jsonl`（周报） | `monthly_knowledge.jsonl`（月报） |
|---|---|---|
| **写入权限** | 仅周报 | 仅月报（候选模式） |
| **period 格式** | `YYYY-Wxx` | `YYYY-MM` |
| **粒度标记** | 无（隐含 week） | `granularity: "month"` |
| **去重键** | period + source_file + topic | period + topic + thesis 相似度 |
| **日报消费** | 当前已消费 | 远期按需查询 |

## 文件演进

当前采用单文件 + `type` 字段。当某一 type 的月记录数持续超过 20 条且查询模式明显分化时，考虑拆分为独立文件（如 `monthly_trends.jsonl`、`monthly_watchlist.jsonl`）。在此之前保持单文件以降低 agent 路由复杂度。

## 未纳入本次设计

- 季度聚合层（季度回顾时的跨月模式识别）
- 年度回顾
- 日报自动查询月报知识库（远期功能）
- 月报知识 validator 脚本（当前约束依赖 prompt 内规则）
