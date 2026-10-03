# daily-brief-skill

Daily Brief: a portable, vendor-neutral Agent skill that produces a verified Chinese morning brief (local weather, news, one deep-reading pick), validates it deterministically and delivers it by email. This repository holds the Core contract (`SKILL.md`), config and Location Profiles, prompts, scripts, validators, tests, the local settings window and deployment docs. Any capable Agent platform can run it on a schedule (`docs/deployment-modes.md`); Windows + PowerShell 7 is the current verified reference implementation.

The current production workflow uses a four-stage runtime pipeline (default times shown; the times are config `schedule.*`, and the scheduler on your Agent platform must match):

1. 08:00 Collector
2. 08:10 Writer/Sender
3. 08:20 Supervisor
4. 08:30 Mechanical Recovery

Routine daily delivery does not start blocking reviewer subagents. Writer subagents are not used in the four-stage production path unless a future explicit pipeline mode enables them.

## What This Does

- Collects local weather for the locations configured in the active profile (canonical `config/daily-brief.config.json` `weather.locations[]`).
- Selects verified daily news from reliable final source pages.
- Adds one Deep Reading recommendation when a suitable source is available.
- Validates the Markdown output with a deterministic PowerShell validator.
- Runs one P0/P1 self-check after validator `PASS`.
- Sends only when the validator hard gate passes and the self-check finds no P0/P1 blocker.

## 新机器初始化（Local Runtime）

共享源码和 `config/`（含 3 套 Profile）**不含任何机器路径**。每台电脑只需要一个本机文件 `runtime.local.json`（不进 Git），由初始化脚本生成。

| 内容 | 来源 |
|------|------|
| skill 内部资源（`scripts/`、`templates/`、`prompt/`、`config/`） | 脚本自动定位（skill 目录 = `SKILL.md` 所在目录），不写入任何配置 |
| 数据目录（日报输出、`status/`、`evidence/`、`knowledge/`、`archive/`） | 只配置一个 `data_root`，其余全部派生 |
| 外部工具（邮件脚本 `notify_email.ps1`） | `runtime.local.json` → `tools.email_command` |
| 缺失 / 失效 | 立即报错 `RUNTIME_CONFIG_ERROR` 并停止，不猜路径、不回退旧路径、不自建替代目录 |

### 第一次在某台电脑上使用

前提：已安装 PowerShell 7（`pwsh`），已 clone 本仓库（或已同步到 Agent 的 skill 目录）。

```powershell
# 在 skill 目录下运行（交互式：只询问无法自动确定的 data_root 与邮件脚本）
pwsh -File .\scripts\init-runtime.ps1

# 或一次性传参（适合脚本化）
pwsh -File .\scripts\init-runtime.ps1 -DataRoot "<daily-brief 数据目录>" -EmailCommand "<notify_email.ps1 绝对路径>" -MachineId "<本机名称>"

# 这台电脑不发邮件（只生成简报，正式发送会 fail closed）
pwsh -File .\scripts\init-runtime.ps1 -DataRoot "<daily-brief 数据目录>" -NoEmail
```

- 文件位置：`<用户目录>\.daily-brief\runtime.local.json`（所有系统同一写法：`~/.daily-brief/runtime.local.json`）。放在用户目录而不是 AppData，是因为 Windows 会把打包应用（如商店版 Agent）写进 AppData 的文件变成该应用私有的副本；用户目录不受影响，任何 Agent、资源管理器、普通终端看到的是同一份。设置环境变量 `DAILY_BRIEF_RUNTIME_CONFIG=<文件绝对路径>` 可覆盖（设置后若文件不存在直接报错，不回退默认位置）。
- 可重复运行：已有配置合法且无变化时输出 `runtime.local.json: UNCHANGED`，不重写文件；只补问缺失/失效项。要修改已有文件（数据或工具搬家）需加 `-Update`，旧文件会备份为 `runtime.local.json.<时间>.bak`。
- 末尾会打印 `AUTHORITY_PATH`、解析后的全部路径和检查结果（`INIT_RESULT: OK` / `FAIL`），包括文件是否真的落在所有进程可见的位置。

### 从旧位置迁移（Issue #37 之前初始化过的电脑）

