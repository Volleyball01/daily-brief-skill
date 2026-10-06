# 候选改造方案：恢复编辑主线，缩减 runtime context

> 本文档是设计提案，不是已批准实现。当前专项阶段只沉淀方案，不修改 production prompt/config/script。

## 1. 目标

Daily Brief 的后续架构应围绕一个主线：

> **给用户写一份高质量、可靠、值得每天阅读的个人早间简报，并稳定送达。**

工程可靠性继续保留，但必须回到“保护结果”的位置，而不是占用 Agent 的主要注意力。

## 2. 目标优先级

1. **Product / Editorial Quality**
2. **Research Integrity**
3. **Engineering Reliability**

这三个层级不是互斥；但 normal-path production context 应把前两项放在模型注意力中心，把第三项尽量交给 deterministic code。

## 3. 目标架构：两层而不是继续拆更多生产文档

### 3.1 Product / Editorial Core

这是 Agent 每天必须看到的高信号内容。

应该非常短，回答：

- 你今天的任务是什么？
- 你服务谁？
- 什么叫“值得知道”？
- 什么叫“写得好”？
- 哪些事实必须可信？
- 输出是什么？

### 3.2 Engineering Guardrails

包括：

- date/time；
- runtime path；
- config projection；
- JSON/schema；
- evidence completeness；
- post-write checks；
- validator；
- status merge；
- `brief_path`；
- SENDABLE；
- send-if-ready；
- delivery bookkeeping；
- recovery。

原则：**能由程序确定的，不让 LLM每天背。**

## 4. Stage 1 Collector：目标 normal path

### 4.1 Agent 看到什么

建议只包含：

```text
Task / Mission
Audience brief
Editorial selection principles
Research integrity principles
Collector-specific config projection
Recent Deep Reading dedupe projection
Current search/web results
Minimal evidence output contract
```

### 4.2 Agent 不应常驻看到什么

```text
full status schema
Writer/Supervisor/Delivery fields
full recovery rules
full deployment docs
all 429/time-budget exception prose
complete append-only knowledge files
Writer template
other stage algorithms
```

### 4.3 Collector mission 草案

```text
为读者今天的个人早间简报收集并筛选高质量素材。
首要目标不是凑满字段，而是找到今天真正值得他知道的事情。

像晨报编辑一样选择：优先新的实质进展、影响规模、制度/长期意义、未来相关性，
并在新闻价值相近时考虑读者的所在地，以及对政策、社会、经济、科技、AI和数据的兴趣。
重大新闻本身的价值高于固定兴趣标签。

对最终入选内容打开可靠来源核验。不要从搜索摘要直接写事实。
为 Writer 保留足够解释“发生了什么”和“为什么重要”的 evidence。
```

### 4.4 News evidence 增强

当前 evidence 保存 title / summary / source / URL / time / region / supporting_fact / verified，但 Stage 1 在排序时做出的编辑判断没有完整传给 Writer。

建议考虑新增最小字段：

```json
"why_it_matters": "这条新闻为什么值得进入今天的简报"
```

或者等价的 `editorial_reason`。

这不是让 Collector 写成品；它只是避免 Stage 1 → Stage 2 handoff 丢掉最有价值的编辑判断。

### 4.5 新闻数量与降级语义

当前 `count_min=0`、`allow_fewer_if_unverified=true` 会让新闻从目标数下降到 3、2、甚至 0 仍被视为正常合法结果。

候选方向：

- 正常成功应以 `count_target` 为期望质量基线；
- Stage 1 未达到 target 时，明确区分“真实候选不足”与“采集/工具失败”；
- Stage 2 repair 删除条目后若低于可接受下限，不静默继续写，而是触发 replacement / Stage 3 rescue；
- 最终是否把 `count_min` 直接设为 target，需要结合真实历史 failure case 再定，避免为了硬凑数降低来源标准。

这里的核心不是“必须永远 4 条”，而是：

