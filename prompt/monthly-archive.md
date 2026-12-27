# Monthly archive — task entry

## 配置开关与期望调度

先读取唯一权威 `<config_root>/daily-brief.config.json` 的 `recap.archive.enabled`、`recap.archive.schedule` 和 `timezone`，再解析本机 runtime 或读取数据。
用 `pwsh -NoProfile -File "<skill_root>/scripts/resolve-config.ps1"` 取得它的绝对路径；输出 `RUNTIME_CONFIG_ERROR` 或退出码非 0 时立即停止并报告原文，不写作、不发信，也不改用示例配置。
`enabled=false` 时立即结束：不解析 runtime、不读写日报/知识库、不发通知、不移动目录。手动触发同样遵守开关。
schedule 是期望的外部触发时刻，不证明外部定时任务已建立；执行日期、周/月范围与时间判断都使用 config 时区。平台上的现有任务必须由用户自己的 Agent 单独核对和同步。

触发方式读取 `recap.archive.trigger`：缺省（字段不存在）= `scheduled`（自动运行，`schedule.time` 是运行时刻）；`reminder`（提醒我）时 `schedule.time` 只是提醒时刻（由 `prompt/recap-reminder.md` 发提醒），归档由用户之后手动触发本文件，不受下面的开始时刻限制；其他任何值（含 `null`）立即停止，不解析 runtime、不移动目录，报告「recap.archive.trigger 无效」并建议运行 `scripts/validate-config.ps1`。

触发日与时刻只读取 `recap.archive.schedule.day_of_month` / `recap.archive.schedule.time`。当 monthly 与 archive 同时启用且都是自动运行（`trigger=scheduled`，缺省即是），先校验开始时间与派生截止关系；其他组合没有派生截止。自动运行时不得提前于配置归档时刻开始移动；本契约要求月回顾在派生截止前结束，但配置不能证明某次 Agent 实际已完成。发生可见的未完成/并发写入迹象时暂缓归档并报告，不引入新的锁或执行器。
目标月份按 config timezone 的日期计算，不能直接使用主机日期。

本文件是 daily-brief skill 月度归档任务的指令文件。SKILL.md 的「Weekly & Monthly Recap > Monthly Archive」章节定义了入口和约束，本文件定义具体执行规则。

执行前必须读取并遵守：
- `<skill_root>/SKILL.md`（参见 Monthly Archive 章节）
- `<config_root>/daily-brief.config.json`

不得内嵌本文件之外的完整规则。
不得修改每日简报正文。
不得重命名每日简报文件。
不得覆盖已有目标目录。
所有目录级移动/归档操作必须使用 shell 文件系统命令；不得使用 write 工具逐个重写每日简报、周报或月报 Markdown 文件。

## 运行时路径（本机 runtime contract）

- 本阶段开始时先执行一次（`<skill_root>` = 本 skill 目录，即 `SKILL.md` 所在目录）：
  ```powershell
  pwsh -NoProfile -File "<skill_root>/scripts/resolve-runtime.ps1" -Stage archive
  ```
  执行环境不可靠回传 stdout 时，追加 `-OutFile "<唯一临时 JSON 路径>"`，再用 Read 读取该文件。
- 输出 JSON 就是本机路径。下文 `<runtime.xxx>` 均指该 JSON 字段（如 `<runtime.output.root>`、`<runtime.status.root>`、`<runtime.evidence.root>`、`<runtime.validator.path>`）。config 文件只提供设置，不提供任何路径。
- 退出码非 0 或输出 `RUNTIME_CONFIG_ERROR`：立即停止本阶段并报告错误原文；不得猜测路径、不得回退到任何历史路径、不得自行创建替代目录。

## 执行步骤

### 1. 确定目标月份与当前月份

根据任务执行日期计算两个月份变量：

- **target_month**（归档目标，上个月）：如 7/1 执行则为 `2026-06`
- **current_month**（当前月，用于创建新目录）：如 7/1 执行则为 `2026-07`

后续步骤中：
- 源目录：`<runtime.output.root>/<target_month>`
- 归档目标目录：`<runtime.output.archive_root>/<target_month>`
- 新目录创建：`<runtime.output.root>/<current_month>`

### 1b. 已归档检查（先于预扫描）

- 源目录 `<runtime.output.root>/<target_month>` **不存在**，且归档目标 `<runtime.output.archive_root>/<target_month>` 存在并含正式简报 → 上月已归档：**跳过步骤 2–5，不移动、不重命名、不创建 _BCK**。然后：
  1. 若目标目录中的月报 `YYYY-MM-月度回顾.md` 存在，而 INDEX.md 缺失、未列出该月报或其统计与实际文件不符（月报晚于归档写入）→ 按步骤 7 重新扫描并更新 INDEX.md（保留原「归档时间」，加一行「索引更新时间」）。
  2. 执行步骤 6（当月目录已存在则不动）。
  3. 只在更新了 INDEX 时发通知：title `📦 简报归档索引已更新`，body `<target_month> 已归档，本次补充更新 INDEX`，audience owner，channels ["desktop"]；否则不发通知，只在运行摘要说明「已归档，跳过」。
  4. 结束任务。
