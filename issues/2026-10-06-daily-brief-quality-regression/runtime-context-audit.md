# Daily runtime context audit

## 结论摘要

当前 main 的 Stage 1 / Stage 2 静态固定必读上下文，已经约为 2026-09 高质量时期的 **2.4–2.5 倍**。这还不包括当天 evidence、搜索结果、网页正文、系统提示词和平台上下文。

更关键的是：新增上下文主要是 schema、状态、门禁、异常、发送、时间预算和恢复规则，而不是“怎样选好新闻、怎样解释、怎样服务具体读者”的编辑信号。

这次问题的核心不是单纯“文件太长”，而是：

> **项目把 context reduction 做成了 file modularization。**
>
> authority 被拆开，但 production consumer 仍被要求完整读取这些 authority；同时 stage prompt 自身没有同步删除重复规则。

## 1. 静态必读上下文对比

按仓库文件实际字节数粗略计算，只计 normal-path 固定 prompt / policy / config，不计动态 evidence 和网页。

| Stage | 2026-09 高质量时期 | 当前 main | 变化 |
|---|---:|---:|---:|
| Stage 1 Collector | ≈24.2 KB | ≈56.9 KB | ≈2.36× |
| Stage 2 Writer/Sender | ≈22.4 KB | ≈55.4 KB | ≈2.47× |

### 2026-09 代表版本

Collector 主要消费：

- `prompt/collector-runtime.md` ≈16.2 KB
- `config/daily-runtime.config.json` ≈7.9 KB

Writer 主要消费：

- `prompt/writer-sender-runtime.md` ≈10.6 KB
- `config/daily-runtime.config.json` ≈7.9 KB
- `docs/brief-style-policy.md` ≈3.85 KB

### 当前 main

Collector 当前明确要求完整读取：

- `prompt/collector-runtime.md` ≈16.4 KB
- `docs/daily-run-contract.md` ≈2.3 KB
- `docs/daily-research-policy.md` ≈11.7 KB
- `docs/daily-artifact-schema.md` ≈8.7 KB
- `config/daily-brief.config.json` ≈17.9 KB

Writer 当前明确要求完整读取：

- `prompt/writer-sender-runtime.md` ≈13.2 KB
- `docs/daily-run-contract.md` ≈2.3 KB
- `docs/daily-content-policy.md` ≈9.5 KB
- `docs/daily-artifact-schema.md` ≈8.7 KB
- `docs/brief-style-policy.md` ≈3.85 KB
- `config/daily-brief.config.json` ≈17.9 KB

Writer 在 Evidence Repair 时还要额外完整读取 `docs/daily-research-policy.md` ≈11.7 KB。

## 2. Stage 1 消费边界审计

| 当前输入 | 分类 | 结论 |
|---|---|---|
| `collector-runtime.md` | 必须，但应明显缩短 | 只保留 Stage 1 mission、步骤、停止条件和真正需要 LLM 判断的编辑/研究原则 |
| `daily-research-policy.md` | 必须的一小部分 / 其余按需 | 来源可靠、核验、时效、新闻价值是核心；429、time budget、故障细节不该整份常驻 |
| `daily-run-contract.md` | 应脚本化 | 日期、文件保护、status、summary 大多是确定性机制 |
| `daily-artifact-schema.md` | 应脚本化 / stage projection | Collector 不需要知道 Writer/Supervisor/Delivery 的完整 status schema |
| 完整 `daily-brief.config.json` | 必须数据，但不应整份读 | 应由 resolver 输出 collector-specific projection |
| `templates/daily-brief.md` | 仅维护 / 不需要 | Collector 不生成正文，正常路径无需看模板 |
| `knowledge/deep_reading.jsonl` | 应脚本过滤 | 只返回 dedupe window 内 URL/title，避免 append-only context creep |
| 当日搜索结果、最终来源页面 | 必须 | 这才应占 Collector 最大注意力 |

## 3. Stage 1 的重复规则：extract without delete

当前 `collector-runtime.md` 已经详细规定：

- 三语首轮发现；
- 候选聚合与去重；
- 粗排；
- 条件补搜；
- 顺序核验；
- 正式排序；
- post-target lookahead；
- replacement；
- exceptional expansion；
- Deep Reading；
- evidence 写入。

