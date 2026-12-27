# Getting Started

首次安装、新机器、迁移和正式启用的统一入口。先完成本地验证，再由用户决定
外部任务何时启用。此流程不要求发送真实测试邮件。

## 1. 获取源码，确定目录

```powershell
git clone https://github.com/Volleyball01/daily-brief-skill.git
```

已有安装先检查本地改动再更新；不要用强制重置覆盖自己的配置或草稿。
下文 `<skill_root>` 是仓库绝对路径，`<data_root>` 是现有 runtime contract 的数据路径角色，须在仓库外。
平台 workspace/working directory 可等于或不同于 `<skill_root>`；这些是 [path roles](portable-runtime-and-deployment.md#path-roles)，不要求新建第三个目录。
执行前替换占位符；Windows 使用 PowerShell 7 (`pwsh`)，不是 Windows PowerShell 5。
这两个目录必须分离。数据目录承载月份、status、evidence、knowledge、archive；
个人配置（偏好、Profile 的地点和时区）放在仓库外的 `config_root`，默认是
`~/.daily-brief/config/`；本机 runtime 保存数据、个人配置和邮件工具的位置。

## 2. 检查系统和依赖

Core vendor-neutral，不要求指定 Agent 产品。选择具有持久文件访问、读取仓库、
执行本地脚本、搜索并打开网页能力的 Agent；自动运行另需 scheduler/automation。
邮件和桌面通知按所选模式准备。Windows + PowerShell 7 是 verified reference；
macOS / Linux 是 Agent-assisted adaptation，目前不宣称正式验证。非 Windows
按 [适配契约](deployment-modes.md#6-non-windows-adaptation-contract) 先核对能力。

```powershell
pwsh -NoProfile -Command '$PSVersionTable.PSVersion'
```

Node.js 用于 Settings 前端自动化测试，不是日常 Agent 研究能力的替代品。
无需默认读取全部仓库：人类从本指南开始，Agent 从 [SKILL](../SKILL.md) 进入任务。

## 3. 初始化本机 runtime

新安装由用户/维护 Agent 执行一次：

```powershell
pwsh -NoProfile -File "<skill_root>/scripts/init-runtime.ps1" -DataRoot "<data_root>" -CreateDataRoot -NoEmail -NonInteractive
```

该命令创建数据目录和机器级 runtime，并把 `examples/config` 复制成你的个人配置
（可用 `-ConfigRoot` 换位置）。示例配置只用来看界面和学习：在你切换到自己的环境
之前，正式任务会报 `RUNTIME_CONFIG_ERROR` 停下，不写作也不发信。`-NoEmail` 表示尚未配置邮件工具，
**不等于关闭 config 的自动发送**。先在 Settings 关闭 Daily 自动发送，验证阶段
不要启动 sender 或正式日常任务。若使用发送或提醒，应将上面 `-NoEmail` 替换为
`-EmailCommand "<email_command>"`，工具路径必须真实存在；配置工具不会发送邮件。
邮件凭据由外部工具管理，不写进仓库、Profile 或 runtime。

默认 authority 是 `~/.daily-brief/runtime.local.json`；显式绝对路径环境变量
`DAILY_BRIEF_RUNTIME_CONFIG` 优先且没有 fallback。已有文件一致时报告 UNCHANGED；
更改已有配置需显式 `-Update` 并保留备份。
已初始化的机器如果个人配置丢失、损坏或校验失败，正式任务会停止并说明原因；init
也不会用示例重建它，请从备份恢复（设置窗口每次改动前的版本在 `<config_root>-backups`）。
日常任务只 resolve，不反复 init。详情见 [runtime 架构](portable-runtime-and-deployment.md)。

## 4. 选择或创建 Location Profile

先打开设置窗口（第 5 步），在「日常设置 → 当前环境」新建自己的环境，填好时区和
地点，再切换过去。环境 ID 不能以 `example-` 开头，这个前缀留给自带的示例。
示例环境 `example-osaka`、`example-shanghai` 可以随后删除。

Profile 位于 `<config_root>/profiles/`，每个目录包含完整 canonical snapshot。
也可以在日常运行窗口外用命令切换：

```powershell
pwsh -NoProfile -File "<skill_root>/scripts/switch-profile.ps1" -Profile <id>
```

由 Agent 代建时，从完整有效 snapshot 复制，仅调整 `profile.*`、`timezone`、
`validator_timezone_id`、`weather.locations[]`；其他共享偏好保持相同。校验后再切换，
不手工拼一个缺字段的 config，不把机器路径写进 Profile。

## 5. 打开 Settings

Windows 双击仓库根目录 `Daily Brief 设置.cmd`，或：

```powershell
pwsh -NoProfile -File "<skill_root>/scripts/settings/settings-server.ps1"
```

本地窗口仅监听 loopback。

## 6. 配置 Daily Brief

设置地点、时区、新闻数量/地区/来源、Deep Reading、
日常时刻、发送偏好；工程状态页检查环境，部署页生成 handoff。共享字段同步所有
Profile，地点等字段仅同步 active Profile。保存前审阅，备份和校验由 Settings 完成。
在 `schedule.collector` 至整个 `schedule.recovery` 分钟内不编辑；不要并发切换 Profile。

## 7. 验证 config、runtime 与 Doctor

```powershell
pwsh -NoProfile -File "<skill_root>/scripts/validate-config.ps1"
pwsh -NoProfile -File "<skill_root>/scripts/resolve-runtime.ps1" -Stage collector
pwsh -NoProfile -File "<skill_root>/scripts/resolve-runtime.ps1" -Stage writer
pwsh -NoProfile -File "<skill_root>/scripts/doctor.ps1"
```

config validator 应 PASS；resolver 应退出 0，data_root 和 config.brief
都应在 repo 外。退出 2 / RUNTIME_CONFIG_ERROR 必须停止修复，
不能猜路径或创建替代目录。Doctor 的 attention/unknown 需读具体项；overall 不证明
邮件送达、网页搜索或外部任务就绪。

**任一 recap 使用 `trigger=reminder` 时，必须额外检查**：

```powershell
pwsh -NoProfile -File "<skill_root>/scripts/resolve-runtime.ps1" -Stage reminder
```

当前 Doctor email 检查仅跟随 Daily `send_if_ready.enabled`；关闭 Daily 发送时，
Doctor 可能说不需要邮件工具，但 reminder 仍然需要。不要声称 Doctor 单独证明
reminder readiness。resolver 只检查工具配置/可见性，不发送邮件，也不证明送达。
提醒的“只预览”仍需邮件工具，可能创建随后清理的临时文件。

## 8. 选择 Daily deployment mode

- 分阶段：**Collector + Writer/Sender 必需**；Supervisor 内容救援、Recovery 机械
  恢复推荐可选。Windows 参考配置采用四阶段，不把四个任务都描述为强制。
- Full Run：一个有足够能力的 Agent 从 `prompt/full-run.md` 完成同样收集、写作、
  状态与门禁；推荐保留 Recovery，可选 Supervisor。这是官方契约，生产运行尚未验证。

配置不选择某个平台或模型。任务定义见 [部署模式](deployment-modes.md)，执行规则
见 [SKILL 路由](../SKILL.md)。先生成可审阅任务方案，尚不启用外部任务。

## 9. 配置 Weekly / Monthly / Archive desired state

Settings「定期回顾」中分别检查 enabled、trigger、schedule，时间采用 canonical
config 时区。三项默认推荐开启，也允许关闭。

| 选择 | 含义 |
|---|---|
| scheduled | 平台到时执行对应 recap/archive prompt |
| reminder | 到时执行 recap-reminder，发一封提醒；用户之后手动执行实际任务 |
| enabled=false | 无运行、无提醒，手动启动也退出 |

缺省 trigger 兼容 scheduled；null、未知值、大小写变体无效，不靠 Agent 猜。
Monthly deadline **仅当 monthly/archive 都启用且都 scheduled** 才存在，为配置归档
时刻减 10 分钟，写盘前重查。归档关闭或任一 reminder 都无该 deadline。

Weekly 默认当前 ISO 周，可手动指定 Sunday 不晚于今天的 `YYYY-Wxx` 补跑；输出
位于 Sunday 的月份，包括已经归档的目录。Monthly 处理上个自然月；output 没有
正式日报而 archive 有时读写 archive，两边都有则停止报告冲突。晚写刷新 INDEX，
已归档月份不重复移动或重命名。这些规则直接读对应 prompt，不另建调度/知识规则。
Reminder 不生成回顾、写知识或移动目录；其邮件独立于 Daily 自动发送开关。

## 10. 审阅 scheduler handoff / sync

先复制部署页 Daily 模式请求给自己的 Agent，再单独审阅「同步定时任务」中的
Weekly/Monthly/Archive。首次部署请求侧重 Daily，不能假设自动部署所有长期任务。
Agent 必须先检查当前平台任务的实际时间、时区、开关与入口；无法读取就明确“无法确认”。
config 保存的是 desired state，历史快照不是 actual state。

每项 recap 由一个平台入口覆盖：scheduled 指向执行 prompt；reminder 指向
`prompt/recap-reminder.md` + task weekly/monthly/archive；月报与归档满足条件时可选 task=monthly-maintenance，合并条件与互斥 task diff 见 [Deployment modes](deployment-modes.md#optional-combined-monthly-reminder)。切换模式替换旧入口，
避免提醒和执行并存；关闭时暂停/删除实际入口。任务只引用 prompt 和 config，
不嵌入规则、机器数据路径、邮箱或固定时间。只使用 [canonical scheduler template](deployment-modes.md#scheduler-task-contract)：入口绝对路径用于 bootstrap，其他路径仍由入口、config 和 resolver 决定。
Agent 有平台控制能力且变更已获授权时应直接创建/同步并回读；否则输出同样的人工 task spec，标明 actual state 未验证。
回读核对名称、enabled、schedule/timezone 和实际 task prompt，确保正文未扩写；平台支持时还核对 workspace/working directory 与 model/agent assignment。
本仓库没有自动同步 scheduler 的命令。见 [handoff](deployment-modes.md#5-agent-handoff)。

## 11. 安全验证

首次验证优先运行自动测试的 scratch 环境（使用临时 config/data 和 fake 邮件工具）：

```powershell
pwsh -NoProfile -File "<skill_root>/tests/test-runtime-paths.ps1"
pwsh -NoProfile -File "<skill_root>/tests/test-settings-ui.ps1"
pwsh -NoProfile -File "<skill_root>/tests/test-settings-server.ps1"
pwsh -NoProfile -File "<skill_root>/tests/test-config-v2.ps1"
```

检查 Settings Profile/时间/trigger 显示和 handoff 是否符合意图。提醒可明确要求
“只预览/测试”：按 reminder prompt 步骤 1–4 看标题与正文，跳过发送。
如需 Agent 端到端演练，使用独立 scratch repo/config/data、模拟工具并关闭
`send_if_ready.enabled`，审查所执行命令；不要把测试指向生产数据。
`init -NoEmail`、send-if-ready `-Force` 都不是 no-send，Recovery `-DryRun` 只验证
机械检查，不是完整 Daily dry-run。没有统一的 Reminder CLI / `-NoSend` 开关。

## 12. 正式启用

本地校验完成、所选能力通过、desired state 已审阅、外部 actual state 已确认后，
用户可授权正式启用所选任务及发送偏好。关闭发送时仍可生成；启用邮件前先 resolve
sender，reminder 先 resolve reminder。真实测试邮件可选择，但不是初始化必需步骤。
首次实际运行后检查证据、状态、输出与平台日志，不仅看 config。到此才完成启用。

## 换机器、重装与换 Agent

源码从仓库重新下载；个人配置（`config_root` 整个文件夹）自己备份并带过去，init 时用
`-ConfigRoot` 指向它；机器级 runtime 必须重新核对数据目录和工具，数据
迁移应另行备份并由用户批准，不能从新机器复制旧绝对路径盲用。换 Agent 但不换
机器通常保留 runtime，重新检查权限、搜索/脚本/邮件能力及 scheduler actual state。
外部任务可能仍在旧平台启用，先检查以避免重复运行。新机器用
`init-runtime.ps1` 初始化 runtime，不复制别的机器的 runtime.local.json。

问题入口：runtime → [Doctor/runtime](portable-runtime-and-deployment.md)；
config → [Settings/validator](config-settings-v2.md)；scheduler →
[Deployment](deployment-modes.md)；非 Windows → 同文档适配契约。