> **不能把 pipeline failure 伪装成正常的极短日报。**

## 5. Stage 2 Writer：目标 normal path

### 5.1 已决定：取消主动 LLM Evidence Health Check

正常路径：

```text
Collector evidence
→ deterministic evidence validator
→ PASS
→ Writer trusts evidence
→ write brief
```

异常路径：

```text
validator FAIL / degraded signal / semantic review flag
→ load repair guidance just in time
→ bounded repair or escalate Stage 3
```

Writer 不再每天主动重新判断来源域名、重新搜索或重新核验已通过 evidence。

### 5.2 Writer 只应看到

```text
Mission
Audience brief
Compact editorial quality guide
Template
Validated evidence
Writer-specific settings
One finalize interface
```

### 5.3 Writer mission 草案

```text
根据今天已经验证的 evidence，为读者写一份真正值得每天打开的个人早间简报。

目标不是摘要所有材料，而是把重要内容解释清楚，并保持几分钟可读完。
每条新闻优先回答：
- 发生了什么；
- 最关键的事实是什么；
- 为什么今天值得知道；
- 有明确下一步时，接下来值得观察什么。

追求 concise but substantive：高信息密度，不为短而删掉意义，也不为长而堆背景。
正常路径信任已通过 evidence validation 的内容，不重新研究来源。
```

## 6. 天气的目标设计

天气栏目应从“字段填充”升级为轻量 decision support。

### 必需事实

- 天气状况；
- 最高/最低温；
- 有用的分时段降水；
- 正式警报/注意报；
- 来源。

### 编辑价值

只增加真正改变行动的信息：

- 上学/通勤时段是否下雨；
- 是否需要带伞；
- 早晚温差是否值得加衣；
- 高温、强风、雷雨、积雪等显著风险；
- 来源口径差异只有在会影响判断时才解释。

不为了“完整”加入无行动价值的风险提示。

## 7. Deep Reading 的目标设计

Deep Reading 不应是“再找一条新闻”。它负责：

- 深一层；
- 长期价值；
- serendipity；
- 与用户学习方向形成有价值的连接。

优先回答：

- 为什么值得花更多时间读；
- 它帮读者理解什么机制、问题或方法；
- 与当天新闻形成自然连接时可以指出，但不要强行联动。

去重应由 helper 返回最近窗口，而不是让 Collector 读完整 append-only JSONL。

## 8. 寄语的目标设计

- 1–2 句；
- 温和、自然、具体；
- 可轻微呼应当天天气或生活节奏；
- 不鸡汤、不说教；
- 不假装知道用户未提供的私人状态；
- 不承担新闻观点输出；
- 不为了变化而强行文学化。

## 9. Audience context：短、稳定、非敏感、只服务编辑选择

建议 runtime 只提供一份 compact reader brief，而不是完整个人记忆：

```text
Reader: 读者。
日常关注日本、中国、亚洲与重要国际变化；
对公共政策、社会、经济、科技、AI、数据和研究型内容兴趣较高。
晨报首先服务实际日常决策和对世界的理解，而不是只追逐固定兴趣标签。
```

如果以后地点、身份或关注方向改变，通过用户配置/短 profile 更新，而不是加载完整历史聊天。

## 10. Config projection

保留 `config/daily-brief.config.json` 作为唯一 source of truth，但 resolver 应按 stage 输出最小 projection。

示意：

```text
resolve-runtime -Stage collector
→ runtime paths
→ collector_config {timezone, weather, news, deep_reading, relevant throttle/search settings}

resolve-runtime -Stage writer
→ runtime paths
→ writer_config {timezone, display settings, writer mode, relevant content settings}
```

不要复制第二份真实 config；projection 运行时生成。

## 11. Schema / evidence projection

完整 `daily-artifact-schema.md` 保留为 repository authority / developer documentation。

Production path 改为：

