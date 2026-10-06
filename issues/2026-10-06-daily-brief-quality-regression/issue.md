# Issue：Daily Brief 质量回退——恢复编辑质量并缩减运行时上下文

## 1. 问题定义

Daily Brief 在过去数月持续增加 portable runtime、config authority、Settings、schema、validator、status、send-if-ready、recovery、prompt authority 等工程能力。这些改造多数本身有价值，但项目逐渐出现一个系统性回退：

- 日常任务运行时间变长；
- 最终简报有时更短、更薄；
- 选题和解释层次不如部分旧版本；
- Agent 花越来越多注意力理解 schema、状态、门禁、异常和发送机制；
- “写出一份好晨报”反而只占很少的 prompt 信号。

这不是一个“某个模型突然变差”的 issue。历史上 GLM 5.1、DeepSeek R1 / V4、MiniMax M2.x 等不同模型都曾在更简单的工作流下产出过更好的成品。模型版本可能影响风格和执行行为，但当前跨模型、跨月份的共同回退更符合 prompt / pipeline regression。

## 2. 2026-10-06 的直接触发事件

当天 Stage 2 出现两件独立问题：

1. **Evidence Repair 误判 NHK URL。** Writer/Sender 对 Stage 1 已核验 evidence 再次主动检查，将合法的 `news.web.nhk` 误认为域名异常，并在 repair 中删除若干新闻。最终正式日报只保留 3 条新闻，覆盖面和编辑完整性明显下降。
2. **`brief_path` 状态契约缺口。** Stage 2 已完成写作、validator、Polish 和 P0/P1 自检，但 SENDABLE patch 没有写入 `brief_path`；`send-if-ready.ps1` 又强依赖该字段，因此首次正式发送报 `BRIEF_FILE_MISSING`。手工补入正确路径后邮件才成功发送。

两件事共同说明：

- Writer 正常路径承担了过多二次研究职责；
- LLM 被要求手工维护本应由程序保证的状态机；
- 工程复杂度正在直接侵入内容生产。

## 3. 历史成品抽样

本次调查抽取用户真实历史邮件做横向对比（5 月底至 10 月初）。这不是严格量化评分，但趋势非常清楚。

### 2026-05-31：信息很多，但还是“研究结果 + 调试输出”

- 5 条新闻，天气也较完整；
- 新闻主要是事实罗列，编辑解释还较弱；
- 正文后面直接附带完整 `🔍 自检`、来源原文与裸 URL；
- 说明早期系统能搜到很多东西，但成品意识和用户阅读体验不足。

### 2026-07-04：开始像真正的 morning brief

- 天气开始直接给行动建议，而不只是字段填充；
- 新闻每条是自然段落，有背景和可读性；
- 整体开始形成稳定的编辑语气；
- Deep Reading 当天为空，但正文仍完整、自然。

### 2026-08-04：结构、密度和解释进入稳定成熟期

- 新闻不只回答“发生了什么”，通常还会补一句“为什么值得关注”；
- 长度不大，但信息密度较好；
- Deep Reading 开始成为独立、有学习价值的栏目。

### 2026-09-29：当前观察到的高质量参考样本之一

- 新闻覆盖面、重要性和主题层次较好；
- 单条新闻通常具备事实、背景、意义或下一步观察点；
- 天气不仅报数值，还能解释来源口径差异并给出行动建议；
- Deep Reading 与当天重大新闻形成主题联动，而不是随机附加一篇文章；
- 寄语贴合当天环境，简短自然；
- 整份简报有明显“编辑过”的感觉，而不是搜索结果拼装。

### 2026-10-05：仍然合格，但已经更像优质摘要

- 选题总体仍好；
- 每条的解释层次比 9/29 稍薄；
- 仍然具有“为什么值得关注”，但编辑感有所下降。

### 2026-10-06：明显回退

- Evidence Repair 后只剩 3 条新闻；
- 单条内容本身并非低质量，但覆盖面明显不足；
- Deep Reading 仍然较好，说明模型并非整体失去写作能力；
- 直接问题来自上游 evidence 被错误修剪，以及工程状态契约故障拖长运行。

