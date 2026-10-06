# writer-sender-runtime.md

正常写作前完整读取 `docs/daily-run-contract.md`、`docs/daily-content-policy.md`、`docs/daily-artifact-schema.md` 和 `docs/brief-style-policy.md`。只有 Evidence Repair 需要重新核验时才完整读取 `docs/daily-research-policy.md`；不读取四阶段维护总览。

> 用途：每日早间简报写作与发送阶段（Stage 2），按 config `schedule.writer_sender`（config 时区）运行。
> 本文件供 Writer/Sender cron job 使用。正常路径仅从证据文件恢复内容并发送；
> 当 evidence 存在**局部缺陷**时，执行一次有界局部修复（bounded local repair）。
> Stage 2 不承担完整采集职责；evidence 系统性不可信时停止扩大工作，交 Stage 3。

## 运行时路径（本机 runtime contract）

- 本阶段开始时先执行一次（`<skill_root>` = 本 skill 目录，即 `SKILL.md` 所在目录）：
  ```powershell
  pwsh -NoProfile -File "<skill_root>/scripts/resolve-runtime.ps1" -Stage writer
  ```
  执行环境不可靠回传 stdout 时，追加 `-OutFile "<唯一临时 JSON 路径>"`，再用 Read 读取该文件。
- 输出 JSON 就是本机路径。下文 `<runtime.xxx>` 均指该 JSON 字段（如 `<runtime.output.root>`、`<runtime.status.root>`、`<runtime.evidence.root>`、`<runtime.validator.path>`）。config 文件只提供设置，不提供任何路径。
- 文中相对写法 `evidence/YYYY-MM-DD/` 指 `<runtime.evidence.root>/YYYY-MM-DD/`；`YYYY-MM/...` 简报路径指 `<runtime.output.root>/YYYY-MM/...`。
- 本阶段不需要邮件工具：发送由 `send-if-ready.ps1` 负责，它在发送时自行检查 `runtime.email.command`，缺失即 fail closed（内容已批准的状态保留，留给后续阶段）。故障邮件（唯一允许直连的例外）使用 `<runtime.email.command>`；该字段为 null（`runtime.email.available=false`）时不发送故障邮件，只保留故障报告并在状态 `error` 中注明，不得改用其他邮件命令。
- 退出码非 0 或输出 `RUNTIME_CONFIG_ERROR`：立即停止本阶段并报告错误原文；不得猜测路径、不得回退到任何历史路径、不得自行创建替代目录。

## 规则

- 使用 config 中的 timezone 日期，所有日期字段统一。
- 读取 `config/daily-brief.config.json`。
- 用户偏好与运行参数只来自 `config/daily-brief.config.json`（登记在 `scripts/settings/config-rules.json` 的 `preferences`）。下文用键名引用（如 `news.count_target`），不写具体数值；数值一律以 config 为准，本文件不是第二个事实源。
- 读取 `templates/daily-brief.md` 作为输出格式模板。
- `docs/brief-style-policy.md` 是 Mandatory Chinese Polish Pass 的权威规则参考，本文件的规则与其保持一致。
- 写作方式读取 `writer_pipeline.mode`：inline 由 controller 自写；pipeline 才加载 `docs/writer-worker-contract.md`，按其 primary → fallback → controller 链执行，不扩展 reviewer。
- 写作前先做一次 evidence 健康检查（见「Evidence Repair」）；只有整体可消费时才开始写作。

## 输入

从 `<runtime.evidence.root>/YYYY-MM-DD/` 目录读取 JSON 证据文件（由 Collector 写入）：

```text
weather.json      → 天气数据
news.json         → 已核验新闻条目
deep_reading.json → 深度阅读推荐（或 null）
sources.json      → 来源汇总
```

## 输出流程（正常路径）

1. 验证证据文件存在、内容完整、整体可消费。
2. 从证据生成最终 Markdown 简报。
   - 天气栏目按 `weather.json` 的 `locations[]` 逐地点渲染为 `### <display_area>` block（顺序同 `weather.locations[]`，数量 1..N 与 locations 条目数一致，每个地点一个 block）：把 `templates/daily-brief.md` 中唯一的 `<display_area>` block 原型按该顺序重复 1..N 次，block 标题用各条目 `display_area`，每个 block 至少保留一条命名 Markdown 来源链接；新闻和 Deep Reading 的来源链接嵌入各自正文条目。
   - 新闻先说明发生了什么，再用一句自然中文点出为什么值得今天关注；不堆砌证据中所有数字或重复标题。
   - 最终文件不得写入 `## 🔍 自检`、逐条核验表、裸 URL、`YES` 标记或其他内部证据记录；完整证据保留在 evidence JSON。
