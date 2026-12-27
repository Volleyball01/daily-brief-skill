# 外部研究：Agent context、晨报编辑、天气沟通与质量评估

本文件不是生产 prompt。它用于回答一个问题：**如果要让本地 Agent 把主要注意力放在“为读者做一份真正好的早间简报”上，行业里已经有哪些成熟原则可以直接借鉴？**

## 1. Agent context engineering：最小高信号上下文，而不是文件越拆越好

Anthropic 在《Effective context engineering for AI agents》中把 context engineering 的核心概括为：在有限注意力预算下，寻找**能最大化目标结果概率的最小高信号 token 集合**。同时警告两个失败极端：一边是在 prompt 中硬编码过多复杂脆弱逻辑，另一边是过于抽象、不给模型足够具体信号。

来源：
- [Anthropic — Effective context engineering for AI agents](https://www.anthropic.com/engineering/effective-context-engineering-for-ai-agents)

对 Daily Brief 的直接含义：

- “authority 拆文件”不等于“runtime context 变小”；
- production Agent 不应因为 repository authority 完整，就完整读取所有 authority；
- normal path 只给任务、目标、当前数据、必要判断标准；
- 异常规则按需加载；
- deterministic 逻辑不要靠 LLM 背诵。

### Daily Brief 应用原则

```text
repository authority ≠ runtime context
```

正确结构：

```text
完整 authority / config / schema
            ↓ deterministic projection
    当前 stage 最小高信号 context
```

而不是：

```text
完整 authority A
+ 完整 authority B
+ 完整 schema
+ 完整 config
+ stage prompt
→ 全部塞给 Agent
```

## 2. Prompt / Agent 迭代：质量必须有 eval，不应只看工程测试

OpenAI 的 prompt engineering 文档建议复杂应用在迭代 prompt 或升级模型时建立测试与 evaluation suite，以监控行为变化；Agent eval 指南则强调用 end-to-end trace / graders 判断 prompt、routing、handoff 是否真的改善整体行为。

来源：
- [OpenAI — Prompt engineering](https://developers.openai.com/api/docs/guides/prompt-engineering)
- [OpenAI — Evaluate agent workflows](https://developers.openai.com/api/docs/guides/agent-evals)

对 Daily Brief 的直接含义：

- 现有单元测试 / contract test 主要防工程回归；
- “25 个测试全绿”不能说明晨报更好；
- prompt / pipeline PR 应有一个轻量离线 editorial benchmark；
- benchmark 不应每天跑，不应成为新的 production reviewer；
- 它只在开发时用于发现“工程更正确，但产品更差”。

## 3. 新闻晨报不是首页缩写，而是编辑产品

Nieman Journalism Lab 对 NYT、Quartz、Economist 等 briefing 产品的采访有几个高度一致的观点：

- briefing 的任务是把信息洪流变成可管理的几分钟阅读；
- NYT 明确表示 morning briefing 的选题**不是复制首页，也不只是新闻摘要**；核心问题是“读者开始一天前需要知道什么”；
- 条目短，但由编辑强力筛选；
- 需要混合不同重要性、节奏和主题，让整份产品可读完；
- Quartz Daily Brief 的价值来自持续广泛阅读后做人工筛选，而不是机械抓取固定来源。

来源：
- [Nieman Lab — What you need to know: How six publishers digest the news for readers](https://www.niemanlab.org/2015/09/what-you-need-to-know-how-six-publishers-digest-the-news-for-their-readers/)

### Daily Brief 的目标函数

Agent 不应问：

> 我今天抓到了哪些新闻？

而应问：

> **读者开始今天之前，真正值得知道什么？**

这会自然导向：

- 更强 curation；
- 更少低价值填充；
- 需要解释为什么重要；
- 允许主题多样性和适度 surprise；
- 不用机械复制“新闻首页”。

## 4. 优秀 newsletter 的四个产品属性

Reuters Institute 总结成功 newsletter 的长期价值特征包括：

- **simplicity**：打开就知道重点，不需要理解系统；
- **finishability**：读者能在有限时间内读完；
- **curation**：有人替读者做过真正的选择；
- **serendipity**：除了显而易见的大新闻，还能遇到少量有价值、意外但相关的内容。

同时，研究强调最成功的 email newsletter 越来越被当作独立 editorial product，而不是自动链接集合；它们通过明确受众、语气和编辑判断建立习惯。

来源：
- [Reuters Institute — The Resurgence and Importance of Email Newsletters](https://reutersinstitute.politics.ox.ac.uk/digital-news-report/archive/survey/2020/the-resurgence-and-importance-of-email-newsletters/index.html)
- [Reuters Institute — Editorial Email Newsletters: The Medium is Not the Only Message](https://reutersinstitute.politics.ox.ac.uk/our-research/editorial-email-newsletters-medium-not-only-message)
- [Reuters Institute — Email news: its contribution to engagement and monetisation](https://reutersinstitute.politics.ox.ac.uk/digital-news-report/2022/email-news-its-contribution-to-engagement-and-monetisation)

### 对 Daily Brief 的落地翻译

- 简短不是目的，**高密度 + finishable** 才是目的；
- 个性化不是把所有新闻都套到用户兴趣，而是让编辑知道“谁在读”；
- 一份好晨报应有主次、节奏、轻重，而不是同一模板复制四次；
- Deep Reading / 一条意外但高价值内容可以承担 serendipity；
- 寄语可以承担轻量 human voice，但不能鸡汤、说教或抢新闻主线。

## 5. “短”与“薄”不是一回事

行业中常见的高质量晨报条目往往很短，但它们不是标题压缩。一个 compact item 应尽量同时包含：

1. **What happened**：发生了什么；
2. **Key fact**：最能解释事件的数字 / 决定 / 时间节点；
3. **Why it matters today**：为什么今天值得知道；
4. **What to watch**：有明确下一步时，告诉读者接下来观察什么。

并非每条都要机械凑齐四句。原则是：

> **concise but substantive**，而不是 `short at all costs`。

9 月高质量历史样本的优势正来自这种密度：并不长，但常把事实、背景和意义压在一个自然段里。

## 6. 新闻收集：编辑选择优先于机械配额

新闻聚合的成熟实践长期存在“自动化 vs 人工编辑”“数量 vs 质量”的张力。Reuters Institute 对 FirstFT 等产品的讨论强调 human curation 的价值：即使大量使用外部来源，产品也要成为可信的中介，而不是把来源列表自动拼接。

来源：
- [Reuters Institute — The top five dilemmas of news aggregation](https://reutersinstitute.politics.ox.ac.uk/news/top-five-dilemmas-news-aggregation)

### Stage 1 应学会的编辑判断

选题不应只有“来源可靠 + 24 小时内”。还要判断：

- **实质新进展**：今天真的发生了新的变化吗？
- **影响规模**：影响多少人、机构、地区或系统？
- **制度 / 历史意义**：是否改变规则、政策、结构或长期趋势？
- **未来相关性**：接下来几天/几个月是否会持续影响读者？
- **用户相关性**：是否与读者当前生活、学习和长期兴趣有合理连接？
- **组合质量**：整份晨报是否过度集中在同一地区/主题/情绪？

其中“用户相关性”不能凌驾于重大新闻本身。重大事件即使不属于固定兴趣，也应进入晨报。

## 7. 天气：事实只是起点，真正价值是“能做什么”

现代气象传播越来越强调 impact-based / actionable communication。Met Office 的 impact-based forecasting 指南指出，一份沟通良好的 forecast 应清楚、无术语、容易理解、可信、与目标受众相关，并能支持实际决策；NWS 也长期推动 hazard simplification 和 plain-language impact communication。

来源：
- [Met Office — Impact-based Forecasting for Early Action, Chapter 6](https://www.metoffice.gov.uk/binaries/content/assets/metofficegovuk/pdf/business/international/wiser/wiser-ewsa/wiser-ewsa-the-future-of-forecasts---impact-based-forecasting-for-early-action.pdf)
- [NWS — Hazard Simplification](https://www.weather.gov/hazardsimplification)
- [NWS — Weather-Ready Nation](https://www.weather.gov/about/wrn)

### Daily Brief 天气写作原则

天气栏目不是：

```text
晴 / 26℃ / 10%
```

而是：

```text
今天是什么天气
+ 哪个时间段最值得注意
+ 对通勤/出门/穿衣/带伞有什么实际影响
+ 有真正风险时突出风险
```

对读者的生活场景，Agent 可以利用非敏感 audience context：

- 主要关心今天实际出门体验；
- 通勤/上学时段的降雨、温差、强风、酷热比纯日最高温更有用；
- 没有显著风险时不要制造“风险提示”；
- 来源有口径差异时，只在差异会改变行动建议时解释，不为展示核验过程而堆细节。

## 8. 寄语：承担“人味”，不承担信息主线

晨报产品研究显示，固定主持人 / authorial voice 可以帮助 newsletter 建立习惯和个性，但也存在把观点、偏见和噪声注入新闻产品的风险。

来源：
- [Reuters Institute — Email news: its contribution to engagement and monetisation](https://reutersinstitute.politics.ox.ac.uk/digital-news-report/2022/email-news-its-contribution-to-engagement-and-monetisation)
- [Nieman Lab — The New York Times’ morning email newsletter is getting an official host and anchor](https://www.niemanlab.org/2020/04/the-new-york-times-morning-email-newsletter-is-getting-an-official-host-and-anchor/)

### Daily Brief 寄语原则

- 1–2 句即可；
- 最好与当天真实天气、日程节奏或新闻氛围轻微呼应；
- 具体、自然、温和；
- 不鸡汤、不说教、不假装知道用户私人状态；
- 不把重大新闻价值判断塞进寄语；
- 不为了“每天不同”强行文学化。

## 9. 如何使用“读者”这一读者画像

本地 Agent 不应靠猜测，也不应加载无关个人资料。生产 context 只需要一个**短、稳定、非敏感、与晨报选择直接相关**的 audience brief。

候选 audience brief：

```text
Reader: 读者。
日常关注日本、中国、亚洲与重要国际变化；
对公共政策、社会、经济、科技、AI、数据与研究型内容兴趣较高。
晨报首先服务实际日常决策和对世界的理解，而不是只追逐固定兴趣标签。
```

用途：

- 帮助决定同等新闻价值下的优先级；
- 帮助选择 Deep Reading；
- 帮助天气建议更贴近日常；
- 帮助解释背景时选择用户更容易吸收的角度。

禁止用途：

- 为了“个性化”忽略真正重大的新闻；
- 根据未提供信息推测情绪、健康、政治立场等敏感状态；
- 把读者画像写进正文自我介绍；
- 每次运行加载完整个人档案。

## 10. 建议给 Agent 的核心信号层级

### Stage 1 Collector

Agent 首先应该看到：

1. **Mission**：找到今天真正值得这个读者知道的事；
2. **Audience**：短 reader brief；
3. **Editorial judgment**：重要性、新进展、影响、系统性、组合质量；
4. **Research integrity**：最终来源、核验、时间与数字；
5. **Current-day settings / data**；
6. 最后才是最少量工程接口。

### Stage 2 Writer

Agent 首先应该看到：

1. **Mission**：把可信 evidence 写成值得每天读的晨报；
2. **Product standard**：curation / explanation / relevance / density / coherence / finishability / trust；
3. **Audience**；
4. **Evidence**；
5. **Template / voice**；
6. 最后才是一个简短 finalize 接口。

## 11. 总结

外部行业经验和当前项目审计指向同一个方向：

> **高质量 Agent 工作环境不是“告诉模型所有规则”，而是给当前任务最必要的高信号 context；高质量晨报也不是“所有字段都通过”，而是由清楚的 audience、强 curation、可靠研究、紧凑解释和可读完的产品节奏共同组成。**

Daily Brief 下一轮重构的目标，应当是把这些成熟编辑原则放到 production Agent 注意力的中心，同时把 schema、状态、路径、发送和异常处理移到确定性工具或按需上下文中。

## 12. 补充：每日寄语的行为科学依据

每日寄语不应是整个产品中唯一一块“完全随机发挥”的内容。更合适的定位是：**一个非常轻量、情境相关、尊重自主性的 closing note / micro-nudge**。它可以保留语言创造自由，但应建立在成熟的行为科学原则上，而不是鸡汤模板。

### 12.1 Just-in-Time Adaptive Intervention：在合适的时候给低负担支持

JITAI（Just-in-Time Adaptive Intervention）研究关注如何根据当下情境，在合适时间提供恰当且低负担的支持。对 Daily Brief 的启发不是把寄语做成健康干预，而是采用同一个设计思想：**寄语应从今天这个具体日子自然长出来，而不是从固定语录库随机抽取。**

来源：
- [PMC — Just-in-Time Adaptive Interventions in Mobile Health](https://pmc.ncbi.nlm.nih.gov/articles/PMC11583291/)
- [PMC — Just-in-Time Adaptive Interventions: A Meta-Analytical Review](https://pmc.ncbi.nlm.nih.gov/articles/PMC6448257/)

适合的素材来源包括：

- 当天明显的降雨、温差、强风、酷热等生活情境；
- 当天晨报整体节奏或少量可行动信息；
- 一个很轻的观察角度或生活感受。

不要为了栏目存在而每天制造“人生意义”；没有特别值得提醒的事情时，寄语可以很轻。

### 12.2 Autonomy-supportive communication：尊重自主，避免心理逆反

Self-Determination Theory 及 autonomy-supportive communication 的相关研究强调：支持自主选择的表达通常比命令式、控制式语言更容易被接受；过度控制或道德化的提示可能触发 psychological reactance（心理逆反）。

来源：
- [PMC — Autonomy-supportive communication and psychological reactance](https://pmc.ncbi.nlm.nih.gov/articles/PMC6393822/)

对 Daily Brief 的直接含义：

- 少用“必须”“一定要”“不要再……”；
- 不要求用户保持积极、提高效率或完成某种自我改善；
- 可以提供选择、建议和可能性，但把决定权留给用户；
- 不推测用户当下情绪或心理状态。

### 12.3 Implementation intentions：把抽象建议变成轻量行动线索

Implementation intention 研究长期关注“如果 X，就做 Y”式具体行动线索如何帮助把意图转成行动。Daily Brief 不需要机械写成 if–then 句式，但可以借鉴其思想：**如果当天确实有实际情境，就给一个很小、很具体的行动桥梁。**

来源：
- [European Review of Social Psychology — Implementation intentions meta-analysis](https://www.tandfonline.com/doi/abs/10.1080/10463283.2024.2334563)

例如：

- 晚上明显转凉 → “今晚回得晚的话，出门时顺手带一件薄外套。”
- 下午有雨 → “下午还要出门的话，把折叠伞继续留在包里就行。”

不是每天都需要行动建议；没有真正有用的 cue 时，不应硬凑。

### 12.4 Positive psychology 只能作为弱参考，不应变成默认模板

感恩、积极心理等 intervention 在研究中存在一定平均效果，但通常是小效应、依赖场景和人群；心理学中的 self-affirmation 也不是简单重复“我很棒”式正能量口号，而更接近对核心价值的反思。

来源：
- [PNAS — Gratitude interventions and well-being meta-analysis](https://doi.org/10.1073/pnas.2425193122)
- [Annual Review of Psychology — Self-Affirmation Theory](https://doi.org/10.1146/annurev-psych-010213-115137)

因此 Daily Brief 不应默认输出：

- “今天也要感恩生活”；
- “相信自己，你一定可以”；
- “保持积极心态”；
- 任何伪心理咨询式判断。

### 12.5 候选生产原则

寄语可以自然落在以下几种形态之一，不需要机械轮换：

1. **Practical cue**：天气、出行、穿衣等真正有用的小提醒；
2. **Planning nudge**：非常轻的行动提示，不强求 productivity；
3. **Gentle permission**：允许按自己的节奏来，不制造效率焦虑；
4. **Curiosity / observation cue**：给一个轻微的观察角度；
5. **Light human voice**：一句自然、具体、有生活感的话。

production prompt 最终不需要加载本节研究，只需要浓缩成一条短原则：

> **每日寄语是一句低负担、尊重自主性的 closing note。优先从当天真实情境中自然产生：可提供一个具体的小提醒、行动线索、观察角度或单纯的人情味。不要强行励志、心理分析、道德化或要求用户提高效率；没有值得提醒的事情时，可以非常轻松。**

## 13. Daily Brief 的六类外部知识体系

当前专项显示，Daily Brief 不是单纯的“LLM + 新闻搜索”项目。核心产品行为至少跨越六类成熟知识领域：

1. **Agent / context engineering**：怎样让模型把有限注意力放在核心任务，怎样设计 normal path、just-in-time context、tool boundary 与 eval；
2. **Journalism / editorial practice**：选什么新闻、怎样核验、怎样解释、怎样形成一份真正的 briefing；
3. **Weather / risk communication**：怎样把天气从数字转成清楚、相关、可行动的信息；
4. **Information design / UX**：怎样控制层级、节奏、认知负担与 finishability，让读者几分钟内舒服读完；
5. **Personalization / recommender systems**：怎样使用有限、非敏感的 reader context 改善选择，而不是机械套兴趣标签；
6. **Behavioral science / psychology**：怎样设计每日寄语、行动提示和整体语气，既有帮助又尊重自主性、避免 reactance。

这些领域不是用来给 production Agent 增加六份长 policy。正确用法是：**让维护者理解成熟研究，把研究结论压缩成少量高信号判断原则；让 Agent 保留编辑和语言创造自由。**

```text
research → design principle → compact production signal
```

而不是：

```text
research → 100 条 if/else → 每天完整读取
```

## 14. 维护原则：核心行为升级前先做外部领域调研

这次质量回退暴露出一个更一般的问题：如果维护者只围绕现有仓库结构、测试和 contract 自我推演，很容易得到“工程越来越自洽、产品越来越偏离”的结果。

因此，**对会改变 Daily Brief 核心产品行为的开发 / 升级，维护 Agent 必须先完成与改动范围相匹配的外部领域调研，再提出方案。** 这是一条 maintenance / design requirement，不是 production Daily runtime requirement。

典型映射：

- 修改新闻选择、排序、摘要方式 → 先查 journalism / editorial practice / news aggregation / recommendation；
- 修改天气内容与风险表达 → 先查 weather / risk communication；
- 修改每日寄语或行动提示 → 先查 behavioral science / psychology / HCI；
- 修改 Agent prompt、context、handoff、tool 使用 → 先查 Agent / context engineering；
- 修改 reader profile、个性化和兴趣利用 → 先查 personalization / recommender systems / HCI；
- 修改整体版式、信息层级、篇幅、阅读节奏 → 先查 information design / UX / cognitive load。

### 调研要求

外部调研不等于为了形式无限搜索。维护 Agent 至少应做到：

1. 明确本次改动触及哪个专业领域；
2. 查阅高质量的一手 / 权威研究、专业机构或成熟产品实践；
3. 提炼与 Daily Brief 直接相关的少量结论，而不是复制论文；
4. 将结论沉淀到对应 issue / design 文档；
5. 再基于这些结论设计 prompt / pipeline / eval；
6. 用历史 benchmark 验证改动是否提升产品结果，而不是只验证工程 contract。

同时必须守住 consumption boundary：

> **让维护者知道得很多，让 production Agent 每次只看到真正需要知道的很少。**

论文、行业报告、完整研究笔记属于 maintenance context；production Agent 只消费经过提炼的 mission、reader brief、quality principles、当前数据和必要接口。不要把“维护前要调研”误实现成“每天日报运行前读论文”。

## 15. 补充后的结论

新闻行业强调 **curation、finishability、specific audience need、editorial voice**；气象传播强调**清楚、相关、可行动**；行为科学强调**情境相关、低负担、尊重自主、避免控制性说教**；Agent 工程强调**最小高信号上下文、按需加载、确定性工具与 eval 防回退**。Information design 和 personalization 则把这些原则组织成真正适合一个具体读者、能在几分钟内读完的产品。

这些外部成熟实践与项目自己的历史结果高度一致：9 月高质量日报的优势来自编辑选择、解释密度、读者相关性和自然人味，而 10 月的回退恰好伴随 engineering context 增长、重复检查和产品信号相对变弱。

因此 Daily Brief 的设计哲学可以进一步概括为：

> **先用成熟领域知识决定“什么叫做好”，再让工程机制保护这个结果；维护阶段广泛吸收外部知识，production 阶段只提供最小高信号 context。主线永远是为用户写出一份高质量、可靠、值得每天阅读的早间简报并送达。**

## 16. 2026-10-06 第二轮调研：补充与修正（#52 第一阶段实施前）

本节记录实施第一阶段（PR 1）前补做的外部调研。只记录对设计有直接影响的结论；
论文与报告本身属于 maintenance context，不进入 production prompt。

### 16.1 Agent / context engineering：补充证据

| 来源 | 结论 | 对 Daily Brief 的设计含义 |
|---|---|---|
| [Levy, Jacoby & Goldberg — Same Task, More Tokens (ACL 2024)](https://aclanthology.org/2024.acl-long.818/) | 同一推理任务被无关文本填充后，约 3000 token 起推理表现就明显下降，远低于模型上限 | “反正窗口够大”不是理由；normal path 的工程文字本身就是干扰物 |
| [Liu et al. — Lost in the Middle (TACL 2024)](https://aclanthology.org/2024.tacl-1.9/) | 相关信息位于开头或结尾时效果最好，位于中段显著变差 | 旧 prompt 开头是“完整读取 4 份文件 + runtime 路径”，编辑目标埋在中段；新 prompt 必须**任务与编辑标准在前**，接口在后 |
| [Jaroslawicz et al. — How Many Instructions Can LLMs Follow at Once? (2025)](https://arxiv.org/abs/2507.11538) | 同时生效的指令数越多，遵循率越低，且偏向更早出现的指令 | 每一条与当天任务无关的状态/门禁规则都在和“写好晨报”竞争遵循率 |
| [Anthropic — Prompting best practices](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/claude-4-best-practices) | 说明指令背后的动机能提高针对性；新模型对系统提示更敏感，原本防“漏触发”的强硬措辞会导致**过度触发** | Writer “写作前健康检查 + 栏目首页/聚合页视为可疑”是典型过度触发诱因（10-06 NHK 误判） |
| [Anthropic — Equipping agents with Agent Skills](https://www.anthropic.com/engineering/equipping-agents-for-the-real-world-with-agent-skills) | progressive disclosure；确定性操作交给代码（“sorting a list via token generation is far more expensive”） | 日期、星期、输出路径、config 投影、Deep Reading 去重窗口、证据结构检查、SENDABLE patch 都应脚本化 |
| [Anthropic — Building effective agents](https://www.anthropic.com/engineering/building-effective-agents) | prompt chaining 中间步骤用 programmatic gate；“add complexity only when it demonstrably improves outcomes” | Stage 1 → Stage 2 交接处应是**确定性** gate，而不是第二个 LLM 研究员 |
| [Anthropic — Demystifying evals for AI agents](https://www.anthropic.com/engineering/demystifying-evals-for-ai-agents) | 区分 regression eval 与 capability eval；评“产出”而非“路径”；LLM-as-judge 需与人工校准 | benchmark 评成品，不评 Agent 是否按步骤调用工具；第一版人工 + rubric |

### 16.2 新闻编辑：补充与一处修正

- **Reuters Institute DNR 2024 “user needs”**（[报告页](https://reutersinstitute.politics.ox.ac.uk/digital-news-report/2024/more-just-facts-how-news-audiences-think-about-user-needs)）：在 47 个市场中，受众认为最重要的具体需求是 *update me*（72%）、*educate me*（67%）、*give me perspective*（63%）；媒体被认为做得最好的是 *update me*（64% 认为做得好）。把需求重要性与媒体表现结合计算的 User Need Priority Index 中，排第一的是 *give me perspective*（7.6），其次是 *inspire me*（6.5）；*update me*（5.8）因为最基础，即使差距较小也仍是优先项。→ 晨报条目只有“发生了什么”是不够的；“为什么重要 / 背景 / 视角”不是装饰，而是受众高度重视、媒体最需要做得更好的一层。
- **Reuters Institute — Editorial Email Newsletters**（Andrew Jack, 2016）：最好的 newsletter 像策展人一样“handpick a small selection … and write a narrative around it to produce structure and meaning”；finishability 来自**限制条目数与长度**，不是把每条压成一句话。
- **NYT Morning Briefing**（Nieman Lab 2015 报道）：条目常是一两句、短段落，用**粗体导语**做 signposting，让读者一眼判断要不要细读。→ 修正 §5：短句本身不是问题；问题是“只剩事实复述”。compact item 的单位是“一个信息完整的短段落”，不是“一句话”。
- **NYT 首页的编辑-算法协作**（Nieman Lab 2024）：最大新闻仍由编辑放在顶部，个性化只作用于周围内容；“不能把个性化完全交给算法，否则只会收窄阅读面”。

### 16.3 天气风险沟通：补充

- [WMO Impact-based Forecast and Warning Services](https://reliefweb.int/report/world/wmo-guidelines-multi-hazard-impact-based-forecast-and-warning-services-part-ii-putting)：从 “what the weather will be” 转向 “what the weather will do”。
- [Gigerenzer et al. 2005, “A 30% chance of rain tomorrow”](https://www.researchgate.net/publication/7721461_A_30_Chance_of_Rain_Tomorrow_How_Does_the_Public_Understand_Probabilistic_Weather_Forecasts)：公众理解百分比本身没问题，**误解的是它指什么**（哪个时段、什么范围）。→ 降水概率必须带时段；建议应直接落到“哪个时段出门要带伞”，而不是只抄百分比。

### 16.4 信息设计：补充

- NN/g（[Concise, scannable, objective](https://www.nngroup.com/articles/concise-scannable-and-objective-how-to-write-for-the-web/)、[Inverted pyramid](https://www.nngroup.com/articles/inverted-pyramid/)）：多数用户先扫读；倒金字塔 + 可扫读的粗体标签 + 一段一意。→ 粗体标题 + 首句结论是正确结构；**高密度**来自删冗余，而不是删意义。

### 16.5 个性化：补充

- [Helberger 2019, On the democratic role of news recommenders](https://www.ivir.nl/publicaties/download/On-the-Democratic-Role-of-News-Recommenders.pdf)；[Kaminskas & Bridge 2016, beyond-accuracy objectives](https://research.ucc.ie/en/publications/diversity-serendipity-novelty-and-coverage-a-survey-and-empirical/)：只按兴趣相似度优化会损害多样性、新颖性与公共议题覆盖。→ reader context 只做**同等新闻价值下的 tie-breaker 与解释角度**，不做过滤器；Deep Reading 承担 serendipity。

### 16.6 行为科学：补充

- [Miller et al. 2007](https://onlinelibrary.wiley.com/doi/abs/10.1111/j.1468-2958.2007.00297.x)：“should / must / need” 等控制性措辞更易引发 reactance；**具体**措辞能降低 reactance。
- [Wood, Perunovic & Lee 2009](https://contextualscience.org/publications/wood_perunovic_lee_2009)：泛化的正向自我陈述对最“需要”它的人反而有害。→ 支持 §12 的结论：寄语用具体情境线索，不用励志口号。

### 16.7 对既有判断的修正

1. **“Stage 2 正常路径的 LLM Evidence Health Check 是 10 月新增的回退”——不准确。** 写作前健康检查自 2026-08-04（`487ef37`）起就存在，9 月高质量日报也是在它存在时产出的。它不是回退的唯一原因；真正变化是：它现在与约 2.5 倍的工程上下文同时常驻，且 #50 之后修复时要加载完整 research policy。取消它的理由依然成立（10-06 直接事故 + 过度触发风险 + Stage 1 已核验），但不能期待“只取消它就恢复 9 月质量”。
2. **双写不只是浪费，已经产生语义冲突。** research policy “Search progressively … stop when the target is met / Run more configured queries only when the first batch produces no adequate result” 与 Collector 的“达到目标后有限前瞻”“按 `priority_region_gap` / `high_impact_gap` 条件补搜”直接矛盾。
3. **Deep Reading 去重存在真实缺口。** `knowledge/deep_reading.jsonl` 只在周报时追加，但 Collector 规则是“jsonl 存在就用 jsonl，不存在才扫描近期日报”。在 `deep_reading.dedupe_days` 窗口内，上次周报之后的推荐从未参与去重。
4. **编辑信号占比确实很低。** 按文件/章节粗算，当前 Writer normal-path 固定读取约 56 KB，其中直接指导“怎样写好”的内容（style policy + content policy Writing 节）约 4.7 KB，**≈8%**。
