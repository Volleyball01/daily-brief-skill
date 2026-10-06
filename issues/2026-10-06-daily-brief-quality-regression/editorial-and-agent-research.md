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