与此同时，`daily-research-policy.md` 又完整定义：

- 来源标准；
- search budget；
- throttle / 429；
- time budget；
- weather；
- news verification；
- timeliness；
- Deep Reading；
- stop rules。

这是典型的 **双写**。正常 Agent 同时加载两份时，不仅浪费 context，还会提高语义漂移和冲突风险。

### 审计结论

**Collector runtime 应成为 Stage 1 执行算法的唯一 production authority。**

Research policy 只保留真正跨任务稳定的研究原则或作为 maintenance / rescue reference，不再保存第二套 normal-path algorithm。

## 4. `daily-artifact-schema.md` 的 consumption boundary 明显错误

该文件当前要求 Collector、Writer/Sender、内容 rescue 完整读取，但同一文件同时包含：

- weather/news/deep-reading evidence shape；
- collector status；
- `brief_path`；
- `validator_status`；
- `reviewer_status`；
- `self_check_status`；
- `gate_status`；
- `delivery_allowed`；
- `email_sent`；
- `supervisor_status`；
- `manual_review_required`；
- mechanical recovery semantics。

文档甚至需要专门说明“完整读取不等于执行所有阶段职责”。这本身就是边界错误的信号。

### 目标状态

- repository 可以继续保留完整 schema authority；
- production Agent 不完整读取；
- stage-specific resolver / validator 暴露最小字段投影；
- schema correctness 由 deterministic code 保证。

## 5. Stage 2 消费边界审计

| 当前输入 | 分类 | 结论 |
|---|---|---|
| `writer-sender-runtime.md` | 必须，但应明显缩短 | 核心应是写高质量日报，而不是状态机操作手册 |
| `brief-style-policy.md` | 必须的一小部分 | 可压成 compact editorial quality guide，或直接并入 Writer runtime |
| `daily-content-policy.md` | 大部分应脚本化 / 维护 | Writing 有用；gate/status/failure mechanics 不应占创作上下文 |
| `daily-run-contract.md` | 应脚本化 | 日期、文件保护、run summary 不需模型每天背 |
| `daily-artifact-schema.md` | 应脚本化 | Writer 不需要完整 status schema |
| 完整 config | stage projection | Writer 只需少量 user/content/writer settings |
| template | 必须 | 短、高信号，保留 |
| `weather.json` | 必须 | 核心内容输入 |
| `news.json` | 必须 | 核心内容输入 |
| `deep_reading.json` | 必须 | 核心内容输入 |
| `sources.json` | 多数应脚本校验 | audit rollup 不应成为 Writer 主上下文 |
| research policy | 仅异常按需 | 正常写作不读；明确 repair 时再加载最小必要规则 |

## 6. P0 架构问题：Writer 正常路径重新充当半个 Collector

当前 Stage 2 在写作前主动做 Evidence Health Check：

- 判断 URL 是否像具体内容页；
- 判断 `source_name` 是否匹配；
- 判断 `supporting_fact` 是否足以支撑标题；
- 判断重复；
- 必要时重新打开网页、搜索、修正或删除条目。

这与 Stage 1 的 search → open → verify → `verified=YES` 职责发生重叠。

### 代价

1. 重复研究，增加运行时间和 token；
2. Stage 2 需要额外 research context；
3. 第二次 LLM 判断可能比第一次更差；
4. Stage 1 → Stage 2 的 handoff 不再是真正 contract，而只是“建议”；
5. 破坏了四阶段拆分的意义。

### 2026-10-06 实例

Stage 1 接受了合法 NHK evidence；Stage 2 再次主动判断 URL，误把 `news.web.nhk` 当成异常域名，触发 repair 并删除多条新闻，最终成品缩到 3 条。

### 已决定

**正常 Stage 2 取消主动 LLM Evidence Health Check。**

保留 deterministic evidence validation，例如：

- JSON 可解析；
- 必需字段存在；
- 日期一致；
- URL 非空；
- `verified` 值合法；
- 最低数量 / completeness 达标；
- sources 引用关系可机械核对。

只有以下情形才进入按需 Evidence Repair：