- Collector：只得到自己的 evidence shape；
- Writer：读取已经存在的 evidence，不读全局 status schema；
- Supervisor：只有 rescue 时拿到 rescue 所需状态和 schema；
- mechanical Recovery：尽量直接脚本执行。

## 12. Finalize 接口

理想的 Writer 收尾应是：

```text
finalize_daily_brief(output_file)
```

内部 deterministic chain：

```text
file existence / post-write
→ validator
→ persist complete status (including brief_path)
→ send-if-ready
→ email result bookkeeping
```

如果 Polish 仍需要 LLM，则只把“自然中文检查”作为短任务放在正文完成之后，不把 status/send internals 暴露给它。

## 13. 异常规则 just-in-time

Normal path 不预读十二种事故。

示意：

```text
NORMAL
  ↓
EVIDENCE_INVALID
  → load evidence-repair guidance

SOURCE_RATE_LIMIT
  → load source/throttle guidance or deterministic policy

DELIVERY_FAILED
  → script records error; no content rewrite

CONTENT_RESCUE_REQUIRED
  → Stage 3 loads rescue context
```

## 14. 不新增 routine Quality Reviewer

质量问题不能通过再增加一个常驻 LLM stage 解决。

原因：

- 增加 context 与延迟；
- 容易形成“为了通过 quality gate”而写作；
- 又会出现 reviewer contract / status / repair loop；
- 继续重复当前错误方向。

正确机制：

- 生成任务本身以 editorial quality 为主目标；
- 开发期使用离线 benchmark 防 regression；
- 生产只保留必要 safety / factual / structural gates。

## 15. 推荐实施顺序

### Phase A — 建立产品质量基线

- 固化 historical benchmark；
- 定义 editorial rubric；
- 明确 Product Success / Operational Success；
- 不改 runtime 行为。

### Phase B — 砍 Stage 2 normal-path context

- 移除主动 LLM Evidence Health Check；
- evidence validator 机械化；
- Writer 不读 research policy / full schema / status mechanics；
- 将 send/status 收尾脚本化。

这是风险最小、收益最大的第一刀。

### Phase C — 砍 Stage 1 重复 authority

- Collector runtime 成为唯一 production algorithm；
- research policy 退出 normal-path full read；
- config / schema 采用 stage projection；
- Deep Reading dedupe helper 窗口化。

### Phase D — 提升 evidence 的编辑含量

- 评估 `why_it_matters` / `editorial_reason`；
- 调整低于 target 的降级语义；
- 让 Writer 得到更完整的“为什么选它”，而不是重新研究。

### Phase E — 回归测试与 production observation

- 工程测试；
- offline quality benchmark；
- 用数日真实运行观察 wall-clock、新闻数量、编辑密度；
- 不因为单日异常立即再堆规则。

## 16. Acceptance criteria

### Context

- Stage 1 / 2 normal-path fixed context 显著小于当前；
- production prompt 中 editorial/research signals 占主要比例；
- full artifact schema / status semantics 退出 normal-path LLM context。

### Responsibility

- Stage 1 负责 research + curation；
- Stage 2 负责 writing；
- Stage 2 正常路径不再重复 Stage 1 research；
- deterministic scripts 负责状态和发送机械流程。

### Quality

- 新闻目标不是标题摘要，而是 compact explanation；
- 天气提供真正可行动信息；
- Deep Reading 有独立学习价值；
- 寄语自然但克制；
- historical benchmark 不出现明显 regression。

### Reliability

- 来源核验标准不降低；
- validator / send-if-ready / recovery 能力保留；
- `brief_path` 等完整状态由程序保证；
- 异常可被发现、记录和恢复，而不是静默降级成低质量“成功”。

## 17. 最重要的防回退规则

未来任何 Daily prompt / policy / schema 改造都应问两个问题：

1. **它是否提高最终晨报的价值或可靠性？**
2. **为什么必须让 production LLM 每天读它，而不是交给脚本、stage projection、按需加载或维护文档？**

如果第二个问题没有充分理由，就不应进入 normal-path runtime context。
