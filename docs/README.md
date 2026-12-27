# 文档地图

每份文档只有一个主要角色，按任务读取；当前文档不承担历史平台快照的 authority。

| 入口 | 角色 |
|---|---|
| [README](../README.md) | 人类产品入口 |
| [SKILL](../SKILL.md) | Agent routing + core invariants |
| [Getting Started](getting-started.md) | 首次安装 / 新机器 / 迁移 / 启用 |
| [Portable runtime](portable-runtime-and-deployment.md) | 本机 authority、Doctor、适配边界 |
| [Deployment modes](deployment-modes.md) | Daily 模式、recap task handoff、desired/actual |
| [Config & Settings](config-settings-v2.md) | 配置与 Profile、迁移、Settings 的写入边界 |
| [Reading discovery vision](reading-discovery-vision.md) | 「值得读」知识发现理念、七主题讨论基准与两周试验方向（非执行契约） |
| [Research policy](daily-research-policy.md) | 什么算已核验：来源、新闻核验、时效（搜索/throttle/时间预算流程在 Collector prompt） |
| [Content policy](daily-content-policy.md) | 内容批准、Gate、发送与失败政策（Writer 仅失败路径读取） |
| [Run contract](daily-run-contract.md) | 日期、产物保护与运行摘要 |
| [Daily artifact schema](daily-artifact-schema.md) | Evidence 文件字段与数据形状 |
| [Daily status schema](daily-status-schema.md) | 运行状态 JSON 字段（脚本、Supervisor、维护） |
| [Evidence repair](evidence-repair.md) | Writer 按需的一轮有界 evidence 修复 |
| [Weather fallback](weather-fallback.md) | Collector 按需：天气脚本失败、未脚本化地点、字段仍缺、警报需核实时的搜索与 JMA 核实 |
| [Four-stage contract](four-stage-runtime-design.md) | 阶段边界与机械 Recovery 维护契约 |
| [Style policy](brief-style-policy.md) | 晨报写作与编辑标准、Polish Pass |
| [Monthly overview](monthly-recap-design.md) | Monthly/Archive 当前边界，路由执行 prompt |
| [Knowledge schema](knowledge-schema.md) | knowledge JSONL 的执行 authority、schema gate、历史迁移 |
| [Events schema](knowledge-index-mvp.md) | 一阶事件 JSONL；不改变现存 schema |
| [Weather/Reading schema](knowledge-weather-deep-reading.md) | 天气与阅读 JSONL |
| [Monthly knowledge](monthly-knowledge-design.md) | 二阶月度知识 JSONL |
| [Notification](notification-contract.md) | 回顾通知渠道与 fallback |
| [Writer worker](writer-worker-contract.md) | optional pipeline writer 契约 |
| [Local columns](local-columns.md) | 周四活动、周日音乐与热搜：Collector 与 Writer 按需读取 |
| [Script calls](../scripts/调用方式.md) | 脚本调用细节 |

真正的 task execution authority 是 [SKILL 路由的 prompt](../SKILL.md#task-routing)，
包括独立 `recap-reminder.md`；[prompt routes](../prompt/README.md) 仅列任务入口。Schema 由上述 schema 文档与现有 validators 共同约束；
knowledge JSONL 以 `scripts/lib/knowledge-schema.ps1` 为唯一执行 authority。
说明文档不另写一套执行算法。数值偏好只由 config 给出。

此次分层、模型能力取舍与整份必读链比较见 [prompt consolidation review](prompt-consolidation-review.md)，该说明不属于生产任务必读链。

## 开发与验证

`tests/test-*.ps1` 是完整 Windows 自动化入口（每项独立运行）；Node 前端测试由
对应 PowerShell wrapper 执行，需要 Node.js。日常用统一入口
[`tests/run-tests.ps1`](../tests/run-tests.ps1) 按范围分层运行，分档和覆盖关系见
[`tests/test-groups.psd1`](../tests/test-groups.psd1)：

```powershell
pwsh -NoProfile -File ./tests/run-tests.ps1 -For scripts/add-weather-extras.ps1  # 编辑中：只跑相关测试
pwsh -NoProfile -File ./tests/run-tests.ps1 -Mode Fast                           # 秒级契约/文档检查
pwsh -NoProfile -File ./tests/run-tests.ps1 -Mode Integration                    # 完成一项改动后
pwsh -NoProfile -File ./tests/run-tests.ps1 -Mode Full -Parallel                 # 发布前、大范围改动后
```

`-For` 选中源码提到该文件的测试、使用该文件的脚本的测试，以及 `Covers` 匹配的测试，
并附带全仓库检查（清单中 `Always`）；只命中全仓库检查不算匹配，此时改跑 Integration。Fast、Integration 和 `-For` 只用于迭代，不替代 Full。
任一测试失败、超时（`-TimeoutSeconds`，默认 600）或未登记进清单，入口都以非零退出；
`-ReportPath` 另存 JSON/Markdown 耗时报告（仓库内请写到已忽略的 `test-reports/`），基线见 [test timing baseline](test-timing-baseline.md)。
新增测试时在清单登记 Tier；纯计算的用例可用
[`tests/lib/invoke-inproc.ps1`](../tests/lib/invoke-inproc.ps1) 在同一进程内调用脚本，
每个脚本保留少量真实子进程的端到端用例。Settings UI/server 测试在临时 config、
runtime、data 上运行，不发真实邮件；浏览器 smoke 同样应使用 scratch config。
文档、路径和 Getting Started 的结构/命令检查见
[documentation test](../tests/test-documentation.ps1)。
自动契约检查不能证明真实 Agent 会遵守语义，也不能证明外部任务已启用。
归档冲突、INDEX 刷新、ISO 周补跑、无发送 reminder 预览的语义应按 prompt 人工复核。

## 历史与记录

[docs/design-decisions.md](design-decisions.md)、[validation.md](validation.md)、
[editorial-quality.md](editorial-quality.md) 是写给外部读者的工程说明（英文），
[engineering-showcase.md](engineering-showcase.md) 是它们的入口。
`issues/` 只保留两份有参考价值的设计记录；文中的 `#数字` 是公开前旧私有仓库的编号，
提交说明里写作 `old-数字`。早期平台快照、一次性报告和个人配置没有收录。
用户未跟踪草稿属于用户，不属于本仓库发布内容。
