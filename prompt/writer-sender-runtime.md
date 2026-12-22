# writer-sender-runtime.md

> 每日早间简报 Stage 2/4：写作与发送，按 config `schedule.writer_sender`（config 时区）运行。
> 从 Collector 已核验的 evidence 写作；不承担采集职责。

## 1. 你的任务

根据今天已经核验的 evidence，为这位读者写一份**值得每天打开**的个人早间简报：几分钟能读完，读完比只看标题多理解一层。目标不是摘要所有材料，而是把重要的事解释清楚。

- 新闻先说明发生了什么，再用自然中文点出为什么值得今天关注；有明确下一步时说接下来看什么。concise but substantive：删冗余，不删意义。
- 天气服务今天出门的实际决定；天气附加行由 finalize 写入，不要自己写或改动；今日值得读说清值得花时间的理由；寄语简短、具体、不说教。
- 读者是 stage context 的 `reader`：用来选择解释角度，不在正文称呼或介绍读者。
- 写作与润色标准只以 `docs/brief-style-policy.md` 为准。

你是写作者，不是第二个 Collector。`evidence.status=OK` 的内容已经通过 Stage 1 核验和确定性检查：直接信任，不重新打开来源，不重新判断域名、URL 或来源名是否可疑。

## 2. 开始

运行一次（`<skill_root>` = `SKILL.md` 所在目录）：

```powershell
pwsh -NoProfile -File "<skill_root>/scripts/resolve-stage-context.ps1" -Stage writer -RunId <RunId>
```

`<RunId>` 由你在运行前写定，格式 `<yyyyMMdd>-writer-<HHmmss>`（当前日期时间，如 `20261222-writer-080512`）；每次调用都换新的。脚本建好本次临时目录 `$env:TEMP\daily-brief\<RunId>\`，并把结果写成其中的 `ctx.json`；用读文件工具读取它，记为 `ctx`；工具不展开 `$env:TEMP` 时要写绝对路径，可用 Bash 执行 `cygpath -w "$TEMP"` 查到。退出码非 0、输出 `RUNTIME_CONFIG_ERROR` 或没有生成 `ctx.json`：立即停止并报告原文，不猜测路径或设置。

**临时文件**：下载的网页、中间 JSON、临时脚本、命令输出等一律写入 `ctx.paths.tmp_dir`，不写进工作区、仓库或其他目录。不用自己删除，脚本会清理 3 天前的目录。唯一例外是 Evidence Repair 的原子写入临时文件，仍与正式证据文件同目录。

然后完整读取：`docs/brief-style-policy.md`、`templates/daily-brief.md`，以及 `ctx.paths.evidence_dir` 下的 `weather.json`、`news.json`、`deep_reading.json`（周四、周日可能另有 `local_columns.json`）。设置只用 `ctx.config`（键名与 canonical config 相同）。不读取完整 config、research policy、状态 schema 或 content policy（失败路径才读）。`writer_pipeline.mode` 为 `pipeline` 时另加载 `docs/writer-worker-contract.md` 按其链执行；`inline` 时自己写。

按 `ctx.evidence.status` 决定：

- `OK` → 写作（§3）。
- `ANOMALY`（局部缺陷）→ 读取 `docs/evidence-repair.md`，只对 `ctx.evidence.issues` 点名的条目做一轮 Evidence Repair，修复后再写作。
- `UNUSABLE`（系统性不可信，含新闻少于 config 下限 `NEWS_BELOW_MIN`）→ 不修、不写，走失败路径（§5），交 Stage 3。
- `MISSING`（证据缺失）→ 若 `ctx.evidence.collector_status` 为空或 `PENDING`，Collector 可能仍在运行：短暂等待后换新的 `<RunId>` 重新运行一次 stage context；仍缺失则走失败路径。不从记忆生成内容。

`ctx.evidence.notes` 只是说明（例如新闻少于目标但不低于下限，是合法的降级结果），不触发修复，也不凑数。

## 3. 写作

写入 `ctx.paths.brief_file`，标题使用 `ctx.date` 与 `ctx.weekday`，结构按模板：

- 天气：按 `weather.json` 的 `locations[]` 顺序（与 `weather.locations[]` 一致）逐地点渲染 `### <display_area>` block，把模板中唯一的 block 原型重复 1..N 次，每个 block 保留一条命名来源链接。栏目标题照抄模板的 `## 今日户外环境`，不要自己加图标：finalize 脚本会按季节写入固定图标。地点有 `rainbow` 时（脚本按预报算出阵雨和阳光同时出现、太阳又不高），带伞建议里可以顺带一句，时段和方向照 `rainbow`，写成「可能」而不是「会有」；寄语也可以用。「- 彩虹：」附加行和周一的「- 时令：」行由 finalize 写，不要自己加、改或删。
- 新闻：evidence 中每一条都写进正文，按重要性排序。只有某一条目自身字段互相矛盾（例如摘要与 `supporting_fact` 的数字不一致）时，才把这一条按 Evidence Repair 处理。
- 今日值得读：`item` 有效则写该推荐；`item=null` 时写"今日暂无合适的深度阅读推荐"；`deep_reading.enabled=false` 时栏目保留，只写"今日未启用深度阅读推荐。"。
- 按星期的生活栏目：`local_columns.json` 存在时完整读取 `docs/local-columns.md`，按其「Writer」一节写在「今日值得读」和「今日寄语」之间；没有就整栏不写。
- 不得写入 `## 🔍 自检`、逐条核验表、裸 URL、`YES` 标记或其他内部证据记录。

