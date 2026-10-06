// Daily Brief settings — Agent handoff requests (Issue #37 Phase C).
//
// "Agent handoff" means: build a plain-text request the user copies into a
// conversation with whatever Agent they already use. No API, no CLI dispatch,
// no deeplink, no session control, no vendor adapter — and the texts name no
// Agent product. Contracts live in the repository (SKILL.md,
// docs/deployment-modes.md, docs/portable-runtime-and-deployment.md); the
// requests point there and add only the context of this machine / this
// moment, so they never become a second source of truth.
//
// Pure functions (no DOM, no I/O). app.js builds the context;
// tests/settings-ui.test.js checks the texts under Node.
"use strict";
(function (root) {

const STAGES = [
  { key: "collector", name: "采集（Collector）", prompt: "prompt/collector-runtime.md" },
  { key: "writer_sender", name: "写作与发送（Writer/Sender）", prompt: "prompt/writer-sender-runtime.md" },
  { key: "supervisor", name: "监督兜底（Supervisor，建议保留，可选）", prompt: "prompt/gpt-supervisor-runtime.md" },
  { key: "recovery", name: "兜底检查（Recovery，建议保留，可选）", prompt: "prompt/recovery-policy.md" }
];

const MODES = {
  full: { id: "full", name: "一次完整运行", entry: "prompt/full-run.md" },
  staged: { id: "staged", name: "四阶段流水线", entry: "四个阶段 prompt" }
};

function sch(ctx) { return ctx.schedule || {}; }
const RECAPS = [
  { key: "weekly", name: "每周回顾", prompt: "prompt/weekly-runtime.md" },
  { key: "monthly", name: "每月回顾", prompt: "prompt/monthly-recap.md" },
  { key: "archive", name: "每月归档", prompt: "prompt/monthly-archive.md" }
];
// Issue #45: an absent trigger means "scheduled". In reminder mode the
// platform task only runs prompt/recap-reminder.md with the recap's key.
const REMINDER_PROMPT = "prompt/recap-reminder.md";
function recapTrigger(value) { const t = (value || {}).trigger; return t === undefined ? "scheduled" : t; }
function recapLine(task, value) {
  const v = value || {}, s = v.schedule || {}, t = recapTrigger(v);
  const when = (task.key === "weekly" ? (s.weekday || "?") : "每月 " + (s.day_of_month || "?") + " 日") + " " + (s.time || "?");
  const state = v.enabled === false ? "关闭" : v.enabled === true ? "启用" : "未知";
  if (t === "reminder") return task.name + "：" + state + " · 提醒我 / " + when + " 提醒 — 平台任务执行 " + REMINDER_PROMPT + "（" + task.key + "），回顾由用户之后手动执行 " + task.prompt;
  if (t === "scheduled") return task.name + "：" + state + " · 自动运行 / " + when + " — " + task.prompt;
  return task.name + "：" + state + " · 触发方式无效（" + JSON.stringify(t) + "）/ " + when + " — 先修正 config，不要改任务";
}
// Deployment-only task choices; no config mutation, runtime execution or scheduler I/O.
// The existing config-rules contract permits monthly/archive only on day 1.
function monthlyMaintenanceEligible(ctx) {
  const m = (ctx.recap || {}).monthly || {}, a = (ctx.recap || {}).archive || {};
  const ms = m.schedule || {}, as = a.schedule || {};
  return m.enabled === true && a.enabled === true && recapTrigger(m) === "reminder" && recapTrigger(a) === "reminder"
    && ms.day_of_month === 1
    && ms.day_of_month === as.day_of_month && typeof ms.time === "string"
    && /^([01][0-9]|2[0-3]):[0-5][0-9]$/.test(ms.time) && ms.time === as.time
    && typeof (ctx.profile || {}).timezone === "string" && !!ctx.profile.timezone.trim();
}
function recapReminderTasks(ctx, combineMonthly = false) {
  const combined = combineMonthly && monthlyMaintenanceEligible(ctx);
  const tasks = RECAPS.filter(t => {
    const v = (ctx.recap || {})[t.key] || {};
    return v.enabled === true && recapTrigger(v) === "reminder" && !(combined && t.key === "archive");
  });
  return tasks.map(t => ({
    task: combined && t.key === "monthly" ? "monthly-maintenance" : t.key,
    entry: REMINDER_PROMPT,
    schedule: Object.assign({}, ctx.recap[t.key].schedule),
    timezone: (ctx.profile || {}).timezone || ""
  }));
}
function reminderChoices(ctx) {
  if (!ctx.recap) return [];
  const describe = tasks => tasks.length ? tasks.map(t => "task=" + t.task).join(" + ") : "无启用的 reminder";
  const lines = ["## Reminder task 方案（互斥；不是平台 actual state）",
    "- 独立方案：" + describe(recapReminderTasks(ctx)) + "；Weekly reminder 始终独立。"];
  if (monthlyMaintenanceEligible(ctx)) {
    const s = ctx.recap.monthly.schedule;
    lines.push("- 合并方案（可选）：" + describe(recapReminderTasks(ctx, true)) + "；月报与归档共用每月 " + s.day_of_month + " 日 " + s.time + "（" + ctx.profile.timezone + "），只检查和发送一封合并提醒，不运行回顾或归档。",
      "- 先比较目标平台的实际 schedule/timezone（含时区换算和额外 recurrence 限制）及支持的 workspace/model/agent assignment；无法无歧义对应同一调度或执行设置时保持独立，不猜时间、不改 config。是否选择合并以用户授权为准，不能强制替换独立任务。");
  } else {
    lines.push("- 当前 config 不满足合并条件：保持独立方案，不自动创建 task=monthly-maintenance。只有 monthly/archive 都 enabled=true、trigger=reminder，day_of_month/time 相同且 config 时区明确时才可选合并。");
  }
  lines.push("- 一次只应用一个方案。选合并时停用/移除 task=monthly 与 task=archive 旧 reminder，不能同时保留三个；选独立时停用/移除 combined task。先检查实际任务，不从 config 或旧 config 推断平台已合并。",
    "- 若实际存在 task=monthly-maintenance，而当前配置已关闭一项、改为 scheduled 或 schedule 不兼容，明确列出 task diff：停用旧 combined task，按当前 enabled/trigger/schedule 恢复仍需的独立入口；不启用已关闭项，不合并自动执行任务，授权后再应用并回读。");
  return lines;
}
function runWindow(ctx) {
  const s = sch(ctx);
  return (s.collector || "?") + "–" + (s.recovery || "?") + "（" + ((ctx.profile && ctx.profile.timezone) || "config 时区") + "，含 " + (s.recovery || "?") + " 这一分钟）";
}

function background(ctx) {
  const p = ctx.profile || {}, s = sch(ctx), pf = ctx.platform || {};
  const lines = [
    "## 背景",
    "- 项目：Daily Brief（daily-brief-skill 仓库），每天早上生成并发送一份中文简报的 Agent Skill。",
    "- skill 目录：" + (ctx.skillRoot || "（尚未确认；先确认包含 SKILL.md 的仓库绝对路径，不从平台 workspace 猜测）"),
    "- 当前环境（Location Profile）：" + (p.name || p.id || "未知") + (p.id ? "（" + p.id + "，时区 " + (p.timezone || "?") + "）" : ""),
    "- 每日运行时刻（config schedule.*，config 时区）：采集 " + (s.collector || "?") + " / 写作发送 " + (s.writer_sender || "?") + " / 监督兜底 " + (s.supervisor || "?") + " / 兜底检查 " + (s.recovery || "?")
  ];
  if (ctx.recap) lines.push("- 长期任务期望状态（不代表平台实际状态）：", ...RECAPS.map(t => "  - " + recapLine(t, ctx.recap[t.key])));
  if (pf.platform) lines.push("- 这台电脑（来自环境检查）：" + [pf.os || pf.platform, pf.arch, pf.shell ? "PowerShell " + pf.shell : ""].filter(Boolean).join(" · "));
  return lines;
}

function rules(ctx, extra) {
  return [
    "",
    "## 必须遵守",
    "- 命令中的 <skill_root> 必须先替换为已核实的仓库绝对路径；不执行未替换的占位符，不以平台 cwd 代替。",
    "- 先读 SKILL.md、docs/deployment-modes.md、docs/portable-runtime-and-deployment.md，以仓库里的契约为准；文档和实际情况不一致时先告诉我，不要自行改文档。",
    "- 用户偏好只改唯一 config/daily-brief.config.json（按 scripts/settings/config-rules.json 的 preferences 登记）及全部 config/profiles/*/ 快照；不重建独立运行配置，不改 config schema、Profile、状态 / 证据格式和工作流语义。",
    "- 共享文件不写机器路径；数据/工具路径只由 machine-local runtime（默认 ~/.daily-brief/runtime.local.json）和 resolver 决定。平台任务中的 skill 入口绝对路径仅用于 bootstrap，不是 runtime/data path authority。任何地方都不保存密码、令牌等密钥。",
    "- 不要在每日运行时段 " + runWindow(ctx) + " 内修改配置、迁移或改定时任务。",
    "- 发送真实邮件、新建 / 修改 / 删除定时任务、删除文件之前，先说明具体变更；已有授权覆盖时直接执行，否则等我确认。"
  ].concat(extra || [], [
    "",
    "## 完成后",
    "- 运行 pwsh -NoProfile -File \"<skill_root>/scripts/validate-config.ps1\" 和 pwsh -NoProfile -File \"<skill_root>/scripts/doctor.ps1\"（以及与本次改动相关的 tests/ 测试）。",
    "- 告诉我：改了什么、在哪里、怎么验证的；哪些已经验证、哪些还没验证。"
  ]);
}

function join(parts) { return parts.flat().join("\n"); }

// 1. Complex settings (topics, weather places, search queries, …).
function settingsRequest(ctx, wish) {
  const pr = ctx.prefs || {};
  return join([
    "请帮我调整 Daily Brief 的简报设置。",
    "",
    "## 我想要的效果",
    wish && wish.trim() ? wish.trim() : "（在这里写你想要的效果，例如：深度阅读多关注城市规划 / 把天气地点换成杭州西湖区 / 周末暂停深度阅读）",
    "",
    background(ctx),
    "",
    "## 当前设置（来自 config）",
    "- 新闻：约 " + pr.newsTarget + " 条，最多 " + pr.newsMax + " 条；时效 " + pr.currentHours + " / " + pr.recentHours + " 小时，" + pr.expiryDays + " 天后过期",
    "- 深度阅读：" + (pr.deepOn ? "开启，每天 " + pr.deepTarget + " 篇，" + pr.dedupeDays + " 天内不重复" : "关闭"),
    "- 自动发送：" + (pr.autoSend ? "开启" : "关闭") + "；兜底检查：" + (pr.recoveryOn ? "开启" : "关闭"),
    "",
    "## 请这样做",
    "1. 设置窗口里已经能直接改的项：新闻条数与时效、新闻搜索词（三语发现和补充查询）、深度阅读的关注主题（Topic Library）与推荐优先顺序、备用发现查询（通用 fallback）、天气搜索词和附近地名、「定期回顾」页的回顾与归档开关、触发方式（自动运行 / 提醒我）与时刻。先指出窗口里的位置；复杂天气地点与来源、工程参数再由你协助修改。",
    "2. 说明会改哪些键、有什么影响，我确认后再改。天气地点等 Profile 字段只改当前环境（canonical + 当前 config/profiles/<id>/ 快照）。",
    "3. 改完运行 pwsh -NoProfile -File \"<skill_root>/tests/test-config-authority.ps1\"。",
    rules(ctx)
  ]);
}

// 2. One Doctor finding.
function doctorCheckRequest(ctx, check) {
  const c = check || {};
  const ctxLines = ctx.doctorContext || {};
  return join([
    "请帮我排查 Daily Brief 环境检查（Environment Doctor）发现的一个问题。",
    "",
    "## 检查结果",
    "- 检查项：" + c.title + "（id: " + c.id + (c.required ? "，运行必需" : "，可选能力") + "）",
    "- 状态：" + c.word + "（status: " + c.status + "，state: " + c.state + "）",
    "- 现象：" + c.summary,
    c.nextStep ? "- Doctor 建议的下一步：" + c.nextStep : "- Doctor 没有给出下一步。",
    c.factLines && c.factLines.length ? ["- 相关事实："].concat(c.factLines.map(l => "  - " + l)) : [],
    "- 检查所在进程：" + [ctxLines.platform, ctxLines.packaged ? "packaged=" + ctxLines.packaged : "", ctxLines.runtimeSource ? "runtime 来源 " + ctxLines.runtimeSource : ""].filter(Boolean).join("，"),
    "",
    background(ctx),
    "",
    "## 请这样做",
    "1. 在普通终端（不是某个打包应用里的进程）运行 pwsh -NoProfile -File \"<skill_root>/scripts/doctor.ps1\" -Json，确认这个问题是否依然存在。设置窗口这个进程看到的情况可能与其他进程不同；「无法确认」不等于故障。",
    "2. 找出原因，说明打算怎么处理，我确认后再动手。运行配置用 scripts/init-runtime.ps1 / scripts/migrate-runtime.ps1（迁移先不加 -Apply 看计划）；不要猜路径、不要创建替代目录、不要删除旧文件。",
    "3. 处理后再运行一次 Doctor，确认该项变为「正常」；如果它只能保持「需要注意」或「无法确认」，说明原因。",
    rules(ctx)
  ]);
}

// 3. The whole report (every non-ok check).
function doctorReportRequest(ctx, view) {
  const v = view || {};
  const items = (v.required || []).concat(v.optional || []).filter(c => c.lv !== "ok");
  return join([
    "请帮我检查这台电脑上的 Daily Brief 运行环境，并处理需要处理的问题。",
    "",
    "## 环境检查（Environment Doctor，来自设置窗口）",
    "- 结论：" + ((v.headline && v.headline.title) || "未完成") + (v.generatedAt ? "（" + v.generatedAt + "）" : ""),
    items.length ? items.map(c => "- [" + c.word + (c.required ? "·必需" : "·可选") + "] " + c.title + "（" + c.id + " / " + c.state + "）：" + c.summary + (c.nextStep ? " 下一步：" + c.nextStep : "")) : ["- 所有检查都是「正常」。"],
    "",
    background(ctx),
    "",
    "## 请这样做",
    "1. 在普通终端运行 pwsh -NoProfile -File \"<skill_root>/scripts/doctor.ps1\"，对照上面的结果；只有「异常」和必需项的「需要注意」需要处理，可选能力缺失不代表 Daily Brief 坏了。",
    "2. 按优先级给出处理计划，我确认后再动手；每一项处理后重新运行 Doctor。",
    rules(ctx)
  ]);
}

// 4. First deployment, in either mode.
function deployRequest(ctx, modeId) {
  const mode = MODES[modeId] || MODES.staged;
  const s = sch(ctx);
  const tasks = mode.id === "full"
    ? [
      "- 每天 " + (s.collector || "?") + "：Full Run — prompt/full-run.md。",
      "- 每天 " + (s.recovery || "?") + "（建议保留，可选）：Recovery — prompt/recovery-policy.md，不需要强模型。",
      "- 可选：每天 " + (s.supervisor || "?") + " 运行 prompt/gpt-supervisor-runtime.md 作为智能兜底。"
    ]
    : STAGES.map(st => "- 每天 " + (s[st.key] || "?") + "：" + st.name + " — " + st.prompt);
  return join([
    "请帮我在这台电脑上部署 Daily Brief，运行方式：" + mode.name + "。",
    "",
    background(ctx),
    "",
    "## 要建立的每日任务（时刻按 config 时区 " + ((ctx.profile && ctx.profile.timezone) || "?") + "；你的调度器若用别的时区请换算）",
    tasks,
    "",
    reminderChoices(ctx),
    ctx.recap ? "首次部署默认只处理 Daily；上述定期回顾方案供审阅，长期任务需单独授权或通过 schedule-sync 部署。" : [],
    "",
    "## 请这样做",
    "1. 先核实背景中的 skill_root 是包含 SKILL.md 的仓库绝对路径，以及平台 workspace/working directory 是否能访问它；两者可不同。根目录缺失时先向我确认，不猜测。下文仓库相对路径以 skill_root 为基准，通过绝对脚本路径运行 pwsh -NoProfile -File \"<skill_root>/scripts/doctor.ps1\"。本机运行配置未初始化：先问我数据目录和邮件工具，再运行 pwsh -NoProfile -File \"<skill_root>/scripts/init-runtime.ps1\"；Doctor 提示旧位置有副本：先运行 pwsh -NoProfile -File \"<skill_root>/scripts/migrate-runtime.ps1\" 看计划。",
    "2. 读 docs/deployment-modes.md 的 Scheduler task contract，不预读全部运行 prompt 或总结算法。先列出当前实际任务，检查运行方式以及你所在的平台能否提供：网页搜索与打开、读写本机文件、运行 pwsh、按时刻触发的定时任务" + (mode.id === "full" ? "、单个任务足够长的运行时间" : "") + "。缺少哪项先告诉我，不要用别的方式替代。",
    "3. 按 docs/deployment-modes.md 的唯一 canonical scheduler template，只替换任务名和 skill 入口绝对路径，列出具体任务差异及 minimal task prompt，确认后再建立；已有授权覆盖时不重复确认。时刻、时区、enabled 和平台支持的 workspace/model/agent assignment 放在任务元数据，不复制规则、config 值、数据/工具路径或 evidence/status 字段。",
    "4. 有 scheduler 控制能力且变更已获授权时直接创建/更新任务并回读，不停在教程；无控制能力时输出同一份人工 task spec，明确 actual state 未验证。回读实际 task name、enabled state、schedule/timezone 和 task prompt；平台支持时还检查 workspace/working directory、model/agent assignment。实际 task prompt 必须保持 canonical minimal prompt，若被 Agent 或平台扩写则验收失败；无法读取的字段明确未验证。",
    "5. 第一次验证请先和我约定：不想发出真实邮件时，先在 Daily Brief 设置窗口关闭「自动发送」；兜底脚本可以加 -DryRun 只做检查。",
    rules(ctx, mode.id === "full" ? ["- 「一次完整运行」与四阶段共用同一份 config 和同样的证据 / 状态文件，不需要为它新增或修改任何配置项。"] : [])
  ]);
}

// 5. Schedule changed in config -> the user's Agent updates its tasks.
function scheduleSyncRequest(ctx, before) {
  const s = sch(ctx), b = before && before.daily || before || {};
  const changed = STAGES.filter(st => b[st.key] && b[st.key] !== s[st.key]);
  return join([
    "请帮我把 Daily Brief 的定时任务同步到新的运行时刻。",
    "",
    "## 变化（config schedule.*，时区 " + ((ctx.profile && ctx.profile.timezone) || "?") + "）",
    changed.length ? changed.map(st => "- " + st.name + "：" + b[st.key] + " → " + s[st.key]) : STAGES.map(st => "- " + st.name + "：" + (s[st.key] || "?")),
    "- Collector 与 Writer/Sender 必需；Supervisor 与 Recovery 是建议保留的可选兜底。",
    ctx.recap ? RECAPS.map(t => { const was = before && before.recap ? recapLine(t, before.recap[t.key]) : null, now = recapLine(t, ctx.recap[t.key]); return "- " + (was && was !== now ? was + " → " : "") + now; }) : [],
    "",
    background(ctx),
    "",
    reminderChoices(ctx),
    "",
    "## 请这样做",
    "1. config 里的时刻只是声明，不会自动改你平台上的任务。先核实 skill_root 绝对路径及平台 workspace/working directory 的访问权限；两者可不同，缺少根目录先向我确认，不猜测。仓库相对路径以 skill_root 为基准。读取 docs/deployment-modes.md 的 Scheduler task contract 并先列出实际任务，判断属于「一次完整运行」还是「四阶段流水线」，不要新建重复任务。",
    "2. 核对每日及 Weekly / Monthly / Archive 的 enabled、触发方式（trigger）、触发日、时刻与时区；只有月回顾与归档都启用且都自动运行时，月回顾才有截止时间（归档时刻减去 10 分钟），回顾须先完成；任一方为提醒或归档关闭时没有截止时间。给出具体差异及 minimal task prompt；已有授权覆盖时直接执行，否则我确认后再修改。只使用 docs/deployment-modes.md 的唯一 canonical scheduler template 替换任务名和入口绝对路径；时刻、时区和平台支持的执行设置放在元数据，不复制规则或 config 值。",
    "3. 每个回顾只由一个平台入口覆盖（可选 combined reminder 覆盖 monthly + archive）：「自动运行」（trigger=scheduled，缺省）到点执行它的入口 prompt；「提醒我」（trigger=reminder）到点只执行 " + REMINDER_PROMPT + "，模板的任务名指定 task=weekly / task=monthly / task=archive，满足条件且选择合并时用 task=monthly-maintenance；入口绝对路径仅用于 bootstrap，不写规则、时区、时刻、数据/工具路径或邮箱。换了触发方式时，用新任务替换旧任务，不要两个都留；关闭（enabled=false）的回顾，问我是暂停还是删除。提醒任务要用本机邮件工具发信，先用 pwsh -NoProfile -File \"<skill_root>/scripts/resolve-runtime.ps1\" -Stage reminder 确认可用；验证提醒时先让它「只预览」，不要发出真实邮件。",
    "4. 有 scheduler 控制能力且已获授权时直接更新并回读；无能力时输出同一份人工 task spec 并标明 actual state 未验证。回读实际 task name、enabled state、schedule/timezone 和 task prompt，核对触发方式与 config 一致；平台支持时核对 workspace/working directory、model/agent assignment。实际 task prompt 必须保持 canonical minimal prompt，被 Agent 或平台扩写则验收失败；无法读取的字段明确未验证。",
    rules(ctx)
  ]);
}

// 6. Non-Windows / unverified platform.
function adaptationRequest(ctx) {
  return join([
    "请帮我把 Daily Brief 适配到这台电脑的系统上。Daily Brief 目前只在 Windows + PowerShell 7 上做过真机验证；它的 Core 与平台无关，需要适配的只是外围部分。",
    "",
    background(ctx),
    "",
    "## 请这样做",
    "1. 检测这台电脑：操作系统与版本、CPU 架构、shell，以及是否有 PowerShell 7（pwsh）；可用的浏览器；系统定时器（如 cron / launchd / 其他）；桌面通知方式；文件系统（用户目录位置、大小写敏感、路径分隔符）。然后运行 pwsh -NoProfile -File \"<skill_root>/scripts/doctor.ps1\"（没有 pwsh 时先告诉我）。",
    "2. 列出哪些 Core 部分可以原样使用（config 与 Location Profile、偏好登记 scripts/settings/config-rules.json、prompt / 工作流契约、validator 与测试、设置窗口的 HTML/CSS/JS、Doctor 结果格式、运行配置与迁移语义），哪些外围需要适配（启动器 Daily Brief 设置.cmd、浏览器启动、桌面通知 scripts/notify-desktop.ps1、定时任务、外部工具发现）。依据是 docs/portable-runtime-and-deployment.md 第 7 节和 docs/deployment-modes.md 第 6 节。",
    "3. 只适配这些外围 glue。不改 config schema、偏好语义、Location Profile、状态 / 证据格式和工作流行为；本机运行配置仍然放在 ~/.daily-brief/runtime.local.json。",
    "4. 适配前把计划和要新增 / 修改的文件列给我确认；适配后运行全部测试（tests/ 下的 test-*.ps1）和 Doctor，并把结果告诉我。",
    "5. 明确列出：哪些能力已经在这台电脑上验证；哪些尚未验证或无法提供（例如没有桌面通知时兜底检查只能写入运行输出）。不要宣称这个系统已被正式支持。",
    rules(ctx)
  ]);
}

const handoffTools = { STAGES, MODES, monthlyMaintenanceEligible, recapReminderTasks, settingsRequest, doctorCheckRequest, doctorReportRequest, deployRequest, scheduleSyncRequest, adaptationRequest };

if (typeof module !== "undefined" && module.exports) module.exports = handoffTools;
else root.handoffTools = handoffTools;

})(typeof window !== "undefined" ? window : globalThis);