## 4. 这次真正要解决的不是“写长一点”

质量目标不是字数，也不是强制每条增加固定段落。

需要恢复的是：

- **Curation**：真正重要、真正值得今天知道的事情；
- **Explanation**：读完比只看标题多理解一层；
- **Relevance**：对当前用户的生活、学习、兴趣有合理相关性，但不牺牲重大新闻本身的价值；
- **Density**：紧凑，不啰嗦，但不能为了“短”删掉意义；
- **Coherence**：天气、新闻、Deep Reading、寄语组成一份完整产品；
- **Finishability**：几分钟能舒服读完；
- **Trust**：事实与来源可靠，重要判断有支撑。

## 5. Product Success 与 Operational Success 必须分离

当前系统容易隐含地把下面这些当成“成功”：

```text
file exists
+ schema valid
+ validator PASS
+ P0/P1 PASS
+ gate_status=SENDABLE
+ email_sent=true
```

这只能证明 **Operational Success**。

真正的 **Product Success** 应回答：

```text
今天最值得知道的事情被选出来了吗？
↓
读者是否比只看标题多理解了一层？
↓
为什么今天重要是否清楚？
↓
是否符合这个具体读者的需要？
↓
是否紧凑、自然、几分钟可读完，并值得明天继续打开？
```

## 6. 当前根因假设（已获得较强证据）

1. **Runtime context 膨胀**：Stage 1 / 2 的固定必读上下文相对 9 月高质量时期约增长到 2.4–2.5 倍，增加的主要是工程规则而不是编辑信号。
2. **Extract without delete**：规则被抽到共享 authority 后，stage prompt 本身没有同步显著缩短，导致同一语义重复读取。
3. **Authority 与 consumption boundary 混淆**：唯一事实源是正确的，但消费者被要求完整读取整个 authority，失去 stage-specific context projection。
4. **Writer 职责漂移**：Stage 2 正常路径主动重新审查 Stage 1 evidence，重复研究，既慢又会出现二次误判。
5. **目标函数漂移**：系统越来越擅长“通过”，却没有同等强度地定义“什么是一份好晨报”。
6. **确定性机制占用 LLM 注意力**：状态、路径、schema、SENDABLE、发送与故障记账等应更多交给程序保证。
7. **质量回归没有 benchmark**：工程测试可以全部通过，但成品质量下降时没有开发期机制报警。

## 7. 已决定的设计方向

- 正常 Writer 信任已通过 Collector contract + deterministic validation 的 evidence；不再每天主动二次研究。
- Stage 1 的执行算法只保留一份 production authority，避免 Collector prompt 和 research policy 双写。
- 每个 stage 只消费完成当前核心任务所需的最小高信号 config / schema / guidance。
- 异常规则 just-in-time 加载，不常驻正常路径。
- 状态、路径、schema、发送和恢复尽量 deterministic / scripted。
- 不增加新的 routine Quality Reviewer。
- 用离线历史 benchmark / eval 防止 prompt、pipeline、模型升级导致产品质量回退。

## 8. 非目标

本 issue 当前阶段不做：

- 直接回滚到 9 月旧版本；
- 用更贵模型掩盖 pipeline 问题；
- 为追求字数强制扩写；
- 新增第五阶段 Reviewer；
- 删除已经有价值的 portable runtime、Settings、config authority、validator、recovery 能力；
- 在没有设计清楚 consumption boundary 前继续堆新 policy。

## 9. 完成标准

最终修复完成后，应同时满足：

- Stage 1 / 2 正常路径固定指令上下文明显下降；
- 正常 Stage 2 不重复研究已核验 evidence；
- 每个 stage 只读自己的 config/schema projection；
- 工程状态不再依赖 LLM 手工拼完整 patch；
- 高质量编辑原则成为 production prompt 的核心高权重信号；
- 历史 benchmark 能在开发期识别明显质量回退；
- 现有安全、来源核验、validator、发送与恢复能力不被破坏。