- evidence validator 明确 FAIL；
- Collector 标记 degraded / failed / uncertain；
- 明显无法由 schema 表达的语义矛盾被显式标记为 `SEMANTIC_REVIEW_REQUIRED`。

## 7. 完整 config 也是伪拆分

“单一 canonical config”是正确方向，但 **single source of truth 不等于 every consumer reads every field**。

目标结构应是：

```text
canonical config
      ↓
deterministic resolver / projector
      ↓
collector config projection
writer config projection
supervisor config projection
```

唯一事实源仍然只有一个；Agent 只看到自己的必要字段。

## 8. Deep Reading append-only context creep 风险

Research contract 要求 Deep Reading 在研究前使用 `knowledge/deep_reading.jsonl` 去重。该文件是 append-only，如果 Agent 直接读取全部内容，context 会随着项目年龄持续增长。

Agent 实际只需要：

```text
过去 deep_reading.dedupe_days 内已经推荐过的 URL / title
```

应由 deterministic helper 返回窗口化结果，而不是让 Agent 直接读整个长期知识库。

这一项当前定义为**结构性风险**；在修改前应再确认实际 runtime 是否已经有隐式过滤实现。

## 9. 最严重的信号失衡

当前 Stage 2 的几十 KB 工程上下文详细解释：

- validator；
- SENDABLE；
- delivery_allowed；
- patch；
- email_sent；
- P0/P1；
- failure email；
- transport failure；
- status semantics；
- recovery。

真正指导“怎样把日报写好”的核心信号却只有极少几句，例如“发生了什么 + 为什么值得今天关注”。

这导致 Agent 的隐式目标更接近：

> 怎样合法通过流水线？

而不是：

> 怎样做出今天最好的一份个人晨报？

## 10. 目标 normal-path read chain

### Stage 1

必须常驻：

- compact Collector mission；
- compact research + editorial quality principles；
- collector-specific config projection；
- recent Deep Reading dedupe projection；
- 当日搜索结果 / 最终来源页面；
- evidence 输出最小字段。

不应常驻：

- 全局 status schema；
- delivery / recovery；
- 完整 429 / time-budget 异常手册；
- 完整 append-only knowledge；
- Writer template；
- 其他 stage 规则。

### Stage 2

必须常驻：

- compact Writer mission；
- compact editorial/style guide；
- template；
- 已验证 evidence；
- writer-specific config projection。

不应常驻：

- 全局 artifact/status schema；
- Collector 算法；
- research policy；
- send/status implementation；
- recovery/failure email 细节。

Writer 完成正文后理想接口：

```text
finalize_daily_brief(output_file)
```

由程序内部负责：

```text
post-write check
→ validator
→ status persistence（含 brief_path）
→ send-if-ready
→ transport bookkeeping
```

## 11. 四类最终分类

### 必须

Stage 1：
- compact mission
- compact research/editorial guide
- stage-specific settings
- current-day research data

Stage 2：
- compact mission
- compact editorial/style guide
- template
- evidence
- minimal stage settings

### 按需

- Evidence Repair
- source access / 429 handling
- time-budget degradation
- writer fallback
- failure handling
- Supervisor rescue

### 应脚本化

- date/time resolution
- runtime path resolution
- config projection
- evidence/schema validation
- evidence completeness check
- recent dedupe extraction
- status merge
- `brief_path`
- post-write mechanical check
- validator invocation
- SENDABLE persistence
- send-if-ready
- transport failure bookkeeping

### 仅维护文档

- full artifact schema
- four-stage design
- deployment architecture
- complete config architecture
- complete status semantics
- cross-stage relationship documentation

## 12. 架构原则

> **Repository authority 与 runtime context 是两个不同概念。**

一个文件可以是非常好的、完整的 repository authority，同时完全不应进入每日 Agent 的 normal-path context。

Daily Brief 后续设计应同时满足：

1. 规则只有一个 authority；
2. 每个 consumer 只得到当前任务所需的最小高信号 projection；
3. 异常知识 just-in-time 加载；
4. deterministic 行为尽量移出 LLM 注意力；
5. 节省出的注意力用于研究、编辑选择、解释和写作。
