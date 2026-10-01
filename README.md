# daily-brief-skill

HanaAgent daily morning brief skill. This repository defines the prompt, config, template, validator, tests, and reference cron-job design for generating a Chinese morning brief.

The current production workflow uses a four-stage runtime pipeline:

1. 08:00 Collector
2. 08:10 Writer/Sender
3. 08:20 GPT Supervisor
4. 08:30 Mechanical Recovery

Routine daily delivery does not start blocking reviewer subagents. Writer subagents are not used in the four-stage production path unless a future explicit pipeline mode enables them.

## What This Does

- Collects local weather for the locations configured in the active profile (canonical `config/daily-runtime.config.json` `weather.locations[]`).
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

- 文件位置：默认 `%APPDATA%\daily-brief\runtime.local.json`（Linux/macOS：`~/.config/daily-brief/runtime.local.json`）；设置环境变量 `DAILY_BRIEF_RUNTIME_CONFIG=<文件绝对路径>` 可覆盖（设置后若文件不存在直接报错，不回退默认位置）。
- 可重复运行：已有配置合法且无变化时输出 `runtime.local.json: UNCHANGED`，不重写文件；只补问缺失/失效项。数据或工具搬家后重新运行即可。
- 末尾会打印解析后的全部路径和检查结果（`INIT_RESULT: OK` / `FAIL`），用于真机验证。
- `data_root` 必须已存在（全新空机器可加 `-CreateDataRoot`），且不能在 skill 目录内部（避免简报数据进入 Git）。
- `runtime.local.json` 只允许 `schema_version`、`machine_id`、`data_root`、`tools.email_command`、时间戳和 `_` 开头的注释；写入 `skill_root`、派生目录或任何密钥都会被拒绝。模板见 `runtime.local.example.json`。

### 日常运行

Agent 在每个阶段开始时执行一次 `scripts/resolve-runtime.ps1 -Stage <stage>`，用它输出的 JSON（`<runtime.*>`）作为全部路径来源；`send-if-ready.ps1` 与 `recover-daily-brief.ps1` 内部使用同一套解析。只有正式发送（`sender`）要求邮件工具，其他阶段缺少邮件工具时仍可运行。日常不执行完整 preflight。

```powershell
pwsh -File .\scripts\resolve-runtime.ps1 -Stage writer     # 打印本机路径 JSON；失败时 exit 2
```

## Profiles

Three switchable profiles live under `config/profiles/` (`japan-osaka`, `china-home`, `china-suzhou`), each a complete snapshot of the two canonical configs (`daily-brief.config.json` + `daily-runtime.config.json`). Switch with:

```powershell
pwsh -File .\scripts\switch-profile.ps1 -Profile china-home
```

Run outside the daily 08:00–08:30 window (measured in the active config timezone). `switch-profile.ps1` is a manual, low-frequency operation: never run it concurrently (two simultaneous switches can overwrite each other mid-swap); run one switch at a time and let it finish. Only `profile.*`, `timezone`, `validator_timezone_id`, and `weather.locations[]` differ between profiles; the switch is verified byte-for-byte against the snapshot and rolls back on failure.

## 配置面板（Issue #18）

不想手改大段 JSON 时，用 `scripts/config-panel.html` 查看、编辑、校验并保存配置。单个 HTML 文件，零依赖，不需要 Node.js / Python / 安装。

### 使用

1. 用 **Edge 或 Chrome** 双击打开 `scripts/config-panel.html`（Firefox / Safari 不支持直接写本地文件夹，只能用「打开单个文件」查看、校验并下载修改结果）。
2. 点击「打开 config 文件夹」，选择 skill 根目录或其中的 `config` 文件夹，允许浏览器查看和编辑。
3. 两个标签页分别对应 `daily-brief.config.json` 与 `daily-runtime.config.json`。按分组修改；右侧实时列出校验错误（点击可跳到字段）和待保存修改（旧值 → 新值）。
4. 点击「保存…」，确认要写入的文件清单后保存。存在任何校验错误时保存按钮不可用。
5. 保存后建议运行 `pwsh -File .\scripts\validate-config.ps1` 并用 `git diff` 确认改动；按需运行下方「Validation」中的测试（`tests/test-daily-brief-optimization.ps1` 锁定了部分当前生产值，改这些值时需同步更新测试）。

### 保存规则

