# Daily Brief

Daily Brief 是可移植、vendor-neutral 的 Agent skill：收集当地天气、核验新闻，
推荐值得细读的文章，生成中文早间简报，通过确定性校验后按设置发送邮件。
文件、证据和状态保留在自己的数据目录，方便检查、回顾与恢复。

Core 不要求某个 Agent 或模型。**Windows + PowerShell 7 是已验证参考实现**；
macOS / Linux 目前需要 Agent 协助适配，不宣称已正式验证。执行 Agent 需要
持续访问本地文件、运行脚本、搜索和打开网页；自动运行还需要外部 scheduler，
邮件发送需要本机邮件工具。邮件的 HTML 版式由本仓库的 `email-theme/` 渲染
（需要 Python 的 `markdown` 库），邮件工具只负责发送；渲染不了时退回普通版式照常发送。

## 第一次开始

从 [Getting Started](docs/getting-started.md) 开始：首次安装、换机、迁移、Profile、
Settings、Doctor、部署和安全验证都有统一流程。
Skill 源码与数据分离，`data_root` 必须在仓库外。本机工具路径存于机器级
`~/.daily-brief/runtime.local.json`，不放进 config 或 Profile。
Windows 双击 `Daily Brief 设置.cmd` 打开本地 Settings，或运行：

```powershell
pwsh -NoProfile -File "<skill_root>/scripts/settings/settings-server.ps1"
```

Settings 编辑偏好、切换 Profile、检查工程状态，并生成给自己 Agent 的部署/同步
请求。保存前校验，写入前备份，失败回滚。日常运行期间不要改配置。
见 [config 与 Settings](docs/config-settings-v2.md)。

## 选择运行方式

- **分阶段**：Collector 收集证据，Writer/Sender 写作、校验和发送；两者必需。
  Supervisor 有条件救援、Recovery 机械恢复，推荐但可选。四阶段是 Windows 参考部署。
- **一次完整运行**：有能力的 Agent 在同一任务完成收集与写作，使用相同证据、
  状态和门禁。这是另一官方契约，目前不宣称已在生产验证。

按能力、成本和平台任务限制选择，见 [部署与 Agent handoff](docs/deployment-modes.md)。
部署只使用该文档的 [canonical scheduler template](docs/deployment-modes.md#scheduler-task-contract)；入口绝对路径用于定位 skill，平台 workspace 可与 skill 仓库不同。
config 的时间和开关是 **desired state**；实际任务是否存在、启用、执行必须到
外部平台检查。仓库、历史快照和 Doctor 都不能证明真实调度状态。

## 定期回顾与知识

Weekly / Monthly / Archive 推荐开启，也都可以关闭。Settings「定期回顾」可分别
选择 `scheduled` 自动运行或 `reminder` 邮件提醒后手动运行；关闭后手动启动也退出。
提醒时间不是执行时间。提醒独立于 Daily 自动发送开关，需要 runtime 邮件工具。
周回顾支持 ISO 周补跑；月回顾支持已归档月份读写，晚写回顾刷新 INDEX。
月回顾只在月回顾和归档都启用且都自动运行时受归档前派生截止时间约束。
从 [SKILL 任务路由](SKILL.md) 或 [prompt 入口索引](prompt/README.md) 进入执行 prompt。知识索引为 append-only JSONL：
周回顾写一阶知识，月回顾写独立二阶知识。

## 检查与故障入口

```powershell
pwsh -NoProfile -File "<skill_root>/scripts/validate-config.ps1"
pwsh -NoProfile -File "<skill_root>/scripts/doctor.ps1"
```

Doctor 区分正常、需要注意、无法确认、异常，overall 仅汇总 required checks。
**任何 recap 使用 reminder，还必须运行**：

```powershell
pwsh -NoProfile -File "<skill_root>/scripts/resolve-runtime.ps1" -Stage reminder
```

当前 Doctor email 检查只跟随 Daily 自动发送开关，单独通过 Doctor 不能证明
reminder 就绪。首次验证使用 scratch / no-send，不要求发送真实测试邮件。
校验未通过绝不发送正式简报；发送失败保留内容批准状态供后续恢复。

| 需要了解 | 文档 |
|---|---|
| 安装 / 换机 / 迁移 / 启用 | [Getting Started](docs/getting-started.md) |
| 本机 runtime / Doctor / 适配 | [Runtime architecture](docs/portable-runtime-and-deployment.md) |
| 模式 / 外部任务同步 | [Deployment modes](docs/deployment-modes.md) |
| 配置 / Profile / 迁移 | [Config & Settings](docs/config-settings-v2.md) |
| Agent 执行入口 / 不变量 | [SKILL](SKILL.md) |
| Schema / 内容政策 / 测试 / 历史边界 | [文档地图](docs/README.md) |

本仓库不集成 scheduler vendor，不会因保存 config 自动启用真实任务。