- 源目录存在 → 按原步骤 2 起执行（包括目标已存在时的 _BCK 处理，行为不变）。
- 源目录与归档目标都不存在 → 按步骤 2 的「正式简报数量为 0」处理。

### 2. 源目录预扫描

用 Get-ChildItem 列出源目录下所有文件。
按以下规则分类统计：

- **正式简报**：文件名匹配 `YYYY-MM-DD-早间简报.md`
- **周报**：文件名匹配 `YYYY-Wxx-本周回顾.md`
- **月报**：文件名匹配 `YYYY-MM-月度回顾.md`
- **测试文件**：文件名中包含 test / 测试 / 通知测试（不含上述三类正式产出）
- **其他文件**：以上之外的任何文件
- **零字节文件**：Length -eq 0 的文件，注明属于哪个分类

**【关键判断】如果正式简报数量为 0，或存在零字节的正式简报：**
→ 不执行任何移动操作，直接发通知：
  title: ⚠️ 简报归档暂缓——源目录异常
  body: <target_month> 正式简报 0 篇（或存在零字节文件），已跳过归档，请手动检查。
  audience: owner
  channels: ["desktop"]
→ 然后结束任务。

如果扫描正常，在脑海中记住以下数字（后续验证要用）：
- 正式简报数、周报数、月报数、测试文件数、其他文件数、零字节文件数

### 3. 检查目标目录状态

检查目标路径 `<runtime.output.archive_root>/<target_month>` 是否存在。

**【三级处理】：**
a) 目标不存在 → 进入步骤 4。
b) 目标存在但为空目录（Get-ChildItem 无文件）→
   用 Remove-Item 删除该空目录，然后进入步骤 4。
c) 目标存在且有内容 →
   用 Rename-Item 将其重命名为 `archive/<target_month>_BCK_YYYYMMDD-HHMMSS`
   （时间戳用当前生效 config 时区的当前时间，如 20260701-010000），然后进入步骤 4。

### 4. 执行移动

- 先确保 archive 根目录存在，如不存在则创建。
- 用 Move-Item 将整个源目录一步移动到目标位置。

### 5. 移动后验证（三步）

a) Test-Path 源目录 → 应不存在（确认已移走）
b) Test-Path 目标目录 → 应存在
c) 用 Get-ChildItem 扫描目标目录，统计正式简报数量 → 应与步骤 2 的记录一致

如果任何一项验证不通过，发通知：
  title: 🚨 简报归档异常——移动后验证失败
  body: <target_month> 移动已完成但验证不通过，请手动检查源和目标目录。
  audience: owner
  channels: ["desktop"]
→ 然后结束任务。

### 6. 创建当月新目录

验证通过后，创建当前月份新目录：
New-Item -ItemType Directory `<runtime.output.root>/<current_month>`

（如 7/1 执行：target_month=2026-06 已归档，current_month=2026-07 被创建）

### 7. 生成 INDEX.md

在归档后的 `<runtime.output.archive_root>/<target_month>` 目录下生成 INDEX.md：

```markdown
# YYYY年M月 简报归档

归档时间：YYYY-MM-DD HH:MM（当前生效 config 时区）

| 日期 | 文件 | 大小 |
|------|------|------|
| MM-DD | 文件名.md | X KB |
| ... | ... | ... |

正式简报：X 篇
周报：Y 篇
月报：Z 篇
测试文件：A 个
其他文件：B 个
零字节文件：C 个
```

- 表格按日期排序，日报在前，周报/月报列于末尾（日期列分别显示 Wxx / YYYY-MM）。
- 大小列单位统一为 KB（文件小于 1 KB 显示 < 1 KB）。
- 补充更新（步骤 1b，或月报写回归档目录后由 `prompt/monthly-recap.md` 执行）：重新扫描目录全部文件，按本格式整体重写 INDEX.md；「归档时间」沿用原值（原 INDEX 缺失时写「未知」），其后加一行 `索引更新时间：YYYY-MM-DD HH:MM（当前生效 config 时区）`。只改 INDEX.md，不动其他文件。

### 8. 发桌面通知

```
title: 📦 简报已归档
body: YYYY年M月，正式简报 X 篇，周报 Y 篇，月报 Z 篇
audience: owner
channels: ["desktop"]
```

如果步骤 3 触发了 _BCK_ 重命名，通知 body 追加：
，原 archive 已备份为 <target_month>_BCK_YYYYMMDD-HHMMSS

## 运行边界

本任务只负责归档，不生成简报，不创建定时任务。