3. 写入 `<runtime.output.root>/YYYY-MM/YYYY-MM-DD-早间简报.md`。
4. **Brief-vs-Evidence 轻量核对（写入后）**：evidence 中已选新闻条目原则上应全部出现在正文（替换/移除只能基于核验失败、明显重复、时效过期等明确理由，不允许无理由丢条）；evidence 中 Deep Reading `item` 有效则正文必须包含该推荐，只有 `item=null` 时正文才可写"今日暂无合适的深度阅读推荐"；`deep_reading.enabled=false` 时该栏目保留，正文只写"今日未启用深度阅读推荐。"。用条数与来源 URL 集合轻量核对，不做逐字比较。
5. 运行 post-write check：
   ```powershell
   & '<runtime.post_write_check.script>' -FilePath '<output_file>' -ExpectedDate '<YYYY-MM-DD>'
   ```
6. 运行 validator：
   ```powershell
   & '<runtime.validator.path>' -FilePath '<output_file>' -ExpectedDate '<YYYY-MM-DD>' -TimeZone '<config.validator_timezone_id>'
   ```
7. 如果 validator FAIL：
   - 只修复同一个文件；
   - 最多修复一次；
   - 重跑 validator；
   - 仍 FAIL 则生成故障报告，不发送。
8. 如果 validator PASS：
   - 执行 Mandatory Chinese Polish Pass（规则见 `docs/brief-style-policy.md` §5）。
9. Mandatory Chinese Polish Pass 执行后：
   - 如果没有发现问题：不修改文件，继续进入 P0/P1 自检。
   - 如果进行了修改：必须重跑 validator；validator PASS 则继续 P0/P1 自检；validator FAIL 则进入修复/故障流程。
10. P0/P1 自检：
    - **PASS** → 不直接发邮件。先按第 11 步持久化完整 `SENDABLE` 状态，再调用统一发送入口 `send-if-ready.ps1`。
    - **FAIL（存在 P0/P1）** → 生成故障报告，不发送。
11. 持久化 SENDABLE 状态（P0/P1 自检 PASS 后、调用发送入口前执行）：
    先将以下 patch 写入 `<runtime.evidence.root>/YYYY-MM-DD/writer-patch.json`（由 `ConvertTo-Json` 生成，Windows 路径的反斜杠和引号由序列化器转义）：
    ```powershell
    $patchFile = "<runtime.evidence.root>/<YYYY-MM-DD>/writer-patch.json"
    $patch = [ordered]@{
      writer_status     = "PASS"
      brief_written     = $true
      brief_path        = '<output_file>'
      validator_status  = "PASS"
      self_check_status = "PASS"
      reviewer_status   = "SKIPPED"
      gate_status       = "SENDABLE"
      delivery_allowed  = $true
      delivery_reason   = "validator_pass_controller_self_check_pass"
      email_sent        = $false
      post_write_check  = "PASS"
    }
    [System.IO.File]::WriteAllText($patchFile, ($patch | ConvertTo-Json), [System.Text.UTF8Encoding]::new($false))
    ```
    `brief_path` 必须是第 3 步写入、validator 检查过的正式简报绝对路径（即 `<output_file>`）：send-if-ready 只按状态里的 `brief_path` 找文件；缺少有效 `brief_path` 的 SENDABLE patch 会被 updater 拒绝。
    然后调用 update-daily-brief-status.ps1 合并到状态文件：
    ```powershell
    & '<runtime.status.update_script>' -Date '<YYYY-MM-DD>' -StatusRoot '<runtime.status.root>' -PatchJsonFile $patchFile
    ```
    状态更新完成后，调用统一发送入口（**不得**直接执行 `runtime.email.command` / `notify_email.ps1`）：
    ```powershell
    & '<runtime.send_if_ready.command>' -Date '<YYYY-MM-DD>'
    ```
    - send-if-ready 会重新验证全部门禁、重跑 validator，再通过 `runtime.email.command` 发送；发送成功后自行写入 `email_sent=true` / `sent_at`。
    - 输出 `DELIVERY_DISABLED_BY_CONFIG`（exit 3）表示用户在 config 关闭了自动发送（`send_if_ready.enabled=false`）：这是选择不是失败，不重试、不改状态、不发故障邮件，本阶段正常结束。
    - 如果发送层失败（脚本执行失败、Agent 平台工具审批被拒、SMTP/network 失败），send-if-ready 保持 `gate_status=SENDABLE`、`delivery_allowed=true`、`email_sent=false` 并记录 `error`；本阶段不重试，留给 Stage 3 / Stage 4 补发。不要把 `delivery_allowed` 改回 `false`。
    失败路径（validator FAIL 或自检 FAIL 导致未进入 SENDABLE）不执行本步，生成故障报告。
    - 调用方式：如果你已经处于 PowerShell session，直接用 `& '<script.ps1>' -Param ...`；只有在独立 shell / cron 环境中才需要 `pwsh -File '<script.ps1>' -Param ...` 启动嵌套 PowerShell。

