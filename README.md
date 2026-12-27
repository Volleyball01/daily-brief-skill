# Daily Brief / 每日早间简报

![Daily Brief Pipeline](assets/cover.png)

[开始使用](#第一次开始) · [工程展示（English）](docs/engineering-showcase.md) · [English](#english) · [许可](#许可)

一个让 AI Agent 每天早上替你做简报的 skill：查当地天气，核实新闻，挑一篇值得细读的文章，写成中文简报，检查通过后发到你的邮箱。

> **先有核实过的证据，再动笔；先明确批准，再寄出。**
>
> 检查只负责守住底线，目标始终是一份每天早上值得打开的简报。

它从 2026 年 6 月起用于我自己的每日早报。证据、状态和成品都是你电脑上的普通文件，随时可以查看、回顾和恢复。

- **不绑定某个 Agent 或模型。** 执行它的 Agent 需要能读写本地文件、运行脚本、搜索和打开网页；每天自动运行还需要一个定时工具。
- **Windows + PowerShell 7 是验证过的环境。** macOS / Linux 需要 Agent 协助适配，没有正式验证过。
- **能算出来的事实交给脚本。** 天气、空气质量、节气、连休由脚本取得或计算，AI 负责挑选和表达。
- **寄信是可选的。** 需要另装一个邮件工具，例如 [email-notify](https://github.com/Volleyball01/email-notify)。漂亮的版式由本仓库的 `email-theme/` 渲染（需要 Python 的 `markdown` 库）；渲染不了时退回普通版式，照常发送。

![设置窗口](assets/settings.png)

> 截图使用仓库自带的示例城市。

目前周一的时令、周四的周末活动、周日的音乐和热搜主要适配日本关西；其他地区会自动省略这些栏目，不影响天气、新闻和发送。

## 第一次开始

从 [Getting Started](docs/getting-started.md) 开始：首次安装、换机、迁移、Profile、
Settings、Doctor、部署和安全验证都有统一流程。
源码、个人配置和数据分开放：个人配置（`config_root`）和数据（`data_root`）都在仓库外，
位置记在 `~/.daily-brief/runtime.local.json`。更新或重新下载仓库不会碰到它们。

第一次初始化会复制一份[示例配置](examples/config)给你看界面。换成自己的地点之前，
正式任务会停下来提醒你，不会用示例的城市写简报或寄信。

Windows 双击 `Daily Brief 设置.cmd` 打开本地 Settings，或运行：

```powershell
pwsh -NoProfile -File "<skill_root>/scripts/settings/settings-server.ps1"
```

Settings 编辑偏好、切换 Profile、检查工程状态，并生成给自己 Agent 的部署/同步
请求。保存前校验，每次改动前自动备份，失败回滚。日常运行期间不要改配置。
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

## 参与改进

有改进欢迎提 PR，我有空会看。改动前请先运行测试：

```powershell
pwsh -NoProfile -File ./tests/run-tests.ps1 -Mode Full -Parallel
```

提交说明里的 `old-数字` 是公开前私有仓库的 PR / Issue 编号，和本仓库的编号无关。
历史提交里的地点已换成示例城市。

## English

Daily Brief is an Agent skill that prepares a Chinese morning briefing: it collects local weather, verifies news at the source, picks one article worth reading, writes the brief, and emails it only after a deterministic validator and an explicit approval state both pass.

- **Setup:** [Getting Started](docs/getting-started.md) (Chinese). Windows with PowerShell 7 is the verified platform.
- **How and why it is built this way:** [Engineering showcase](docs/engineering-showcase.md), [design decisions](docs/design-decisions.md), [validation](docs/validation.md), [editorial quality](docs/editorial-quality.md).
- Personal config and data live outside the repository. The shipped example config is refused by every formal run.

## 许可

**许可**：本项目公开源码，但不是开源软件。你可以免费用于个人学习、研究和非商业用途，也可以为自己修改。未经书面许可，不得重新发布原版或修改版，也不得用于商业或组织用途。完整条款见 [LICENSE](LICENSE)。有改进欢迎提 PR；不承诺持续维护或技术支持。

**License**: This project is source-available, not open source. You may use and modify it for your own personal, noncommercial purposes. Redistribution, commercial use and organizational use require prior written permission. See [LICENSE](LICENSE). Pull requests are welcome, but no ongoing maintenance or support is promised.

第三方数据来源见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
