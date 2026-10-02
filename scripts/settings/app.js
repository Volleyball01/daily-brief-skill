// Daily Brief 设置 — UI (Issue #18 Phase 2).
//
// Three layers: 日常设置 (environment switch + what the brief contains),
// 偏好设置 (a few real user preferences, in plain language), 工程状态
// (health only; changes go through the Agent). No raw JSON is shown.
//
// Edits are made on a draft copy of the two canonical configs, turned into
// minimal text edits by engine.js (planWrites also fans shared fields out to
// every config/profiles/<id>/ snapshot and profile fields to the active one)
// and handed to settings-server.ps1, which validates, backs up, writes and
// rolls back. Profile switches are delegated to scripts/switch-profile.ps1.
"use strict";
(function () {

const BRIEF = "daily-brief.config.json";
const RUNTIME = "daily-runtime.config.json";

const S = {
  token: null, engine: null,
  files: {}, canonical: [], ws: null, orig: {}, draft: {},
  workspace: "", runWindow: null, activeId: "", profiles: [],
  health: null, loadError: "", staleExternal: false, busy: false, gone: false,
  tab: "daily", subjectModel: null, uiErrors: {}
};

const $ = (sel) => document.querySelector(sel);

// ---------------------------------------------------------------
// Small helpers
// ---------------------------------------------------------------

function el(tag, attrs, ...kids) {
  const n = document.createElement(tag);
  if (attrs) for (const [k, v] of Object.entries(attrs)) {
    if (v == null || v === false) continue;
    if (k === "class") n.className = v;
    else if (k === "svg") n.innerHTML = v; // trusted static icon markup only
    else if (k.startsWith("on")) n.addEventListener(k.slice(2), v);
    else n.setAttribute(k, v === true ? "" : String(v));
  }
  for (const c of kids.flat(Infinity)) if (c != null && c !== false) n.append(c.nodeType ? c : String(c));
  return n;
}

const ICON = {
  sun: '<svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="4"/><path d="M12 2.5v2M12 19.5v2M2.5 12h2M19.5 12h2M5.3 5.3l1.4 1.4M17.3 17.3l1.4 1.4M5.3 18.7l1.4-1.4M17.3 6.7l1.4-1.4"/></svg>',
  news: '<svg viewBox="0 0 24 24"><rect x="3.5" y="4.5" width="17" height="15" rx="2"/><path d="M7 9h10M7 12.5h10M7 16h6"/></svg>',
  book: '<svg viewBox="0 0 24 24"><path d="M4 5.5c2.5-1 5.5-1 8 .8 2.5-1.8 5.5-1.8 8-.8v13c-2.5-1-5.5-1-8 .8-2.5-1.8-5.5-1.8-8-.8z"/><path d="M12 6.3v13"/></svg>',
  mail: '<svg viewBox="0 0 24 24"><rect x="3" y="5.5" width="18" height="13" rx="2"/><path d="m4 7 8 6 8-6"/></svg>',
  shield: '<svg viewBox="0 0 24 24"><path d="M12 3 5 6v5.5c0 4.3 3 7.9 7 9.5 4-1.6 7-5.2 7-9.5V6z"/><path d="m9 12 2 2 4-4"/></svg>',
  up: '<svg viewBox="0 0 24 24"><path d="m6 15 6-6 6 6"/></svg>',
  down: '<svg viewBox="0 0 24 24"><path d="m6 9 6 6 6-6"/></svg>',
  x: '<svg viewBox="0 0 12 12"><path d="M2 2l8 8M10 2 2 10"/></svg>',
  grip: '<svg viewBox="0 0 12 12"><circle cx="4" cy="2.5" r="1.1"/><circle cx="8" cy="2.5" r="1.1"/><circle cx="4" cy="6" r="1.1"/><circle cx="8" cy="6" r="1.1"/><circle cx="4" cy="9.5" r="1.1"/><circle cx="8" cy="9.5" r="1.1"/></svg>',
  check: '<svg viewBox="0 0 24 24"><path d="m5 12.5 4.5 4.5L19 7.5"/></svg>',
  alert: '<svg viewBox="0 0 24 24"><path d="M12 8v5M12 16.5v.5"/><circle cx="12" cy="12" r="9"/></svg>',
  dots: '<svg viewBox="0 0 24 24"><path d="M7 12h.01M12 12h.01M17 12h.01"/></svg>',
  question: '<svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="9"/><path d="M9.6 9.3a2.5 2.5 0 0 1 4.8.9c0 1.7-2.4 2.2-2.4 3.6M12 17v.01"/></svg>'
};

function toast(msg) {
  const t = $("#toast");
  t.textContent = msg;
  t.classList.add("show");
  clearTimeout(toast.timer);
  toast.timer = setTimeout(() => t.classList.remove("show"), 2600);
}

async function copyText(text, done) {
  try { await navigator.clipboard.writeText(text); toast(done || "已复制"); }
  catch (e) { toast("复制失败，请手动选择文字复制"); }
}

function hoursLabel(h) { return h % 24 === 0 ? (h / 24) + " 天" : h + " 小时"; }

function tzInfo(tz) {
  try {
    const parts = new Intl.DateTimeFormat("en-GB", { timeZone: tz, hour: "2-digit", minute: "2-digit", hour12: false, timeZoneName: "shortOffset" }).formatToParts(new Date());
    const get = (t) => (parts.find(p => p.type === t) || {}).value || "";
    return { now: get("hour") + ":" + get("minute"), offset: get("timeZoneName").replace("GMT", "UTC") };
  } catch (e) { return { now: "", offset: "" }; }
}

const { todayInZone, formatNetDate, DATE_STYLES, buildSubject, parseSubject } = window.subjectTools;

// Date the Daily Brief run would use right now: active profile timezone.
function briefToday() {
  const tz = (S.orig[BRIEF] && S.orig[BRIEF].timezone) || undefined;
  try { return todayInZone(tz); } catch (e) { return todayInZone(undefined); }
}

// ---------------------------------------------------------------
// Server API
// ---------------------------------------------------------------

function initToken() {
  try { S.clientId = sessionStorage.getItem("daily-brief-settings-client") || ""; } catch (e) { S.clientId = ""; }
  if (!/^[0-9a-f]{16,64}$/.test(S.clientId)) {
    S.clientId = Array.from(crypto.getRandomValues(new Uint8Array(16)), b => b.toString(16).padStart(2, "0")).join("");
    try { sessionStorage.setItem("daily-brief-settings-client", S.clientId); } catch (e) { /* ignore */ }
  }
  const m = /[#&]t=([0-9a-f]+)/.exec(location.hash);
  if (m) {
    S.token = m[1];
    try { sessionStorage.setItem("daily-brief-settings-token", m[1]); } catch (e) { /* ignore */ }
    history.replaceState(null, "", location.pathname);
  } else {
    try { S.token = sessionStorage.getItem("daily-brief-settings-token"); } catch (e) { /* ignore */ }
  }
}

async function api(method, path, body) {
  let res;
  try {
    res = await fetch(path, {
      method, cache: "no-store",
      headers: Object.assign({ "X-Settings-Token": S.token || "", "X-Settings-Client": S.clientId }, body ? { "Content-Type": "application/json" } : {}),
      body: body ? JSON.stringify(body) : undefined
    });
  } catch (e) {
    serverGone();
    throw e;
  }
  let data = {};
  try { data = await res.json(); } catch (e) { /* ignore */ }
  if (res.status === 403) serverGone();
  return { status: res.status, ok: res.ok && !!data.ok, data };
}

function serverGone() {
  if (S.gone) return;
  S.gone = true;
  const o = $("#overlay");
  o.replaceChildren(el("div", null,
    el("h2", null, "设置窗口已与本机服务断开"),
    el("p", null, "可能是闲置太久自动关闭了。请关闭这个窗口，再双击项目里的「Daily Brief 设置.cmd」重新打开。")));
  o.hidden = false;
}

function baseShas() {
  const b = {};
  for (const [rel, f] of Object.entries(S.files)) b[rel] = f.sha;
  return b;
}

async function loadState() {
  const r = await api("GET", "/api/state");
  if (!r.ok) throw new Error(r.data.message || "无法读取配置。");
  const E = S.engine;
  const files = {};
  S.loadError = "";
  try {
    for (const [rel, f] of Object.entries(r.data.files)) files[rel] = { text: f.text, sha: f.sha, value: E.parseJsonStrict(f.text, "config/" + rel) };
  } catch (e) {
    S.loadError = e.message;
  }
  S.files = files;
  S.canonical = r.data.canonical;
  S.workspace = r.data.workspace;
  S.runWindow = r.data.runWindow;
  S.staleExternal = false;
  S.uiErrors = {};
  if (!S.loadError && !(files[BRIEF] && files[RUNTIME])) S.loadError = "缺少 config/" + BRIEF + " 或 config/" + RUNTIME + "。";
  if (S.loadError) { renderAll(); return; }

  S.ws = { files: {} };
  for (const name of S.canonical) S.ws.files[name] = { canonical: files[name], snapshots: {} };
  for (const rel of Object.keys(files)) {
    const m = /^profiles\/([^/]+)\/(.+)$/.exec(rel);
    if (m && S.ws.files[m[2]]) S.ws.files[m[2]].snapshots[m[1]] = files[rel];
  }
  S.orig = {}; S.draft = {};
  for (const name of S.canonical) { S.orig[name] = files[name].value; S.draft[name] = E.clone(files[name].value); }
  S.activeId = String(E.getPath(S.orig[BRIEF], ["profile", "id"]) || "");
  S.profiles = Object.keys(S.ws.files[RUNTIME].snapshots).sort().map(id => {
    const v = S.ws.files[RUNTIME].snapshots[id].value;
    return {
      id,
      name: (v.profile && v.profile.display_name) || id,
      timezone: v.timezone || "",
      areas: ((v.weather && v.weather.locations) || []).map(l => l.display_area).filter(Boolean)
    };
  }).sort((a, b) => (b.id === S.activeId) - (a.id === S.activeId));
  const subj = E.getPath(S.orig[BRIEF], ["email", "subject_format"]) || "";
  S.subjectModel = parseSubject(subj);
  renderAll();
}

async function refreshHealth() {
  S.health = null;
  renderEng(); renderChip();
  const r = await api("GET", "/api/health");
  S.health = r.ok ? r.data : { error: r.data.message || "无法完成检查" };
  renderEng(); renderChip();
  // The config check gates saving / switching: refresh what depends on it.
  renderBanners(); renderDaily(); updateSavebar();
}

async function checkExternalChanges() {
  if (S.busy || S.gone || S.loadError) return;
  const r = await api("GET", "/api/state");
  if (!r.ok) return;
  S.runWindow = r.data.runWindow;
  const now = {};
  for (const [rel, f] of Object.entries(r.data.files)) now[rel] = f.sha;
  const before = baseShas();
  const same = Object.keys(now).length === Object.keys(before).length && Object.keys(now).every(k => before[k] === now[k]);
  if (same) { renderBanners(); updateSavebar(); return; }
  if (!changedDefs().length) {
    await loadState();
    refreshHealth();
    toast("配置在别处有更新，已自动载入");
  } else {
    S.staleExternal = true;
    renderBanners(); updateSavebar();
  }
}

// ---------------------------------------------------------------
// Settings model (user-facing setting ↔ config path)
// ---------------------------------------------------------------

function settingDefs() {
  const E = S.engine;
  const list = (v, empty) => (Array.isArray(v) && v.length ? v.join("、") : empty);
  // Registered preferences are written to every file the registry lists
  // (config-rules.json "preferences"), so one value stays the only value.
  const files = (id) => E.preferenceFiles(id) || [RUNTIME, BRIEF];
  const defs = [
    { id: "region", label: "新闻地区优先顺序", files: files("news.region_order"), path: ["news", "region_order"], fmt: v => (v || []).join(" → ") },
    { id: "sources", label: "优先参考的新闻来源", files: files("news.preferred_sources"), path: ["news", "preferred_sources"], fmt: v => list(v, "（空）") },
    { id: "subject", label: "邮件标题", files: files("email.subject_format"), path: ["email", "subject_format"], fmt: v => "「" + formatNetDate(String(v || ""), briefToday()) + "」" }
  ];
  const locs = E.getPath(S.orig[RUNTIME], ["weather", "locations"]) || [];
  locs.forEach((l, i) => defs.push({
    id: "nearby" + i, label: "天气附近参考 · " + (l.display_area || l.location), files: [RUNTIME, BRIEF],
    path: ["weather", "locations", i, "nearby_reference"], fmt: v => list(v, "（无）"), local: true
  }));
  return defs;
}

function readSetting(def, which) { return S.engine.getPath(S[which][def.files[0]], def.path); }

function writeSetting(def, value) {
  const E = S.engine;
  for (const f of def.files) {
    const parent = E.getPath(S.draft[f], def.path.slice(0, -1));
    if (parent == null || typeof parent !== "object") continue;
    const key = def.path[def.path.length - 1];
    if (Array.isArray(value) && !value.length && !E.hasPath(S.orig[f], def.path)) delete parent[key];
    else parent[key] = E.clone(value);
  }
  renderPrefs();
  updateSavebar();
}

function changedDefs() {
  if (S.loadError || !S.engine) return [];
  return settingDefs().filter(d => !S.engine.deepEqual(readSetting(d, "orig"), readSetting(d, "draft")));
}

function draftIssues() {
  const out = [];
  for (const f of S.canonical) for (const i of S.engine.validateConfig(S.draft[f], f)) if (i.severity === "error") out.push(i);
  return out;
}

function issuesFor(def) {
  return draftIssues().filter(i => def.path.every((p, n) => i.path[n] === p));
}

function hasUiErrors() { return Object.values(S.uiErrors).some(Boolean); }

// ---------------------------------------------------------------
// Render: shell
// ---------------------------------------------------------------

function renderAll() {
  renderBanners();
  renderDaily();
  renderPrefs();
  renderEng();
  renderChip();
  updateSavebar();
  $("#foot").replaceChildren(
    "正在管理：", el("strong", null, (S.workspace || "Daily Brief") + " / config"),
    " · 每次保存前都会校验并自动备份");
}

function renderBanners() {
  const area = $("#banner-area");
  area.replaceChildren();
  if (S.loadError) {
    area.append(el("div", { class: "banner err" }, el("span", null, "配置文件无法读取：" + S.loadError + " 请让 Agent 协助修复，修复前无法修改设置。")));
  }
  if (S.runWindow && S.runWindow.inWindow) {
    const w = S.runWindow;
    area.append(el("div", { class: "banner warn" }, el("span", null,
      "现在是 " + w.localTime + "，在 Daily Brief 每日运行时段 " + w.start + "–" + w.end + " 内（含 " + w.end + " 兜底检查启动的这一分钟）。为了不影响今天的简报，" + w.resume + " 起才能保存或切换环境。")));
  }
  if (S.staleExternal) {
    area.append(el("div", { class: "banner err" },
      el("span", null, "配置文件刚刚在别处被修改过。为避免覆盖，请重新载入后再改（你在这里的修改会被放弃）。"),
      el("button", { class: "btn small", type: "button", onclick: async () => { await loadState(); refreshHealth(); } }, "重新载入")));
  }
  const reason = gate().reason;
  if (reason === "config_error" || reason === "config_unknown") {
    area.append(el("div", { class: "banner " + (reason === "config_error" ? "err" : "warn") },
      el("span", null, reason === "config_error"
        ? "配置一致性检查发现问题，保存和切换环境已暂停。"
        : "暂时无法确认配置一致性，因此保存和切换环境暂停。"),
      el("button", { class: "btn small", type: "button", onclick: () => selectTab("eng") }, "查看工程状态")));
  }
}

// Save / switch gate (engine.js settingsGate): run window, stale files, load
// errors, and config/ consistency (fail closed until validate-config says ok).
// Machine-runtime visibility is not part of it.
function gate() { return window.settingsGate(S); }
function actionsBlocked() { return gate().blocked; }

function updateSavebar() {
  const n = changedDefs().length;
  const bar = $("#savebar");
  bar.classList.toggle("show", n > 0);
  $("#savebar-text").textContent = n ? "有 " + n + " 处修改还没保存" + (gate().reason === "config_checking" ? " · 正在确认配置一致性…" : "") : "";
  $("#btn-save").disabled = actionsBlocked() || hasUiErrors() || draftIssues().length > 0;
  $("#btn-discard").disabled = S.busy;
}

function section(title, sub, ...body) {
  return el("div", { class: "section" },
    el("div", { class: "section-head" }, el("h2", { class: "section-title" }, title), sub ? el("p", { class: "section-sub" }, sub) : null),
    body);
}

// ---------------------------------------------------------------
// Render: 日常设置
// ---------------------------------------------------------------

function renderDaily() {
  const p = $("#panel-daily");
  p.replaceChildren();
  if (S.loadError) return;
  const E = S.engine, rt = S.orig[RUNTIME], br = S.orig[BRIEF];

  const envs = el("div", { class: "envs" }, S.profiles.map(pr => {
    const current = pr.id === S.activeId;
    const tz = tzInfo(pr.timezone);
    return el("div", { class: "env" + (current ? " current" : "") },
      el("div", { class: "env-name" }, pr.name),
      el("div", { class: "env-meta" },
        el("span", null, el("span", { class: "k" }, "天气"), pr.areas.join("、") || "—"),
        el("span", null, el("span", { class: "k" }, "时间"), (tz.now ? "当地 " + tz.now + " · " : "") + (tz.offset || pr.timezone))),
      el("div", { class: "env-foot" },
        current ? el("span", { class: "badge" }, "正在使用") : el("span"),
        current ? null : el("button", { class: "btn small", type: "button", disabled: actionsBlocked(), onclick: () => onSwitch(pr) }, "切换到这里")));
  }));

  const n = E.getPath(rt, ["news"]) || {};
  const dr = E.getPath(rt, ["deep_reading"]) || {};
  const topics = (dr.topic_queries || []).map(t => t.topic);
  const areas = ((E.getPath(rt, ["weather", "locations"]) || []).map(l => l.display_area)).join("、");
  // Every value below is read from config (config-rules.json "preferences");
  // the window states what the run will do, it does not restate defaults.
  const autoSend = E.getPath(br, ["send_if_ready", "enabled"]) !== false;
  const recoveryOn = E.getPath(br, ["recovery", "enabled"]) !== false;
  const recoveryAt = E.getPath(br, ["schedule", "recovery"]) || "";
  const drOn = dr.enabled !== false;
  const subject = formatNetDate(String(E.getPath(br, ["email", "subject_format"]) || ""), briefToday());
  const t = n.timeliness || {};
  const regions = (n.region_order || []).slice(0, 2).join("、");

  const row = (icon, title, text) => el("div", { class: "digest-row" },
    el("div", { class: "digest-icon", svg: icon }),
    el("div", null, el("div", { class: "digest-title" }, title), el("div", { class: "digest-text" }, text)));

  const digest = el("div", { class: "card digest" },
    row(ICON.sun, "天气 · " + areas, "气温、分时段降水概率、天气警报和带伞建议。"),
    row(ICON.news, "新闻 · 约 " + n.count_target + " 条", (regions ? regions + "和世界的" : "") + "重要新闻，都会打开原始页面核实；特别重大时最多 " + n.count_max + " 条。" + (t.recent_hours ? "只选最近 " + hoursLabel(t.recent_hours) + "内有实质进展的。" : "")),
    drOn
      ? row(ICON.book, "深度阅读 · 每天 " + dr.count_target + " 篇", "值得花时间读的长文或研究报告，" + (dr.dedupe_days ? dr.dedupe_days + " 天内不重复推荐。" : "") + (topics.length ? "关注：" + topics.join("、") + "。" : ""))
      : row(ICON.book, "深度阅读 · 已关闭", "简报不包含深度阅读推荐。"),
    row(ICON.mail, autoSend ? "邮件 · 自动发送" : "邮件 · 不自动发送", autoSend ? "检查通过后自动发到你的邮箱，标题如「" + subject + "」。" : "简报只生成文件，不自动发送邮件。"),
    recoveryOn
      ? row(ICON.shield, "兜底 · 每天 " + recoveryAt + " 自动检查", "早上没发出去的简报会自动补发；需要你处理时会弹出提醒。")
      : row(ICON.shield, "兜底 · 已关闭", "不做自动兜底检查和补发。"),
    el("div", { class: "note" },
      el("span", null, "这几项由配置统一控制，下一版会在这里开放修改。 ",
        el("button", { class: "linkbtn", type: "button", onclick: openAgentRequest }, "让 Agent 帮我调整"))));

  p.append(
    section("当前环境", "简报按这里的地点取天气、按这里的时区算日期。每个环境的设置都会各自保留。", envs),
    section("每天早上你会收到", "当前环境下，简报的内容和发送方式。", digest));
}

// The handoff is just a prompt the user pastes into their own Agent
// conversation (no API / CLI / deeplink).
function agentRequestText(wish) {
  const E = S.engine, rt = S.orig[RUNTIME] || {}, br = S.orig[BRIEF] || {};
  const n = E.getPath(rt, ["news"]) || {}, dr = E.getPath(rt, ["deep_reading"]) || {}, t = n.timeliness || {};
  const cur = S.profiles.find(p => p.id === S.activeId);
  const autoSend = E.getPath(br, ["send_if_ready", "enabled"]) !== false;
  const sch = br.schedule || {};
  return [
    "请帮我调整 Daily Brief（daily-brief-skill 仓库）的简报规则。",
    "",
    "我想要的效果：",
    wish && wish.trim() ? wish.trim() : "（在这里写你想要的效果，例如：新闻改成每天 5 条 / 暂停深度阅读 / 暂停自动发送）",
    "",
    "当前设置（当前环境：" + (cur ? cur.name : S.activeId) + "，时区 " + (br.timezone || "") + "）：",
    "- 新闻：约 " + n.count_target + " 条，最多 " + n.count_max + " 条" + (t.recent_hours ? "；只选最近 " + t.recent_hours + " 小时内有实质进展的" : ""),
    "- 深度阅读：" + (dr.enabled === false ? "已关闭" : "每天 " + dr.count_target + " 篇" + (dr.dedupe_days ? "，" + dr.dedupe_days + " 天内不重复" : "")),
    "- 邮件：" + (autoSend ? "检查通过后自动发送" : "不自动发送"),
    "- 兜底检查：" + ((br.recovery && br.recovery.enabled === false) ? "已关闭" : "每天 " + (sch.recovery || "")),
    "",
    "这些是用户偏好，唯一的来源是配置（登记在 scripts/settings/config-rules.json 的 preferences 中）：运行流程和脚本读取配置，不重复写具体数值。",
    "",
    "请：",
    "1. 先说明会改哪些值、有什么影响，我确认后再改；",
    "2. 只改配置：同一偏好在 config/daily-brief.config.json、config/daily-runtime.config.json（按 preferences 登记的文件）以及全部 config/profiles/*/ 快照中保持同一个值；",
    "3. 改完运行 pwsh -File scripts/validate-config.ps1 和 pwsh -File tests/test-config-authority.ps1；",
    "4. 不要在每日运行时段 " + (sch.collector || "") + "–" + (sch.recovery || "") + "（当前配置时区，含 " + (sch.recovery || "") + " 这一分钟）内修改配置；改了 schedule 还需要同步到运行平台的定时任务。"
  ].join("\n");
}

function openAgentRequest() {
  const wish = el("textarea", { class: "request-in", id: "agent-wish", "aria-label": "你想要的效果", placeholder: "例如：新闻改成每天 5 条；周末暂停深度阅读" });
  openDialog(
    el("h2", null, "让 Agent 帮我调整"),
    el("p", null, "新闻条数、时效、深度阅读、自动发送和兜底检查，暂时不能在这里直接改："),
    el("ul", { class: "reason-list" },
      el("li", null, "它们已经由配置统一控制，简报会按配置执行；"),
      el("li", null, "设置窗口还没有开放这些选项的修改界面（下一版开放）；"),
      el("li", null, "现在可以让 Agent 按配置修改，并跑一遍校验。")),
    el("p", null, "写下你想要的效果，复制这份修改请求，粘贴到你自己的 Agent 对话里即可。"),
    wish,
    actions(
      el("button", { class: "btn ghost", type: "button", onclick: closeDialog }, "取消"),
      el("button", { class: "btn primary", type: "button", onclick: async () => { await copyText(agentRequestText(wish.value), "修改请求已复制，粘贴到你的 Agent 对话里即可"); closeDialog(); } }, "复制修改请求")));
  setTimeout(() => wish.focus(), 0);
}
// ---------------------------------------------------------------
// Render: 偏好设置
// ---------------------------------------------------------------

function withFocusKept(fn) {
  const a = document.activeElement;
  const id = a && a.id;
  const sel = a && typeof a.selectionStart === "number" ? [a.selectionStart, a.selectionEnd] : null;
  fn();
  if (id) {
    const n = document.getElementById(id);
    if (n) { n.focus(); if (sel && typeof n.setSelectionRange === "function") n.setSelectionRange(sel[0], sel[1]); }
  }
}

function prefBlock(def, title, desc, scope, control, extraError) {
  const changed = !S.engine.deepEqual(readSetting(def, "orig"), readSetting(def, "draft"));
  const issues = issuesFor(def);
  return el("div", { class: "pref" + (changed ? " changed" : "") },
    el("div", { class: "pref-head" }, el("h3", { class: "pref-title" }, title), scope),
    el("p", { class: "pref-desc" }, desc),
    control,
    extraError ? el("div", { class: "pref-error" }, extraError) : null,
    issues.length ? el("div", { class: "pref-error" }, issues.map(i => i.message).join(" ")) : null);
}

function scopeAll() { return el("span", { class: "scope", title: "保存时同步到所有环境，切换环境后仍然有效" }, "所有环境通用"); }
function scopeLocal() {
  const cur = S.profiles.find(p => p.id === S.activeId);
  return el("span", { class: "scope local", title: "只改当前环境，其他环境不受影响" }, "仅当前环境 · " + (cur ? cur.name : S.activeId));
}

function renderPrefs() {
  const p = $("#panel-prefs");
  withFocusKept(() => {
    p.replaceChildren();
    if (S.loadError) return;
    const defs = Object.fromEntries(settingDefs().map(d => [d.id, d]));

    const newsCard = el("div", { class: "card" },
      prefBlock(defs.region, "新闻地区优先顺序",
        "排在前两位的地区如果当天一条新闻都没找到，会额外补搜一次。拖动或用箭头调整顺序。",
        scopeAll(), orderList("region", readSetting(defs.region, "draft") || [], v => writeSetting(defs.region, v))),
      prefBlock(defs.sources, "优先参考的新闻来源",
        "采集新闻时优先从这些媒体核实；名单之外的可靠来源仍然可以入选。",
        scopeAll(), chipEditor("sources", readSetting(defs.sources, "draft") || [], v => writeSetting(defs.sources, v), "添加媒体，回车确认")));

    const mailCard = el("div", { class: "card" }, subjectBlock(defs.subject));

    const locs = S.engine.getPath(S.draft[RUNTIME], ["weather", "locations"]) || [];
    const weatherCard = el("div", { class: "card" },
      el("div", { class: "pref" },
        el("div", { class: "pref-head" }, el("h3", { class: "pref-title" }, "天气 · 附近参考地名"), scopeLocal()),
        el("p", { class: "pref-desc" }, "搜索天气时用来确认是你所在的区域，不会写进简报。更换天气地点涉及天气来源和搜索词，请让 Agent 协助。"),
        locs.map((l, i) => {
          const def = defs["nearby" + i];
          const changed = !S.engine.deepEqual(readSetting(def, "orig"), readSetting(def, "draft"));
          return el("div", { class: "loc" },
            el("div", { class: "loc-name" }, (l.display_area || l.location) + (changed ? " · 已修改" : "")),
            el("div", { class: "loc-sub" }, [l.location, l.preferred_source ? "天气来源 " + l.preferred_source : null].filter(Boolean).join(" · ")),
            chipEditor("nearby" + i, readSetting(def, "draft") || [], v => writeSetting(def, v), "添加地名，回车确认"));
        })));

    p.append(
      section("新闻", null, newsCard),
      section("邮件", null, mailCard),
      section("天气", null, weatherCard));
  });
}

function orderList(id, items, onChange) {
  const ol = el("ol", { class: "order", "aria-label": "拖动排序" });
  let from = -1;
  const move = (a, b) => {
    if (b < 0 || b >= items.length || a === b) return;
    const next = items.slice();
    const [x] = next.splice(a, 1);
    next.splice(b, 0, x);
    onChange(next);
  };
  const clear = () => ol.querySelectorAll("li").forEach(x => x.classList.remove("drop-before", "drop-after"));
  items.forEach((name, i) => {
    const li = el("li", { draggable: "true" },
      el("span", { class: "rank" }, i + 1),
      el("span", { class: "grip", svg: ICON.grip, "aria-hidden": "true" }),
      el("span", { class: "name" }, name),
      el("span", { class: "moves" },
        el("button", { class: "iconbtn", type: "button", id: id + "-up-" + i, title: "上移", "aria-label": name + " 上移", disabled: i === 0, svg: ICON.up, onclick: () => move(i, i - 1) }),
        el("button", { class: "iconbtn", type: "button", id: id + "-down-" + i, title: "下移", "aria-label": name + " 下移", disabled: i === items.length - 1, svg: ICON.down, onclick: () => move(i, i + 1) })));
    const after = (e) => { const r = li.getBoundingClientRect(); return e.clientY > r.top + r.height / 2; };
    li.addEventListener("dragstart", (e) => { from = i; li.classList.add("dragging"); e.dataTransfer.effectAllowed = "move"; e.dataTransfer.setData("text/plain", String(i)); });
    li.addEventListener("dragend", () => { li.classList.remove("dragging"); clear(); });
    li.addEventListener("dragover", (e) => { e.preventDefault(); clear(); li.classList.add(after(e) ? "drop-after" : "drop-before"); });
    li.addEventListener("drop", (e) => {
      e.preventDefault(); clear();
      if (from < 0) return;
      let to = i + (after(e) ? 1 : 0);
      if (to > from) to--;
      move(from, to);
    });
    ol.append(li);
  });
  return ol;
}

function chipEditor(id, items, onChange, placeholder) {
  const input = el("input", { id: id + "-add", type: "text", placeholder, maxlength: "40", "aria-label": placeholder });
  const hint = el("div", { class: "hint", "aria-live": "polite" });
  const add = () => {
    const v = input.value.trim();
    if (!v) return;
    if (items.some(x => x.toLowerCase() === v.toLowerCase())) { hint.textContent = "「" + v + "」已经在列表里了。"; return; }
    onChange(items.concat([v]));
  };
  input.addEventListener("keydown", (e) => {
    if (e.key === "Enter" || e.key === "," || e.key === "，") { e.preventDefault(); add(); }
  });
  input.addEventListener("input", () => { hint.textContent = ""; });
  return el("div", null,
    el("div", { class: "chips" },
      items.map((v, i) => el("span", { class: "chip" }, v,
        el("button", { type: "button", title: "移除", "aria-label": "移除 " + v, svg: ICON.x, onclick: () => onChange(items.filter((_, n) => n !== i)) }))),
      el("span", { class: "chip-add" }, input)),
    hint);
}

function subjectBlock(def) {
  const orig = String(readSetting(def, "orig") || "");
  const draft = String(readSetting(def, "draft") || "");
  const today = briefToday();
  const model = S.subjectModel || { text: "早间简报", style: "full", pos: "before" };
  const custom = !S.subjectModel;
  const apply = (patch) => {
    S.subjectModel = Object.assign({}, model, patch);
    if (!S.subjectModel.text.trim()) { S.uiErrors.subject = "标题文字不能为空。"; renderPrefs(); updateSavebar(); return; }
    S.uiErrors.subject = "";
    writeSetting(def, buildSubject(S.subjectModel));
  };
  const seg = (options, key) => el("div", { class: "segmented", role: "group" }, options.map(o =>
    el("button", { type: "button", "aria-pressed": String(!custom && model[key] === o.value), id: "subject-" + key + "-" + o.value, onclick: () => apply({ [key]: o.value }) }, o.label)));
  const text = el("input", { class: "text-in", id: "subject-text", type: "text", maxlength: "30", value: custom ? "" : model.text, placeholder: custom ? "早间简报" : "" });
  text.addEventListener("input", () => apply({ text: text.value }));

  const control = el("div", null,
    el("div", { class: "subject-preview" },
      el("span", { svg: ICON.mail }),
      el("div", null, el("div", { class: "from" }, "今天的邮件标题会是"), el("div", { class: "subj" }, formatNetDate(draft, today)))),
    custom ? el("p", { class: "hint" }, "现在用的是自定义格式。下面任意调整一项，就会换成新的标题格式。") : null,
    el("div", { class: "form-grid" },
      el("label", { for: "subject-text" }, "标题文字"), text,
      el("label", null, "日期样式"), seg(DATE_STYLES.map(s => ({ value: s.id, label: formatNetDate(s.fmt, today) })), "style"),
      el("label", null, "日期位置"), seg([{ value: "before", label: "日期在前" }, { value: "after", label: "日期在后" }], "pos")),
    orig !== draft ? el("p", { class: "hint" }, "原来是「" + formatNetDate(orig, today) + "」。") : null);

  return prefBlock(def, "邮件标题", "每天发送简报邮件时使用的标题，日期会自动换成当天。", scopeAll(), control, S.uiErrors.subject);
}

// ---------------------------------------------------------------
// Render: 工程状态
// ---------------------------------------------------------------

// Four levels. "err" is reserved for what this window is authoritative for
// (the config/ files it manages). The machine-local runtime is only seen from
// this settings process, which may not be the process context the Daily Brief
// jobs run in, so problems there are "unknown" (cannot see it) or "warn"
// (sees something odd) — never "Daily Brief is broken".
const LEVEL_RANK = { ok: 0, warn: 1, unknown: 2, err: 3 };
const LEVEL_WORD = { ok: "正常", warn: "需要注意", unknown: "无法确认", err: "异常" };

function healthChecks() {
  const h = S.health;
  if (!h || h.error) return null;
  const nProfiles = S.profiles.length;
  const cfg = h.config, core = h.runtime.core, sender = h.runtime.sender;
  const cfgLv = cfg.status === "error" ? "err" : cfg.status === "unknown" ? "unknown" : "ok";
  const coreLv = { ok: "ok", unknown: "unknown", attention: "warn" }[core.status] || "unknown";
  const senderLv = { ok: "ok", unknown: "unknown", attention: "warn" }[sender.status] || "unknown";
  return [
    { lv: cfgLv, title: "配置一致性",
      desc: { ok: "两份配置文件与 " + nProfiles + " 个环境快照一致，全部校验规则通过。",
        err: "发现 " + cfg.issues.length + " 个问题。为避免扩大影响，保存和切换环境已暂停，请让 Agent 协助修复。",
        unknown: "校验没能完成，暂时无法确认配置是否一致，因此保存和切换环境暂停。可以点「重新检查」，仍不行请让 Agent 协助。" }[cfgLv],
      tech: cfgLv === "ok" ? null : cfg.issues.concat([cfg.summary]) },
    { lv: coreLv, title: "本机运行配置",
      desc: { ok: "设置窗口能读到本机运行配置，数据目录、校验脚本等路径都能找到。",
        unknown: "设置窗口当前无法确认本机运行配置。这不一定代表 Daily Brief 已停止运行；如果每天的简报都正常，可以继续使用，需要排查时请让 Agent 协助。",
        warn: "设置窗口读到的本机运行配置有问题。这不一定影响 Daily Brief 的实际运行；如果每天的简报都正常，可以先继续使用，需要排查时请让 Agent 协助。" }[coreLv],
      tech: coreLv === "ok" ? null : [core.message] },
    { lv: senderLv, title: "邮件发送工具",
      desc: { ok: "设置窗口确认邮件发送工具可用。",
        unknown: "设置窗口当前无法确认邮件发送工具。这不一定代表邮件发送有问题；如果每天都能收到简报邮件，可以继续使用。",
        warn: "设置窗口没有找到可用的邮件发送工具。这不一定代表邮件发送已经失败；如果每天都能收到简报邮件，可以先继续使用，需要排查时请让 Agent 协助。" }[senderLv],
      tech: senderLv === "ok" ? null : [sender.message] }
  ];
}

function healthLevel() {
  const h = S.health;
  if (!h) return "loading";
  if (h.error) return "unknown";
  return healthChecks().reduce((acc, c) => (LEVEL_RANK[c.lv] > LEVEL_RANK[acc] ? c.lv : acc), "ok");
}

function renderChip() {
  const c = $("#health-chip");
  const lv = S.loadError ? "err" : healthLevel();
  c.dataset.state = lv;
  c.querySelector(".label").textContent = { loading: "正在检查…", ok: "运行状态正常", warn: "有项目需要注意", unknown: "部分状态无法确认", err: "需要处理" }[lv];
}

function renderEng() {
  const p = $("#panel-eng");
  p.replaceChildren();
  const h = S.health;
  const lv = healthLevel();
  const E = S.engine;
  const rt = S.orig[RUNTIME] || {}, br = S.orig[BRIEF] || {};
  const checks = healthChecks();
  const count = (l) => (checks ? checks.filter(c => c.lv === l).length : 0);

  const heroTitle = {
    loading: "正在检查工程状态…",
    ok: "工程配置正常",
    warn: "有 " + count("warn") + " 项需要注意",
    unknown: h && h.error ? "暂时无法完成检查" : "有 " + count("unknown") + " 项无法确认" + (count("warn") ? "，" + count("warn") + " 项需要注意" : ""),
    err: "有 " + count("err") + " 项异常需要处理"
  }[lv];
  const heroText = lv === "loading" ? "正在运行配置校验和本机环境检查，大约需要几秒。"
    : h && h.error ? h.error
    : lv === "unknown" ? "「无法确认」只代表设置窗口看不到，不代表 Daily Brief 出了问题。需要排查时，请让 Agent 协助。"
    : "这些由项目代码和 Agent 维护，不在这里直接修改。需要调整时，请让 Agent 协助。";
  const hero = el("div", { class: "status-hero " + lv },
    el("div", { class: "big-dot", svg: lv === "ok" ? ICON.check : lv === "loading" ? ICON.dots : lv === "unknown" ? ICON.question : ICON.alert }),
    el("div", null, el("h3", null, heroTitle), el("p", null, heroText)));

  const items = [];
  const check = (state, title, desc, tech, word) => items.push(el("li", { class: state },
    el("span", { class: "sdot" }),
    el("span", { class: "t" }, title, word ? el("span", { class: "lv-tag " + state }, word) : null),
    el("span", { class: "d" }, desc),
    tech && tech.length ? el("details", { class: "tech" }, el("summary", null, "技术细节"), el("pre", null, tech.join("\n"))) : null));

  if (checks) for (const c of checks) check(c.lv, c.title, c.desc, c.tech, c.lv === "ok" ? null : LEVEL_WORD[c.lv]);
  if (!S.loadError && br.main_controller) {
    const mc = br.main_controller, wp = br.writer_pipeline || {}, rc = br.recovery || {};
    const writer = wp.mode === "pipeline"
      ? "写作 Agent 链（" + [wp.primary_writer && wp.primary_writer.agent_name, wp.fallback_writer && wp.fallback_writer.agent_name, "主控"].filter(Boolean).join(" → ") + "）"
      : "由主控直接写作";
    check("info", "Agent 分工", "主控：" + (mc.agent_name || mc.agent_id) + " · 写作：" + writer + (rc.agent_id ? " · " + ((br.schedule && br.schedule.recovery) || "") + " 兜底检查：" + rc.agent_id : "") + "。");
    const selfCheck = E.getPath(rt, ["self_check", "required"]) !== false;
    const reviewer = E.getPath(br, ["reviewer", "required"]) === true;
    check("info", "发送门禁", "格式校验（validator）通过" + (selfCheck ? "、主控自检通过" : "") + "，才会发送邮件。" + (reviewer ? "另需审稿 Agent 通过。" : "日常不使用阻塞式审稿 Agent。"));
  }
  if (h && !h.error) {
    const b = h.backups;
    check("info", "设置备份", b.count ? "已有 " + b.count + " 份，最近一次 " + b.latest.replace(/^(\d{4}-\d{2}-\d{2})-(\d{2})(\d{2})(\d{2}).*$/, "$1 $2:$3") + "。保存在 config/.backup/，可以随时清理。" : "还没有备份；第一次保存时会自动创建。");
    if (h.git) check("info", "Git 记录", h.git.changedFiles ? "config/ 有 " + h.git.changedFiles + " 个文件的改动还没提交到 Git。确认没问题后，可以让 Agent 帮你提交。" : "config/ 与 Git 记录一致。");
  }

  p.append(section("工程状态", "Daily Brief 能否正常运行的关键检查。",
    el("div", { class: "card" }, hero,
      items.length ? el("ul", { class: "checks" }, items) : null,
      el("div", { class: "agent-note" },
        el("span", null, "这里只做检查，不会修改任何文件。"),
        el("span", null,
          el("button", { class: "btn small ghost", type: "button", onclick: refreshHealth, disabled: !h }, "重新检查"), " ",
          el("button", { class: "btn small", type: "button", disabled: !h, onclick: () => copyText(statusText(), "状态已复制，可以粘贴给你的 Agent") }, "复制状态给 Agent"))))));
}

function statusText() {
  const h = S.health;
  const lines = [
    "Daily Brief 工程状态（来自设置窗口，" + new Date().toLocaleString("zh-CN") + "）",
    "当前环境：" + S.activeId,
    "说明：本机运行配置和邮件工具是从设置窗口这个进程检查的；「无法确认」不等于 Daily Brief 实际运行失败。"
  ];
  if (!h || h.error) { lines.push("检查未完成：" + (h && h.error)); return lines.join("\n"); }
  for (const c of healthChecks()) {
    lines.push(c.title + "：" + LEVEL_WORD[c.lv]);
    if (c.tech) for (const t of c.tech) if (t) lines.push("  " + t);
  }
  if (h.git) lines.push("config/ 未提交改动：" + h.git.changedFiles + " 个文件");
  return lines.join("\n");
}
// ---------------------------------------------------------------
// Dialog flows
// ---------------------------------------------------------------

function openDialog(...nodes) {
  $("#dialog-body").replaceChildren(...nodes);
  const d = $("#dialog");
  if (!d.open) d.showModal();
}
function closeDialog() { const d = $("#dialog"); if (d.open) d.close(); }
function busyDialog(text) { openDialog(el("div", { class: "busy" }, el("span", { class: "spinner" }), el("span", null, text))); }
function actions(...btns) { return el("div", { class: "dialog-actions" }, btns); }
function errorDialog(title, message, issues, extra) {
  openDialog(el("h2", null, title), el("p", null, message),
    issues && issues.length ? el("ul", { class: "issue-list" }, issues.map(i => el("li", null, i))) : null,
    actions(extra || null, el("button", { class: "btn primary", type: "button", onclick: closeDialog }, "知道了")));
}

function onSave() {
  const defs = changedDefs();
  if (!defs.length || actionsBlocked()) return;
  let plan;
  try { plan = S.engine.planWrites(S.ws, Object.fromEntries(S.canonical.map(f => [f, S.engine.diffValues(S.orig[f], S.draft[f])]))); }
  catch (e) { errorDialog("暂时无法保存", e.message); return; }
  const snapshots = plan.filter(p => p.scope !== "canonical").length;
  const everyEnv = defs.some(d => !d.local);
  openDialog(
    el("h2", null, "保存这些修改？"),
    el("ul", { class: "changes" }, defs.map(d => el("li", null,
      el("div", { class: "what" }, d.label),
      el("div", { class: "from" }, d.fmt(readSetting(d, "orig"))),
      el("div", { class: "to" }, d.fmt(readSetting(d, "draft")))))),
    el("p", { class: "small-print" },
      "会写入 " + plan.length + " 个配置文件：当前使用的配置" + (snapshots ? "，以及" + (everyEnv ? "各环境" : "当前环境") + "的快照（" + snapshots + " 个），切换环境后设置不会丢失" : "") + "。保存前会先校验并自动备份，失败会自动恢复。"),
    actions(
      el("button", { class: "btn ghost", type: "button", onclick: closeDialog }, "取消"),
      el("button", { class: "btn primary", type: "button", onclick: () => doSave(plan) }, "保存")));
}

async function doSave(plan) {
  S.busy = true; updateSavebar();
  busyDialog("正在校验、备份并保存…");
  const writes = {};
  for (const p of plan) writes[p.rel] = p.newText;
  let r;
  try { r = await api("POST", "/api/save", { base: baseShas(), writes }); }
  catch (e) { S.busy = false; return; }
  S.busy = false;
  if (r.ok) {
    closeDialog();
    await loadState();
    toast("已保存，并已自动备份");
    refreshHealth();
    return;
  }
  const reload = r.data.code === "changed"
    ? el("button", { class: "btn", type: "button", onclick: async () => { closeDialog(); await loadState(); refreshHealth(); } }, "重新载入")
    : null;
  errorDialog("没有保存", r.data.message || "保存失败。", r.data.issues, reload);
  updateSavebar();
}

function onDiscard() {
  const n = changedDefs().length;
  if (!n) return;
  openDialog(el("h2", null, "放弃 " + n + " 处修改？"), el("p", null, "设置会回到上次保存时的样子。"),
    actions(el("button", { class: "btn ghost", type: "button", onclick: closeDialog }, "继续编辑"),
      el("button", { class: "btn primary", type: "button", onclick: () => {
        for (const f of S.canonical) S.draft[f] = S.engine.clone(S.orig[f]);
        S.subjectModel = parseSubject(String(S.engine.getPath(S.orig[BRIEF], ["email", "subject_format"]) || ""));
        S.uiErrors = {};
        closeDialog(); renderPrefs(); updateSavebar(); toast("已放弃修改");
      } }, "放弃修改")));
}

function onSwitch(target) {
  if (actionsBlocked()) return;
  if (changedDefs().length) {
    openDialog(el("h2", null, "先处理没保存的修改"), el("p", null, "你有修改还没保存。请先保存或放弃，再切换环境。"),
      actions(el("button", { class: "btn primary", type: "button", onclick: closeDialog }, "知道了")));
    return;
  }
  const cur = S.profiles.find(p => p.id === S.activeId);
  openDialog(
    el("h2", null, "切换到「" + target.name + "」？"),
    el("p", null, "之后的简报会使用 " + (target.areas.join("、") || target.name) + " 的天气，日期按 " + target.timezone + " 计算。"),
    el("p", { class: "small-print" }, "只替换当前使用的配置；" + (cur ? "「" + cur.name + "」" : "原环境") + "和其他环境的设置都会保留，随时可以切回来。切换失败会自动恢复。"),
    actions(
      el("button", { class: "btn ghost", type: "button", onclick: closeDialog }, "取消"),
      el("button", { class: "btn primary", type: "button", onclick: () => doSwitch(target) }, "切换")));
}

async function doSwitch(target) {
  S.busy = true;
  busyDialog("正在切换到「" + target.name + "」…");
  let r;
  try { r = await api("POST", "/api/switch-profile", { profile: target.id, base: baseShas() }); }
  catch (e) { S.busy = false; return; }
  S.busy = false;
  if (r.ok) {
    closeDialog();
    await loadState();
    toast("已切换到「" + target.name + "」");
    refreshHealth();
    return;
  }
  errorDialog("没有切换", r.data.message || "切换失败。", r.data.issues);
}

// ---------------------------------------------------------------
// Tabs, lifecycle
// ---------------------------------------------------------------

function selectTab(name, focus) {
  S.tab = name;
  for (const t of ["daily", "prefs", "eng"]) {
    const btn = $("#tab-" + t);
    btn.setAttribute("aria-selected", String(t === name));
    btn.tabIndex = t === name ? 0 : -1;
    $("#panel-" + t).hidden = t !== name;
    if (t === name && focus) btn.focus();
  }
  placeInk();
  try { sessionStorage.setItem("daily-brief-settings-tab", name); } catch (e) { /* ignore */ }
}
function placeInk() { $(".tabs").dataset.index = String(["daily", "prefs", "eng"].indexOf(S.tab)); }

async function main() {
  initToken();
  const order = ["daily", "prefs", "eng"];
  for (const t of order) $("#tab-" + t).addEventListener("click", () => selectTab(t));
  $(".tabs").addEventListener("keydown", (e) => {
    const i = order.indexOf(S.tab);
    if (e.key === "ArrowRight") selectTab(order[(i + 1) % 3], true);
    if (e.key === "ArrowLeft") selectTab(order[(i + 2) % 3], true);
  });
  $("#health-chip").addEventListener("click", () => selectTab("eng"));
  $("#btn-save").addEventListener("click", onSave);
  $("#btn-discard").addEventListener("click", onDiscard);
  $("#dialog").addEventListener("cancel", (e) => { if (S.busy) e.preventDefault(); });
  window.addEventListener("beforeunload", (e) => { if (changedDefs().length) { e.preventDefault(); e.returnValue = ""; } });
  window.addEventListener("pagehide", () => {
    try { fetch("/api/bye", { method: "POST", keepalive: true, headers: { "X-Settings-Token": S.token || "", "X-Settings-Client": S.clientId } }); } catch (e) { /* ignore */ }
  });
  window.addEventListener("focus", () => { checkExternalChanges().catch(() => {}); });
  let saved = "daily";
  try { saved = sessionStorage.getItem("daily-brief-settings-tab") || "daily"; } catch (e) { /* ignore */ }
  selectTab(order.includes(saved) ? saved : "daily");

  if (!S.token) { serverGone(); return; }
  for (const id of ["panel-daily", "panel-prefs"]) $("#" + id).replaceChildren(el("div", { class: "skeleton" }));
  try {
    const rules = await (await fetch("config-rules.json", { cache: "no-store" })).json();
    S.engine = window.createConfigEngine(rules);
    await loadState();
  } catch (e) {
    if (!S.gone) { S.loadError = S.loadError || e.message; renderAll(); }
  }
  refreshHealth().catch(() => {});
  setInterval(() => { if (!S.gone) api("POST", "/api/ping").catch(() => {}); }, 15000);
}

main();

})();