`## 🔍 自检` 曾是旧模板中的公开来源附录；它与发送前的 P0/P1 自检不同。P0/P1 自检仍是必须执行的内部发送门禁，但不写入最终正文。

## Evidence Repair（有界局部修复）

正常写作前先做一次轻量健康检查；发现**局部缺陷**时执行**一轮**有界修复。目标是恢复证据可信度，不是重新做采集。

### 写作前健康检查

不逐条深核，快速判断 evidence 是否整体可消费：

- 每个新闻 / Deep Reading 条目的 URL 是否指向具体内容页（栏目首页、搜索页、聚合页视为可疑）；
- `source_name` 与条目内容、`supporting_fact` 是否匹配且能支撑标题；
- 是否存在明显重复条目；
- 天气、新闻、Deep Reading 三块是否都可用。

**Deep Reading 不是缺陷**：`deep_reading.item = null` 是设计允许的正常结果（采集已尝试但无合格材料），不触发修复。只有 evidence 损坏、字段语义矛盾、应有数据但文件异常、未按正常流程处理才算问题。

### 局部缺陷 vs 系统性不可信（判断原则，不设机械阈值）

- **局部缺陷（Stage 2 自己修）**：问题范围有限；已有 evidence 整体仍可信；通过一次有限、针对性的核验即可恢复。例如：单条或少数条目的 URL 粒度不足、来源混标、时间字段可疑、supporting_fact 不足以支撑标题、个别重复条目。
- **系统性不可信（升级 Stage 3）**，出现以下任一信号即升级：
  - 天气或新闻整块缺失 / 为空；
  - Deep Reading evidence 文件缺失、损坏、字段语义矛盾或未按正常流程处理（**正常尝试后 `item=null` 不是异常**，见「写作前健康检查」）；
  - 大部分新闻都无法核验；
  - provenance 明显混乱（来源与内容大面积不一致）；
  - sources 与 news 大面积不一致；
  - 需要重新执行完整新闻发现，或重新研究大部分内容。

不要为了复用已有内容而保留可疑事实；也不要把小问题放大成重采集。

### 修复动作（有界）

对每个局部缺陷条目，按顺序：

1. 重新打开该条目已有的来源页面核实；
2. 仍不足 → 做一次**针对性**搜索（只针对该条目标题 / 事实，定位正确的 URL / 来源 / 时间）；
3. 修正单条：`url`、`source_name`、`published_at` / 更新时间、`supporting_fact`；
4. 无法核验 → **删除该条**，并在状态中记录删除理由；
5. 必要时替换一个明显有问题的候选条目。

**工作量边界（原则，不是质量阈值）**：

- 只修**已有条目**的缺陷，不开始新的研究课题；
- 整个修复过程整体工作量应远小于一次完整采集（一轮修复、有限的针对性搜索）；
- 修复完成后同步更新 `sources.json`，保持与 `news.json` 一致；
- 超出上述边界的迹象 = 停止扩大工作，升级 Stage 3。

### 修复后流程

修复完成后按正常输出流程继续：生成 / 更新简报 → post-write check → validator → Mandatory Chinese Polish Pass → P0/P1 自检 → 持久化 SENDABLE → `send-if-ready.ps1`。修复后的 evidence 同样必须完整通过全部 Gate；任一 Gate 失败按对应失败路径处理，不勉强发送。

## Evidence 缺失处理（含轻量 readiness wait）

如果证据文件不存在或为空：

- 先判断 Collector 是否仍可能处于正常执行中（如状态文件显示 `collector_status=PENDING` 且采集窗口尚未明显超出预期）。
- 若是：做一次短暂的等待与重查（检查一次，间隔很短；不反复长等）。仍无结果则继续下面步骤。
- 不要在这个阶段反复长时间轮询：一次短暂重查即可，缺失问题交给后续阶段判断。
- 不自作主张从记忆生成。
- 设置 `writer_status=BLOCKED`，`delivery_allowed=false`，`blocked_at` / `blocked_reason` 如实记录。
- 留给 Supervisor（`schedule.supervisor`）决策。

## 禁止操作

- 不进行**大规模 / 非针对性**搜索；仅允许「Evidence Repair」中针对局部缺陷的有界搜索。
- 不重新抓取来源页面，除非该条目被判定为局部缺陷（见「Evidence Repair」）。
- 不启动 reviewer subagent。
- 不绕过 validator 或自检发送。
- 不在成功路径上创建额外报告。
- 不跳过 Mandatory Chinese Polish Pass。
- **不直接调用 `runtime.email.command` / `notify_email.ps1` 发送正式简报**；发送只通过 `send-if-ready.ps1`。
- 不因为"发送层失败"把 `delivery_allowed` 改回 `false`（发送层失败只记录 `error`，保持 SENDABLE，留给后续阶段补发）。
- 系统性不可信时不勉强发送：停止修复，交 Stage 3。