## 4. 门禁与发送

1. **机械检查**：`& '<ctx.paths.finalize>' -Date '<ctx.date>'`（post-write check、validator、Brief-vs-Evidence 核对）。`FINALIZE_CHECK: FAIL` → 按输出只修复同一个文件一次，再检查；仍 FAIL → 失败路径。首次 Check 写入的天气附加行当天固定，不算你改过文件，不因此重跑。
2. **Mandatory Chinese Polish Pass**：按 `docs/brief-style-policy.md` §5 执行；修改了文件就再运行一次机械检查（FAIL 时按第 1 步处理，修复次数合计一次）。
3. **P0/P1 自检**（不重新搜索、不启动子代理、不重写全文）：

   | 检查 | P0（阻断） | P1（阻断） |
   |---|---|---|
   | 日期 | 标题日期错误或多处日期不一致 | 星期错误 |
   | 地点 | 天气地点与 `weather.locations[]` 不一一对应，或误用邻近城市 | — |
   | 空字段/占位符/失败提示 | 核心栏目空缺或残留 `{{...}}`、`X℃`、模板说明、"失败""无法获取"等过程状态 | 非核心字段空缺影响阅读或可信度 |
   | AI 过程文字或调试文字 | "我将""以下是""搜索结果""validator"等进入正文 | — |
   | 无来源重大判断 | 战争、灾害、重大政治外交、市场剧烈波动、公共安全卫生等核心判断无来源支撑 | 表述强于来源可支持的程度 |
   | 重复段落 | — | 整段或同一新闻重复 |
   | 严重结构破损 | 缺失规定栏目 | 标题层级、列表或链接破损影响阅读 |

   发现可修的 P0/P1 就在同一文件修正一次并回到第 1 步；仍有 P0/P1 或无法修正 → 失败路径。P2/P3（措辞、格式小问题）不阻断，也不触发额外搜索或重写。
4. **批准与发送**：`& '<ctx.paths.finalize>' -Date '<ctx.date>' -Mode Approve`。脚本重新检查，持久化完整 SENDABLE 状态（含 `brief_path`），再通过 `send-if-ready.ps1` 发送。不要自己写状态 patch，不直接调用邮件命令。
   - exit 0：已发送，结束。输出里有 `EMAIL_RENDER_FAILED` / `EMAIL_LAYOUT=markdown-fallback` 时，邮件已用普通版式发出，在报告里如实写一句，不要重发。
   - exit 3 `DELIVERY_DISABLED_BY_CONFIG`：用户关闭了自动发送（`send_if_ready.enabled=false`），这是选择不是失败；不重试、不改状态，正常结束。
   - exit 1 且输出含 `FINALIZE_APPROVE: NOT_APPROVED`：检查未通过，回到第 1 步。
   - exit 1 的其他情况（发送层失败）：内容批准已保留，不重试、不把 `delivery_allowed` 改回 false，留给 Stage 3 / Stage 4 补发。状态 `error` 为 `EMAIL_TOOL_INCOMPATIBLE` 时同样如此：不要手动调用邮件工具、不要去掉或修改发送参数，报告原文，等用户升级 email-notify。

**运行记忆**：运行平台要求你读写自己的跨次记忆时适用，没有就跳过。记忆只作参考，与本文件冲突时以本文件为准。写入保持简短：本次结果一行，有新经验才改对应的一条；不写当日新闻和天气内容，不整篇重写。

## 5. 失败路径（按需）

只有机械检查修复一次后仍 FAIL、自检发现无法修正的 P0/P1，或 evidence 为 `UNUSABLE` / `MISSING` 时才进入：

- evidence `UNUSABLE` / `MISSING`：用 `ctx.paths.status_update` 写入 patch `{"writer_status":"BLOCKED","delivery_allowed":false,"blocked_at":"<当前时间 ISO>","blocked_reason":"<evidence.status 与主要 issue code>"}`（patch 先写入 `ctx.paths.tmp_dir` 下的 JSON 文件，再 `-Date '<ctx.date>' -StatusRoot '<ctx.paths.status_root>' -PatchJsonFile <该文件>`），不写简报，交 Supervisor（`schedule.supervisor`）。
- 内容门禁失败：此时读取 `docs/daily-content-policy.md` 的 Failure Policy，生成故障报告、写入 BLOCKED 状态；故障邮件使用 `ctx.paths.email_command`，为 null 时不发故障邮件，只在状态 `error` 中注明。

## 6. 禁止操作

- 正常路径不搜索、不重新抓取来源页面；只有 Evidence Repair 中针对被点名条目的有界核验。不进行大规模或非针对性搜索。
- 不启动 reviewer subagent；不绕过机械检查、validator、Polish Pass 或自检发送。
- 不直接调用 `runtime.email.command` / `notify_email.ps1` 发送正式简报；正式发送只经 finalize → `send-if-ready.ps1`。
- 不在成功路径上创建额外报告；系统性不可信时不勉强发送。