旧版本把文件放在 `%APPDATA%\daily-brief\`（Linux/macOS：`~/.config/daily-brief/`），在打包 Agent 里初始化时还可能只存在于 `%LOCALAPPDATA%\Packages\<应用>\LocalCache\Roaming\daily-brief\`。新版本不再读取这些位置，只会在报错里指出它们：

```powershell
pwsh -File .\scripts\migrate-runtime.ps1          # 只检查并说明会做什么（不写入）
pwsh -File .\scripts\migrate-runtime.ps1 -Apply   # 新位置不存在且旧副本一致时，逐字节复制过去
```

新位置已存在、旧副本之间或与新位置内容不同、旧副本无效时，一律停止并说明原因，由你或 Agent 决定；旧文件永远保留，确认新位置正常后可手动删除。可重复运行，迁移后再跑会显示 `already_migrated`。
- `data_root` 必须已存在（全新空机器可加 `-CreateDataRoot`），且不能在 skill 目录内部（避免简报数据进入 Git）。
- `runtime.local.json` 只允许 `schema_version`、`machine_id`、`data_root`、`tools.email_command`、时间戳和 `_` 开头的注释；写入 `skill_root`、派生目录或任何密钥都会被拒绝。模板见 `runtime.local.example.json`。

### 环境检查（Doctor）

```powershell
pwsh -File .\scripts\doctor.ps1         # 人读的检查结果
pwsh -File .\scripts\doctor.ps1 -Json   # 结构化结果（给设置窗口 / Agent）
```

只读检查这台电脑和当前进程：系统、PowerShell、本机运行配置（含旧位置副本）、数据目录、配置一致性、当前环境、邮件工具、浏览器、定时器、桌面通知、已安装的 Agent 工具等。状态分四级：正常 / 需要注意 / 无法确认 / 异常；「无法确认」表示当前进程看不到，不代表 Daily Brief 坏了，可选能力缺失也不会让整体变成异常。

### 日常运行

Agent 在每个阶段开始时执行一次 `scripts/resolve-runtime.ps1 -Stage <stage>`，用它输出的 JSON（`<runtime.*>`）作为全部路径来源；`send-if-ready.ps1` 与 `recover-daily-brief.ps1` 内部使用同一套解析。只有正式发送（`sender`）和回顾提醒邮件（`reminder`，见 `prompt/recap-reminder.md`）要求邮件工具，缺少时这两个阶段直接报错停止；其他阶段缺少邮件工具时仍可运行。日常不执行完整 preflight。

```powershell
pwsh -File .\scripts\resolve-runtime.ps1 -Stage writer     # 打印本机路径 JSON；失败时 exit 2
```

## Profiles

Three switchable profiles live under `config/profiles/` (`japan-osaka`, `china-home`, `china-suzhou`), each one complete snapshot of the sole canonical `daily-brief.config.json`. Switch with:

```powershell
pwsh -File .\scripts\switch-profile.ps1 -Profile china-home
```

Run outside the daily run window, `schedule.collector` through the whole `schedule.recovery` minute (default 08:00–08:30, measured in the active config timezone). `switch-profile.ps1` is a manual, low-frequency operation: never run it concurrently (two simultaneous switches can overwrite each other mid-swap); run one switch at a time and let it finish. Only `profile.*`, `timezone`, `validator_timezone_id`, and `weather.locations[]` differ between profiles; the switch is verified byte-for-byte against the snapshot and rolls back on failure.

## Daily Brief 设置（Issue #18）

在 skill 根目录双击 **`Daily Brief 设置.cmd`**，会打开一个设置窗口（Chrome 应用窗口；没有 Chrome 时用 Edge），自动关联本项目的 `config/`，不需要选择文件夹。需要 PowerShell 7（`pwsh`），不需要 Node.js / Python / 安装。重复双击会打开同一个服务的新窗口（每个 config 只运行一个服务）；关闭其中一个窗口不影响其他窗口，最后一个窗口关闭几秒后后台服务自动退出，窗口异常消失时约 3 分钟后退出。

窗口分四页：

- **日常设置**：当前环境（`japan-osaka` / `china-home` / `china-suzhou`）一键切换；「每天早上你会收到」用人话列出简报内容，并可以直接改常用项：每天新闻条数，深度阅读、自动发送邮件、兜底检查三个开关。
- **偏好设置**：新闻（目标 / 最多条数、当天 / 近期时效、旧闻不再入选的天数、地区的顺序与名称（可改名、添加、删除）、优先来源）、深度阅读（每天 / 最多篇数、优先时效、不重复推荐天数）、邮件标题（预览按当前环境时区的「今天」）、每天四个阶段的运行时间、当前环境的天气附近参考地名。每项说明会影响什么，以及是「所有环境通用」还是「仅当前环境」。
- **工程状态**：Environment Doctor（`/api/doctor`，`daily-brief/doctor@1`）的结果，按「运行必需 / 可选能力 / 已安装的 Agent 工具（事实记录）」分组，四级状态：正常 / 需要注意 / 无法确认 / 异常。每个不正常的项写明原因和下一步，可以「复制给 Agent」；可选能力缺失不会让页面显示 Daily Brief 坏了，「无法确认」只表示设置窗口这个进程看不到。下方「运行与保存」说明：简报由你在 Agent 平台上建立的任务运行（窗口看不到、也不显示具体是哪个 Agent；config 里的 `main_controller` / `recovery.agent_id` 只是记录，不决定由谁运行）、写作方式和发送门禁、每次保存前自动做的设置备份（`config/.backup/`），以及 `config/` 是否有未提交到 Git 的改动（窗口保存不会自动提交）。
- **部署与 Agent**：两种运行方式（见下）和「让 Agent 帮我…」：初次部署、调整复杂设置、排查环境问题、同步定时任务、适配到其他系统。

窗口只开放已登记在 `scripts/settings/config-rules.json` → `preferences`、并且运行流程真的读取的偏好（Issue #37 config authority）：每个控件改的就是 prompts / 脚本读取的那个键，保存时写入它所在的全部 canonical 和全部 Profile 快照（`news.count_max` 会同时写入必须与它相等的 `news.selection_policy.expansion.max_count`）。`news.count_min` / `deep_reading.count_min` 不开放（流程只定义了 0 的含义），搜索预算等运行参数不开放，也不提供 raw JSON 编辑。

运行时间（`schedule.*`）是配置里的声明：设置窗口的保护时段和各阶段说明会随之改变，但 Agent 平台上的定时任务不会自动改动；保存运行时间后窗口会给出「同步定时任务」请求。

所有「让 Agent 帮我…」都只生成一段文字请求（附当前设置、环境检查结果等上下文），由你复制到自己正在使用的 Agent 对话里；窗口不调用任何 API、命令行或 deeplink，请求里也不点名任何 Agent 产品。

Settings v2 的迁移、搜索与回顾语义见 [Config & Settings v2](docs/config-settings-v2.md)。Topic Library 可为空；保存期望调度不会修改平台实际任务。「定期回顾」每项可选「自动运行」或「提醒我」（`recap.*.trigger`，Issue #45）：提醒模式下平台任务只执行 `prompt/recap-reminder.md` 发提醒邮件，回顾由你之后手动触发。

### 两种运行方式

两种方式共用同一份 config、同样的质量规则、证据 / 状态文件和发送门禁，只是由谁、分几次执行不同（详见 `docs/deployment-modes.md`）：

- **一次完整运行（强 Agent / 强模型）**：在 `schedule.collector` 用一个任务执行 `prompt/full-run.md`，完成采集、写作、校验、发送；建议保留 `schedule.recovery` 的机械兜底。
- **四阶段流水线（低成本模型 / 自动化）**：Collector → Writer/Sender 为必需阶段；Supervisor 与 Recovery 是建议保留的可选兜底，每段有明确的输入、产出、停止条件和校验。当前 Windows 参考部署使用这种方式。

Windows + PowerShell 7 是唯一经过真机验证的平台；其他系统通过「适配到其他系统」请求交给你的 Agent，只适配外围部分，不宣称已正式支持。

### 保存与切换的安全规则

- **只经本机服务写入**：`scripts/settings/settings-server.ps1` 只监听 `127.0.0.1` 随机端口，API 需要窗口 URL 里的一次性 token，并校验 `Host`；只能写入 `config/` 下已有的一份 canonical 和 `config/profiles/<id>/` 快照。
- **Profile 同步**：共享字段写入 canonical 和全部 `config/profiles/*/` 快照；`profile.*`、`timezone`、`validator_timezone_id`、`weather.locations[]` 只写入 canonical 和当前 Profile 快照（与 `switch-profile.ps1` 的约定一致，切换后修改不会丢失）。
- **外部修改保护**：窗口载入后若任何配置文件被别处改过（SHA-256 不一致），保存和切换都会被拒绝，提示重新载入；窗口重新获得焦点时会自动检查。
- **先校验再写**：修改先写到临时副本并通过 `validate-config.ps1`（规则 + canonical/快照一致性），不通过则磁盘不变。
- **备份 + 回滚**：写入前把每个将被覆盖的文件备份到 `config/.backup/<YYYY-MM-DD-HHmmss>/<相对路径>.<YYYY-MM-DD-HHmmss>.bak`；写入、逐字节回读、再次校验，任一步失败就从备份恢复全部文件。`config/.backup/` 已 gitignore，可随时清理。
- **最小改动**：只替换被修改值在原文中的位置，保留缩进、换行符和内联数组写法，`git diff` 只出现真正改动的行。
- **切换环境**：调用 `scripts/switch-profile.ps1`（校验 → 事务备份 → 替换 → 逐字节验证 → 失败回滚）。切换前先确认 canonical 与当前快照一致，避免切换覆盖掉未同步的修改；切换后再跑一次 `validate-config.ps1`。
- **运行窗口**：从 `schedule.collector` 到 `schedule.recovery`（当前配置时区，默认 08:00–08:30）内不允许保存或切换，包含兜底检查这一整分钟（`recover-daily-brief.ps1` 启动时读取配置），下一分钟起恢复。

### 校验规则与命令行

校验规则只有一份：`scripts/settings/config-rules.json`（类型、范围、必填、枚举、字段间约束如 `count_min ≤ count_target ≤ count_max`、搜索预算安全线、`time_budget.active_profile` 必须是 enabled 的 profile、`selection_priority` ⊆ `topic_queries`、不得含机器绝对路径或疑似密钥字段等）。设置窗口用 `scripts/settings/engine.js` 即时提示，`scripts/validate-config.ps1` 在命令行和每次写入前后执行同一份规则：

```powershell
pwsh -File .\scripts\validate-config.ps1                       # 校验 config/：一份 canonical + 全部 Profile 快照 + 一致性
pwsh -File .\scripts\validate-config.ps1 -ConfigPath <文件>      # 只校验单个文件
```

输出 `CONFIG_VALIDATION: PASS` / `FAIL`（exit 0 / 1；规则文件无法加载等用法错误 exit 2）。命令行另外检查 `validator_timezone_id` 是否为本机 .NET 可识别的时区 ID。

Formal delivery requires:

- validator `PASS` (hard gate)
- self-check `PASS` for P0/P1 blockers

Writer subagent invocation (`writer_pipeline.primary_writer.agent_id` / `fallback_writer.agent_id`) is available only in the optional legacy pipeline mode; those ids configure that writer chain only, not who runs Daily Brief. The four-stage production path does not use writer subagents; the Writer/Sender stage reads evidence and writes inline.

## Agent Quick Start

### Production four-stage runtime

For production daily execution, use the stage-specific runtime files:

1. `prompt/collector-runtime.md` — 08:00 Collector
2. `prompt/writer-sender-runtime.md` — 08:10 Writer/Sender
3. `prompt/gpt-supervisor-runtime.md` — 08:20 Supervisor (conditional rescue)
4. `prompt/recovery-policy.md` — 08:30 Mechanical Recovery

Shared runtime config:

- `config/daily-brief.config.json`

Output template:

- `templates/daily-brief.md`

Status updates must use `-PatchJsonFile`. See `scripts/调用方式.md` for invocation contracts.

### One full run (strong Agent)

`prompt/full-run.md` runs the Collector and Writer/Sender rules in one session (same config, same evidence / status artifacts, same gates). See `docs/deployment-modes.md` for choosing between the modes.

### Legacy combined runtime

`prompt/daily-runtime.md` is retained only as a legacy combined entry (superseded by `prompt/full-run.md` for the one-full-run mode). Do not use it as the production four-stage entrypoint.

### Repository maintenance

If you are maintaining or debugging the repository, read the full design files:

1. `SKILL.md`
2. `config/daily-brief.config.json`
3. `prompt/prompt.md`
4. `scripts/validate-daily-brief.ps1`
5. `scripts/调用方式.md`

## Repository vs Runtime Boundary

This repository is the design and skill-source repository for the daily brief workflow. It maintains the intended contract: `SKILL.md`, prompt files, config, templates, scripts, tests, docs, and historical platform references.

It is not the live task database of any Agent platform. The platform that runs Daily Brief controls active scheduled tasks, job IDs, enabled or disabled state, `nextRunAt` / `lastRunAt`, actor and executor routing, actual model routing, session logs, status cleanup, and email delivery results.

Source-of-truth rules:

- For actual execution, runtime logs and active runtime records win.
- For intended design and workflow contract, repository docs win.
- `设计参考/` holds historical point-in-time snapshots of platform task configurations, not proof of what actually ran.
- Job ID differences between the repository reference and runtime logs are not automatically bugs.
- Do not modify live scheduled tasks on any Agent platform from this repository unless the user explicitly asks for a system-side operation.

Important boundaries:

- `设计参考/` is reference only, not the live source of truth of any platform.
- Do not modify Agent platform code from this repository.
- Do not send email during tests unless the user explicitly asks for a live send.
- Do not commit generated local artifacts such as `diff.diff` or `report.md`.

## Four-Stage Runtime Design

The production runtime is split into four independent stages to prevent
long-context final-write failures and preserve verified evidence:

| Time (default) | Stage | Prompt File |
|------|-------|-------------|
| 08:00 | Collector | `prompt/collector-runtime.md` |
| 08:10 | Writer/Sender | `prompt/writer-sender-runtime.md` |
| 08:20 | Supervisor (conditional rescue) | `prompt/gpt-supervisor-runtime.md` |
| 08:30 | Mechanical Recovery | `prompt/recovery-policy.md` |

Which Agent / model runs each stage is decided by the scheduled tasks on your Agent platform (see `docs/deployment-modes.md`); a stronger model fits the Supervisor best. Nothing in this repository routes to a specific Agent or model.

Structured evidence files (`evidence/YYYY-MM-DD/*.json`) are the boundary
between collection and writing. The validator remains the hard gate. The
P0/P1 self-check remains required before delivery.

Weather evidence shape: `evidence/YYYY-MM-DD/weather.json` = `{ "date", "locations": [...] }` — single-location and multi-location profiles use the same structure. The full field contract is in `docs/four-stage-runtime-design.md` (weather.json section).

See `docs/four-stage-runtime-design.md` for full design details.

`prompt/daily-runtime.md` is retained as a legacy combined entry.

## Key Files

- `SKILL.md`: skill contract, delivery gate, review policy, and failure policy.
- `config/daily-brief.config.json`: timezone, evidence, weather/news/deep-reading budgets, validator/email contracts, self-check settings, and compatible reviewer fields (no machine paths).
- `Daily Brief 设置.cmd` + `scripts/settings/`: the settings window (Issue #18) — local-only server (`settings-server.ps1`), UI, config engine, and `config-rules.json` (the single copy of the config validation rules and of the preference registry: which values are user preferences and who reads them).
- `scripts/validate-config.ps1`: command-line config validator using the panel's rules, plus canonical/profile-snapshot consistency.
- `scripts/init-runtime.ps1`: one-time, repeatable machine initialization for `runtime.local.json`.
- `scripts/migrate-runtime.ps1`: moves a pre-Issue-#37 `runtime.local.json` to `~/.daily-brief/` (dry run unless `-Apply`).
- `scripts/doctor.ps1`: read-only Environment Doctor (`-Json` for the structured `daily-brief/doctor@1` report).
- `docs/portable-runtime-and-deployment.md`: architecture of the machine runtime, Doctor, config authority and OS glue.
- `docs/deployment-modes.md`: the two run modes (one full run / four stages), stage contracts, Agent handoff scenarios and the non-Windows adaptation contract.
- `prompt/full-run.md`: daily entry for the one-full-run mode (strong Agent).
- `scripts/settings/doctor-view.js` / `scripts/settings/handoff.js`: the settings window's Doctor view model and copy-to-your-Agent request builders (pure, Node-tested).
- `scripts/resolve-runtime.ps1` / `scripts/lib/runtime-paths.ps1`: local runtime contract — resolves every machine path or fails closed.
- `runtime.local.example.json`: template of the machine-local runtime file (the real file is never committed).
- `prompt/daily-runtime.md`: legacy 08:00 combined runtime entry (pointing to new four-stage prompts).
- `prompt/collector-runtime.md`: 08:00 Collector stage prompt.
- `prompt/writer-sender-runtime.md`: 08:10 Writer/Sender stage prompt.
- `prompt/gpt-supervisor-runtime.md`: 08:20 conditional Supervisor rescue prompt (file name kept for compatibility).
- `config/daily-brief.config.json`: sole config authority for all entries (settings only; machine paths come from the runtime resolver).
- `prompt/prompt.md`: full maintenance/debug prompt for the main controller.
- `prompt/weekly-runtime.md`: short weekly recap runtime entry.
- `templates/daily-brief.md`: Markdown output template.
- `scripts/validate-daily-brief.ps1`: deterministic validator for saved brief files.
- `scripts/update-daily-brief-status.ps1`: routine status JSON patch writer (supports `-PatchJsonFile`).
- `scripts/test-brief-written.ps1`: fast post-write verification guard.
- `scripts/list-weekly-brief-paths.ps1`: weekly recap path resolver with current/archive/missing output.
- `scripts/调用方式.md`: exact validator, email, and status update invocation contracts.
- `docs/four-stage-runtime-design.md`: four-stage pipeline design and evidence schemas.
- `tests/test-daily-brief-optimization.ps1`: local contract and validator tests.
- `tests/test-status-update-contract.ps1`: status update contract tests (PatchJson/PatchJsonFile).
- `tests/test-brief-written.ps1`: post-write verification tests.
- `设计参考/`: historical platform task snapshots and earlier per-Agent assignments (reference only; see `设计参考/README.md`).

## Self-Check Design

The four stages are roles; the Agent executing each one is whatever your
platform's scheduled task runs ("controller" = the Agent running the stage).

- Collector: source collection, page verification, evidence JSON output.
- Writer/Sender: read evidence, write brief, run post-write check,
  validator, P0/P1 self-check, and email delivery. No web search.
- Supervisor: conditional rescue. Only acts when earlier stages
  failed or produced no output. Same gate rules.
- Mechanical Recovery: checks status, re-validates, calls
  send-if-ready.ps1 only when prior content approval exists. No
  generation, no search, no content review.

The self-check covers only P0/P1 issues: date, location, empty
fields/placeholders/failure text, AI process or debug text, obvious
major unsourced judgments, duplicate paragraphs, and severe structural
breakage. It must not run new searches, start subagents, or rewrite
the full brief.

The validator remains the **hard gate**: validator failure always blocks delivery. A failure report is generated when validator fails after the allowed repair attempt or when controller self-check finds P0/P1 issues.

## Validation

Run from this repository root:

```powershell
pwsh -File .\tests\test-status-update-contract.ps1
pwsh -File .\tests\test-brief-written.ps1
pwsh -File .\tests\test-daily-brief-optimization.ps1
pwsh -File .\tests\test-validator-expression-guard.ps1
pwsh -File .\tests\test-weekly-paths.ps1
pwsh -File .\tests\test-knowledge-append.ps1
pwsh -File .\tests\test-knowledge-validate.ps1
pwsh -File .\tests\test-runtime-paths.ps1
pwsh -File .\tests\test-runtime-migration.ps1
pwsh -File .\tests\test-doctor.ps1
pwsh -File .\tests\test-config-authority.ps1
pwsh -File .\tests\test-no-machine-paths.ps1
pwsh -File .\tests\test-config-panel.ps1
pwsh -File .\tests\test-settings-server.ps1
pwsh -File .\tests\test-settings-engine.ps1
pwsh -File .\tests\test-settings-ui.ps1
pwsh -File .\tests\test-profile-switch.ps1
pwsh -File .\tests\test-prompts-contract.ps1
pwsh -File .\tests\test-stage2-3-contract.ps1
pwsh -File .\tests\test-weekly-mixed-profile.ps1
pwsh -File .\scripts\validate-config.ps1
git diff --check
```

Expected result:

- each test script prints `PASS`
- `git diff --check` exits successfully

Git may print Windows line-ending warnings; those are not validation failures.

There is no CI for this private repository by design: run the test suite locally before merging.

## Privacy Note

This repository is intended to remain private. Tracked files must not contain machine-specific absolute paths (enforced by `tests/test-no-machine-paths.ps1`); historical snapshots and records use placeholders such as `<skill_root>`, `<data_root>`, `<HanaAgent_root>`. No secrets, API keys, passwords, or email credentials should be committed — not even into `runtime.local.json`.
