# #52 第一阶段（PR 1）：change map 与实施拆分

> 本文件是第一阶段的设计与验收记录。研究依据见 [editorial-and-agent-research.md §16](editorial-and-agent-research.md#16-2026-10-06-第二轮调研补充与修正52-第一阶段实施前)。

## 1. 设计原则（研究 → 原则 → production 信号）

| 研究结论 | 设计原则 | production 中实际出现的信号 |
|---|---|---|
| 最小高信号上下文；输入变长推理即下降；指令越多遵循率越低 | normal path 只给当天任务真正需要的内容 | Collector / Writer 各自一份 prompt + 一份短政策 + 一个 stage context JSON |
| Lost in the middle；指令说明动机效果更好 | 任务与编辑标准放在 prompt 最前，接口放最后 | 两个 prompt 都以「你在为谁做什么、什么叫好」开头 |
| 确定性操作交给代码；chain 中间用 programmatic gate | 日期、路径、config 投影、去重窗口、证据结构检查、SENDABLE 状态写入全部脚本化 | `resolve-stage-context.ps1`、`finalize-daily-brief.ps1` |
| 新模型对强硬检查指令过度触发 | 已核验 evidence 默认受信任，只有确定性信号才触发 repair | Writer 读取 `evidence.status`，不再做主动健康检查 |
| user needs：受众同样重视 educate / perspective；priority index 中 give me perspective 排第一 | concise but substantive | 每条：发生了什么 + 关键事实 + 为什么今天值得知道 +（有则）接下来看什么 |
| 编辑判断不能在交接中丢失 | Collector 把选择理由交给 Writer | 新闻 evidence 可选字段 `why_it_matters` |
| impact-based forecasting；概率需要参照物 | 天气写“对今天出门意味着什么” | 时段降水 → 具体建议；无风险不制造风险 |
| 个性化应是 tie-breaker，不是过滤器 | 重大公共新闻优先于兴趣标签 | `reader` 由 config 派生，只用于同等价值下的取舍与解释角度 |
| reactance、泛化正向陈述有害 | 寄语是低负担、尊重自主的具体线索 | style policy 一条寄语原则 |

## 2. 十项既有判断的核验结果

| # | 判断 | 结论 | 证据 |
|---|---|---|---|
| 1 | 固定 runtime context 相对 9 月显著膨胀，增量主要是工程知识 | **成立** | `fd20591`（9 月生产版本）Collector ≈24.2 KB / Writer ≈22.4 KB；`0ccedb8` ≈57.0 KB / ≈56.1 KB；Writer 中编辑写作指导约 8% |
| 2 | repository authority 与 runtime context 混淆 | **成立** | prompt 首行即“完整读取”多份 authority；schema 文件需自我声明“完整读取不等于执行所有阶段职责” |
| 3 | Collector runtime 与 research policy 双写 | **成立，且已冲突** | 搜索预算/停止规则互相矛盾，见研究文档 §16.7 |
| 4 | Stage 2 正常路径重复 LLM 健康检查 | **部分成立** | 检查自 8 月存在，不是 10 月新增；但它是 10-06 的直接原因，且现在叠加了更大上下文 |
| 5 | Writer 应信任已通过 contract + deterministic validation 的 evidence | **成立，但前提缺失** | 当前没有任何确定性 evidence 检查；PR 1 必须**同时**补上，否则“信任”就是盲信 |
| 6 | short ≠ 高质量 | **成立** | content policy “Keep news summaries short”、模板“一句自然中文”；RISJ user needs（priority index 中 give me perspective 排第一）|
| 7 | 交接应保留编辑理由 | **成立** | news evidence 无理由字段；Collector 的排序判断在交接时全部丢失 |
| 8 | 确定性机制退出 LLM 注意力 | **成立** | 10-06 `brief_path` 事故即 LLM 手写状态 patch |
| 9 | 不新增 daily Quality Reviewer | **成立** | 增加复杂度应以可证明改善为前提；质量保护放开发期 benchmark |
| 10 | 9/29 作为参考但不模仿措辞 | **成立** | 历史日报不在仓库中；benchmark 只用 rubric 对照能力，不做模板 |

## 3. Change map：每类内容去哪里

### Stage 1 Collector

| 内容 | 之前 | 之后 |
|---|---|---|
| 任务、读者、编辑选择标准 | 几乎没有（只有排序维度） | **MUST READ**：`collector-runtime.md` 开头 |
| 搜索/核验/排序/停止/替换/扩容算法 | collector-runtime + research policy 双写 | **MUST READ**：仅 `collector-runtime.md`（唯一 production authority） |
| throttle / 429 | research policy | **MUST READ**：`collector-runtime.md` 紧凑版 |
| time budget 解释（Four mechanisms / Phase guardrails / No invented budgets） | research policy ≈3 KB | **SCRIPT**：stage context 直接给出 `time_budget.cutoffs`（null = 不限时），prompt 一段 |
| 来源与核验标准、时效分类 | research policy | **MUST READ**：瘦身后的 `daily-research-policy.md`（只定义“什么算已核验”，Collector / repair / rescue 共用） |
| evidence 文件形状 | artifact schema（与 status schema 混在一起） | **MUST READ**：`daily-artifact-schema.md` 只保留 evidence |
| status schema / gate / delivery / recovery 字段语义 | artifact schema，Collector 完整读 | **MAINTENANCE / Supervisor**：新 `daily-status-schema.md` |
| 日期、时区、证据目录 | run contract + prompt 文字 | **SCRIPT**：stage context `date` / `weekday` / `paths` |
| 完整 config（≈17.9 KB，含 status/reviewer/cleanup/recap…） | 完整读取 | **SCRIPT**：stage context `config` 只投影 collector 需要的键（键名不变） |
| Deep Reading 去重 | 读完整 append-only jsonl；jsonl 存在时不扫描近期日报 | **SCRIPT**：stage context `deep_reading_recent`（窗口内 jsonl ∪ 近期日报 ∪ 已归档日报） |
| run contract（Run Summary、Out of scope） | 完整读取 | **ON DEMAND**：手动/失败时；Supervisor rescue |
| 模板 | “可读取” | 不读 |

### Stage 2 Writer/Sender

| 内容 | 之前 | 之后 |
|---|---|---|
| 任务、读者、产品标准 | 一句“发生了什么 + 为什么值得关注” | **MUST READ**：`writer-sender-runtime.md` 开头 + `brief-style-policy.md` |
| 写作/编辑风格（新闻、天气、今日值得读、寄语、外语、Polish） | style policy + content policy Writing 节 | **MUST READ**：`brief-style-policy.md` 成为唯一写作 authority（Polish 仍为 §5） |
| 主动 LLM Evidence Health Check | 每天执行 | **删除**；改为 **SCRIPT**：stage context `evidence.status` + `issues[]` |
| Evidence Repair 流程 | 常驻 writer prompt；修复时再读完整 research policy | **ON DEMAND**：`docs/evidence-repair.md`，仅 `evidence.status=ANOMALY` 时读取 |
| post-write / validator 参数 / Brief-vs-Evidence 核对 / SENDABLE patch / send-if-ready | prompt 内 ≈5 KB 手工步骤与字段 | **SCRIPT**：`finalize-daily-brief.ps1 -Mode Check|Approve` |
| P0/P1 自检清单 | content policy（≈3 KB 问句版） | **MUST READ**：writer prompt 紧凑版（唯一 authority；Supervisor 引用它） |
| gate 语义、delivery_allowed、故障报告、故障邮件 | content policy，完整读取 | **ON DEMAND**：只有失败路径读取 `daily-content-policy.md` |
| status schema、run contract、research policy、完整 config | 完整读取 | 不读（config 由 stage context 投影） |

## 4. 保留的工程保障

- validator 仍是硬门禁，send-if-ready 仍重新验证全部门禁并重跑 validator；
- `update-daily-brief-status.ps1` 的 `brief_path` / `email_sent` 守卫不变；
- 原子写入、`evidence_written`、Collector Case A/B/C 失败交接不变；
- Mandatory Chinese Polish Pass、P0/P1 自检、bounded repair、Stage 3 升级路径不变；
- Supervisor / Recovery / Full Run 的权限与门禁不变，只更新引用。

## 5. 副作用与兼容风险

| 风险 | 缓解 |
|---|---|
| 新增两个脚本在 Agent 平台上的调用失败 | 与 `resolve-runtime.ps1` 相同调用方式与 `-OutFile` 兜底；失败即 `RUNTIME_CONFIG_ERROR` 停止，不猜测 |
| 确定性 evidence 检查漏掉 LLM 过去能发现的语义问题 | Collector 的核验标准不变；Writer 保留“同一条目字段自相矛盾”这一窄口子；Stage 3 rescue 不变 |
| 确定性检查误报导致不必要 repair | 只检查结构与明确形态（非 http(s)、站点首页、搜索页、重复 URL、`verified≠YES`），不判断域名可信度 |
| finalize 的 Brief-vs-Evidence 比对比 LLM 轻量核对更严格 | 比对规则与原文一致（新闻 URL 全部出现、DR 有则必现、无则固定文案）；失败时给出缺失项，Writer 修一次 |
| `why_it_matters` 被 Writer 直接照抄 | 字段定义为编辑理由而非正文，style policy 明确“用自己的话、按当天组合取舍” |
| 旧状态/历史 evidence 不含新字段 | 新字段全部可选；检查只针对必需字段 |

## 6. 实施拆分

- **PR 1（本 PR）**：恢复产品目标 + 缩减 Stage 1 / Stage 2 normal-path runtime context（上表全部）。
- **PR 2**：Collector 侧确定性收尾——evidence 原子写入脚本 + collector status patch 脚本；“低于 `news.count_target`”更细的降级语义（数量下限已在本 PR 统一，见 §9）（区分真实候选不足与采集失败，Writer repair 删条后低于下限时升级而不是静默变短）。
- **PR 3**：开发期 editorial benchmark 落地——固定 evidence 夹具 + rubric 打分表 + 运行记录模板（人工 / LLM 辅助，离线，不进入 production）；可选 `reader.brief` 用户配置（需 Settings UI 支持）。

## 7. 验收记录

见下文「8. PR 1 实测」。

## 8. PR 1 实测

### 8.1 Normal-path 固定上下文（UTF-8 字节；中文约 3 字节/字）

| | 9 月生产版本 `fd20591` | 改造前 `0ccedb8` | 本 PR |
|---|---:|---:|---:|
| **Collector** 固定指令 | ≈24.2 KB | 57.2 KB（prompt 16.4 + run contract 2.3 + research 11.7 + schema 8.9 + 完整 config 17.9） | **22.0 KB**（prompt 13.9 + research 3.3 + evidence schema 4.9） |
| Collector 运行时 JSON | resolver | resolver 3.2 KB | stage context 6.7 KB（含 config 投影 + 去重窗口；不再读 17.9 KB config） |
| **Collector 合计** | — | **≈60.4 KB** | **≈28.8 KB（−52%）** |
| **Writer** 固定指令 | ≈22.4 KB | 56.9 KB（prompt 13.5 + run contract 2.3 + content 9.6 + schema 8.9 + style 3.9 + 完整 config 17.9 + 模板 0.7） | **14.7 KB**（prompt 7.5 + style 6.5 + 模板 0.8） |
| Writer 运行时 JSON | resolver | resolver 3.2 KB | stage context 2.2 KB（含 evidence 检查结果） |
| **Writer 合计** | — | **≈60.0 KB** | **≈16.9 KB（−72%）** |
| Writer 中“怎样写好”的编辑信号占比 | — | ≈8% | **≈44%**（style policy + 任务节） |

按需（不在正常路径）：`docs/evidence-repair.md` 2.4 KB（仅 ANOMALY）、`docs/daily-research-policy.md` 3.3 KB（repair/rescue）、`docs/daily-content-policy.md` 7.0 KB（仅失败路径）、`docs/daily-run-contract.md` 2.4 KB（手动/失败）、`docs/daily-status-schema.md` 4.8 KB（脚本/Supervisor/维护）。

读取链确实变短，而不是把内容换了文件：被移走的 ≈38 KB（Collector）/ ≈43 KB（Writer）中，完整 config、状态 schema、门禁/发送语义和 throttle/时间预算解释改由脚本确定性给出或执行；Evidence Repair 与失败政策改为按需；研究政策删去与 Collector 双写且互相矛盾的流程部分。`tests/test-prompts-contract.ps1` 新增预算守卫（Collector ≤ 26 000、Writer ≤ 18 000 字节，约 15–20% 余量）与读取链断言，防止再次膨胀。

### 8.2 测试

- 新增 `tests/test-stage-context.ps1`（10 个场景）：日期/星期/路径/config 投影、time budget 解析、Deep Reading 去重窗口（索引 ∪ 近期日报 ∪ 归档）、evidence OK/ANOMALY/UNUSABLE/MISSING（含 `news.web.nhk` 不被误判）、finalize Check/Approve、`brief_path` 持久化、发送、`DELIVERY_DISABLED_BY_CONFIG`、runtime 失败关闭。变异检查：让 URL 检查把 `*.nhk` 视为可疑，测试即失败。
- 当前 Linux / pwsh 7.6 云环境：`tests/` 下 27 个 PowerShell 测试中可运行的 26 个全部通过（含内部调用 Node 的 settings / config 测试）。`test-weekly-paths.ps1` 硬编码 `pwsh.exe`，只能在 Windows 上运行，在未修改的 main 上同样受此限制，与本 PR 无关。
- 修复了 validator 的既有缺陷：“今日值得读”相关错误与三条自检警告使用中文弯引号/直引号，PowerShell 把它们当作字符串定界符，导致错误信息恒为空；finalize 的“按输出修复一次”依赖这些信息。

### 8.3 对照 `quality-benchmark.md`（静态对照，非线上 A/B）

历史日报不在仓库中，本 PR 无法用同一 evidence 重跑旧/新 pipeline 并评分；以下是 production 信号层面的对照，真实效果需按 benchmark §8 用固定 evidence 离线重跑（PR 3）并观察数日运行。

| 维度 | 改造前 production 信号 | 本 PR 的 production 信号 |
|---|---|---|
| Curation | 只有核验后的排序维度；无“为谁、为什么” | Collector §1：读者开始一天前真正值得知道什么、新进展/影响/长期意义/组合平衡；reader 只作 tie-breaker |
| Explanation | “再用一句自然中文点出为什么值得关注”；content policy “Keep news summaries short” | 短段落：发生了什么 + 关键事实 + 为什么今天值得知道 + 下一步；`why_it_matters` 从 Collector 交接 |
| Relevance | 无读者信息（Writer 侧） | `reader`（所在地、关注地区、兴趣）由 config 派生，只影响取舍与解释角度 |
| Density | “短” | concise but substantive：删冗余不删意义，给出正反例 |
| Coherence | 栏目规则散在 3 个文件 | 天气 / 今日值得读 / 寄语的职责在同一份 style policy |
| Finishability | 无明确目标 | “几分钟读完、比只看标题多理解一层” |
| Trust（底线） | Collector 核验 + Writer 二次 LLM 健康检查 | Collector 核验标准不变；确定性 evidence 检查 + finalize 的 brief-vs-evidence 机械核对（10-06 那种“新闻被删到只剩 3 条”会在 evidence 层被点名而不是被静默删减） |
| 天气 | 字段填充 | impact-based：哪个时段、要不要带伞、温差、风险；无风险不制造风险 |
| 寄语 | “温暖、具体、实用，避免鸡汤” | 低负担、尊重自主、具体情境线索；避免命令式与口号（reactance / 正向陈述研究） |

### 8.4 已知风险与后续

- 本 PR 未在真实 Agent 平台上运行；首次上线后应观察 2–3 天：运行时长、新闻条数、`evidence.status` 分布、是否出现不必要的 repair。
- `why_it_matters` 依赖 Collector 实际写入；缺失时 Writer 行为与改造前相同（不报错）。
- Collector 的状态 patch 与原子写入仍由 LLM 执行（PR 2 脚本化）。
- 新闻数量 contract 已在本 PR 统一（见 §9）；“真实候选不足 vs 采集故障”的更细区分留待观察期后再定。
- 可选 pipeline writer（`writer_pipeline.mode=pipeline`，当前未启用）的 worker 契约未同步新的编辑标准。

## 9. Merge 前审查修正（同一 PR）

### 9.1 新闻数量：一个 contract

原状态互相冲突：config `news.count_min=0`、content policy “publish fewer items, including zero”、Collector “甚至为零”，而确定性检查把 0 条判为 UNUSABLE、1–3 条只记 note。

最终语义（唯一来源是 config）：

- **下限 floor** = `news.count_min`（`news.allow_fewer_if_unverified=true` 时），否则 = `news.count_target`。
- `news.count_min` 改为 **2**（canonical config 与三个 profile 同步）；共享配置规则 `news-count-min` 的最小值改为 **1**，零新闻在配置层就不是合法设置。
- **≥ `count_target`**：正常。**floor ≤ n < target**：合法但降级，`evidence.status=OK` 并附 note，照常发送，不凑数、不降低核验标准。**n < floor**：`NEWS_BELOW_MIN` → `UNUSABLE` → Writer BLOCKED → Supervisor rescue；rescue 仍达不到 floor 则生成故障报告，不发送。
- 取 2 的理由：目标为 4 时，2 是一半；历史上质量回退的 10-06 仍有 3 条（合法降级）；以 `news.preferred_sources` 的覆盖面，核验后不足 2 条几乎只会是采集或修复故障，交给 Stage 3 比发送"只有一条要闻的晨报"更符合产品目标。该值是用户可在 Settings 中调整的偏好。
- 一致性：`daily-content-policy.md` Failure Policy、Collector §5、Writer、`evidence-repair.md`、research policy 第 11 条、`Test-DailyBriefEvidence` 与 `finalize-daily-brief.ps1`（防御性重复检查）全部引用同一个 floor（`Get-DailyBriefNewsFloor`，只读 config）。
- 兼容：历史配置（legacy pair 与 v2 布局）中的 `news.count_min=0` 由 `scripts/migrate-config.ps1` 提升为 1（新 contract 允许的最小值，最接近原“可靠来源允许多少就多少”的意图），并在 migration 报告中写明；v2 路径只改这一个值并解析回验，其余内容不变。手工把当前配置设为 0 会被 `validate-config` / Settings 以规则 `news-count-min` 拒绝，Writer 的 stage context 也会 fail closed（`RUNTIME_CONFIG_ERROR`），与其他无效偏好一致。
- 未改动：`validate-daily-brief.ps1` 仍是与 config 无关的结构 validator，保留“说明本次没有可核验新闻”的格式分支；数量 floor 由 finalize（Writer）和 content policy（Supervisor）执行。

### 9.2 确定性 evidence 检查覆盖的必需字段

- 天气（每个地点）：`weather`、`high_temp`、`low_temp`、`precipitation`、`warning`、`umbrella_advice`、`sources`（非空）；地点数量与顺序与 `weather.locations[]` 一致。
- 新闻（每条）：`title`、`summary`、`source_name`、`url`、`published_at`、`region`、`supporting_fact`、`verified=YES`；URL 为具体页面（非站点首页 / 搜索页）、无重复；数量 ≥ floor。
- Deep Reading（`item` 非 null 时）：`title`、`source_name`、`url`、`published_at`、`article_type`、`reason`、`use_case`、`verified=YES`；URL 结构检查。
- 文件层：四个核心文件存在且可解析、日期一致、`collector_status≠FAIL`。

缺失字段为 `ANOMALY`（一轮有界 repair）；Writer 不为补模板字段自行猜测。

### 9.3 预算守卫

实测 Collector 22.3 KB / Writer 14.8 KB，原阈值 24 000 / 16 000 只剩约 7% 余量。调整为 26 000 / 18 000（约 15–20% 余量）：一段真正有用的编辑信号不会机械失败，而回到改造前 ≈57 KB 的膨胀仍会立刻失败。

### 9.4 未处理（按维护者决定）

可选 pipeline writer（`writer_pipeline.mode=pipeline`，当前生产为 `inline`）属于遗留设计，本 PR 不同步其 worker 契约。