- **Profile 同步**：共享字段写入 canonical 和全部 `config/profiles/*/` 快照；`profile.*`、`timezone`、`validator_timezone_id`、`weather.locations[]` 只写入 canonical 和当前 Profile 快照（与 `switch-profile.ps1` 的约定一致，切换 Profile 后修改不会丢失）。这四项两份 canonical 必须一致，所以要在两个标签页里同时修改。
- **备份**：写入前把每个将被覆盖的文件备份到 `config/.backup/<YYYY-MM-DD-HHmmss>/<相对路径>.<YYYY-MM-DD-HHmmss>.bak`，回读确认后才写配置；写入失败时自动恢复已写入的文件。`config/.backup/` 已 gitignore，可随时手动清理。
- **最小改动**：只替换被修改值在原文中的位置，保留原缩进、换行符和内联数组写法，`git diff` 只出现真正改动的行。
- **安全检查**：加载后若磁盘文件被其他程序改过，保存会被拒绝并提示重新加载；canonical 与当前快照不逐字节一致、或其他 Profile 的共享字段已漂移时，阻止保存并说明原因。
- **只读字段**：`profile.*`、`runtime_paths`、`validator`、各 `command_contract` / `usage`、`status.fields` / `status.initial`、`evidence.files` 由脚本契约约束，面板中只读；`null` 值（如 `model: null`）不在面板中编辑；`note` / `_*` 注释字段显示为说明文字。
- 不在每日 08:00–08:30（配置时区）运行窗口内保存；接近窗口时保存对话框会提醒。

### 校验规则与命令行

校验规则只有一份：`scripts/config-panel.html` 里 `<script id="config-rules">` 的 JSON（类型、范围、必填、枚举、字段间约束如 `count_min ≤ count_target ≤ count_max`、搜索预算安全线、`time_budget.active_profile` 必须是 enabled 的 profile、`selection_priority` ⊆ `topic_queries`、不得含机器绝对路径或疑似密钥字段等）。面板在浏览器中执行这些规则，`scripts/validate-config.ps1` 在命令行执行同一份规则：

```powershell
pwsh -File .\scripts\validate-config.ps1                       # 校验 config/：两份 canonical + 全部 Profile 快照 + 一致性
pwsh -File .\scripts\validate-config.ps1 -ConfigPath <文件>      # 只校验单个文件
```

输出 `CONFIG_VALIDATION: PASS` / `FAIL`（exit 0 / 1；规则文件无法加载等用法错误 exit 2）。命令行另外检查 `validator_timezone_id` 是否为本机 .NET 可识别的时区 ID（浏览器无法检查 Windows 时区 ID）。

### 手动验收清单（浏览器端）

`tests/test-config-panel.ps1` 自动覆盖规则与一致性检查；浏览器端的读写流程请在真机 Edge / Chrome 上按以下步骤验收一次：

1. 打开面板 → 打开 `config` → 右侧显示「校验 通过」，顶部显示当前 Profile。
2. 把 `news.count_target` 改成 `abc` → 字段标红、右侧出现错误、保存按钮不可用；改成 `5` → 可保存。
3. 保存 → 对话框列出 canonical + 3 个快照共 4 个文件 → 确认后 `git diff` 只显示这 4 个文件各 1 行改动；`config/.backup/<时间戳>/` 下有 4 个 `.bak`。
4. 只在 `daily-brief.config.json` 改 `weather.locations[0].display_area` → 出现「两份 canonical 不一致」错误；在另一个标签页改成同样的值后保存 → 只改动两份 canonical 和当前 Profile 的两个快照。
5. `git checkout -- config` 恢复后运行 `pwsh -File .\scripts\validate-config.ps1` → PASS。

Formal delivery requires:

- validator `PASS` (hard gate)
- self-check `PASS` for P0/P1 blockers

Writer subagent invocation (Agent A primary, Agent C fallback) is available only in the optional legacy pipeline mode. The four-stage production path does not use writer subagents; the Writer/Sender stage reads evidence and writes inline.

## Agent Quick Start

### Production four-stage runtime

For production daily execution, use the stage-specific runtime files:

1. `prompt/collector-runtime.md` — 08:00 Collector
2. `prompt/writer-sender-runtime.md` — 08:10 Writer/Sender
3. `prompt/gpt-supervisor-runtime.md` — 08:20 GPT Supervisor (conditional rescue)
4. `prompt/recovery-policy.md` — 08:30 Mechanical Recovery

Shared runtime config:

- `config/daily-runtime.config.json`

Output template:

- `templates/daily-brief.md`

Status updates must use `-PatchJsonFile`. See `scripts/调用方式.md` for invocation contracts.

### Legacy combined runtime

`prompt/daily-runtime.md` is retained only as a legacy combined entry. Do not use it as the production four-stage entrypoint.

### Repository maintenance

If you are maintaining or debugging the repository, read the full design files:

1. `SKILL.md`
2. `config/daily-brief.config.json`
3. `prompt/prompt.md`
4. `scripts/validate-daily-brief.ps1`
5. `scripts/调用方式.md`

## Repository vs Runtime Boundary

This repository is the design and skill-source repository for the daily brief workflow. It maintains the intended contract: `SKILL.md`, prompt files, config, templates, scripts, tests, docs, and reference cron-job design.

It is not the live HanaAgent runtime database. The runtime system controls active cron jobs, job IDs, enabled or disabled state, `nextRunAt` / `lastRunAt`, actor and executor routing, actual model routing, session logs, status cleanup, and email delivery results.

Source-of-truth rules:

- For actual execution, runtime logs and active runtime records win.
- For intended design and workflow contract, repository docs win.
- `设计参考/cron-jobs.json` is a reference snapshot / desired-state example, not proof of what actually ran.
- Job ID differences between the repository reference and runtime logs are not automatically bugs.
- Do not modify live HanaAgent runtime jobs from this repository unless the user explicitly asks for a system-side operation.

Important boundaries:

- `设计参考/cron-jobs.json` is a reference copy only, not the live HanaAgent runtime source of truth.
- Do not modify HanaAgent runtime core code from this repository.
- Do not send email during tests unless the user explicitly asks for a live send.
- Do not commit generated local artifacts such as `diff.diff` or `report.md`.

## Four-Stage Runtime Design

The production runtime is split into four independent stages to prevent
long-context final-write failures and preserve verified evidence:

| Time | Stage | Agent | Prompt File |
|------|-------|-------|-------------|
| 08:00 | Collector | Agent A | `prompt/collector-runtime.md` |
| 08:10 | Writer/Sender | Agent A | `prompt/writer-sender-runtime.md` |
| 08:20 | GPT Supervisor (conditional rescue) | Agent A | `prompt/gpt-supervisor-runtime.md` |
| 08:30 | Mechanical Recovery | Agent B | `prompt/recovery-policy.md` |

The 08:20 GPT Supervisor is intended to be backed by a stronger GPT-class model in live runtime. In this repository, model routing is intentionally not hardcoded; the runtime agent configuration decides whether it uses a full or mini model.

Structured evidence files (`evidence/YYYY-MM-DD/*.json`) are the boundary
between collection and writing. The validator remains the hard gate. The
P0/P1 self-check remains required before delivery.

Weather evidence shape: `evidence/YYYY-MM-DD/weather.json` = `{ "date", "locations": [...] }` — single-location and multi-location profiles use the same structure. The full field contract is in `docs/four-stage-runtime-design.md` (weather.json section).

See `docs/four-stage-runtime-design.md` for full design details.

`prompt/daily-runtime.md` is retained as a legacy combined entry.

## Key Files

- `SKILL.md`: skill contract, delivery gate, review policy, and failure policy.
- `config/daily-brief.config.json`: timezone, evidence, weather/news/deep-reading budgets, validator/email contracts, self-check settings, and compatible reviewer fields (no machine paths).
- `scripts/config-panel.html`: interactive config panel (Issue #18); also holds the single copy of the config validation rules.
- `scripts/validate-config.ps1`: command-line config validator using the panel's rules, plus canonical/profile-snapshot consistency.
- `scripts/init-runtime.ps1`: one-time, repeatable machine initialization for `runtime.local.json`.
- `scripts/resolve-runtime.ps1` / `scripts/lib/runtime-paths.ps1`: local runtime contract — resolves every machine path or fails closed.
- `runtime.local.example.json`: template of the machine-local runtime file (the real file is never committed).
- `prompt/daily-runtime.md`: legacy 08:00 combined runtime entry (pointing to new four-stage prompts).
- `prompt/collector-runtime.md`: 08:00 Collector stage prompt.
- `prompt/writer-sender-runtime.md`: 08:10 Writer/Sender stage prompt.
- `prompt/gpt-supervisor-runtime.md`: 08:20 conditional GPT Supervisor rescue prompt.
- `config/daily-runtime.config.json`: minimal routine daily runtime config (settings only; paths come from the runtime resolver).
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
- `设计参考/cron-jobs.json`: reference cron-job configuration for design sync only (four-stage reference).

## Self-Check Design

The four-stage pipeline uses Agent A as the 08:00 Collector (Stage 1) and
08:10 Writer/Sender (Stage 2) controller. The 08:20 GPT Supervisor
(Stage 3, conditional rescue) uses Agent A. The 08:30 Mechanical Recovery
(Stage 4) uses Agent B.

- Collector: source collection, page verification, evidence JSON output.
- Writer/Sender: read evidence, write brief, run post-write check,
  validator, P0/P1 self-check, and email delivery. No web search.
- GPT Supervisor: conditional rescue. Only acts when earlier stages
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
pwsh -File .\tests\test-no-machine-paths.ps1
pwsh -File .\tests\test-config-panel.ps1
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
