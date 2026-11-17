// Daily Brief 设置 — UI (Issue #18, Issue #37 Phase C).
//
// Five tabs: 日常设置 (environment switch + what the brief contains, with the
// everyday switches), 偏好设置 (the remaining user preferences in plain
// language; long lists such as search queries and the Topic Library show a
// summary and open in place), 定期回顾 (desired state of the weekly / monthly
// recap and the archive), 工程状态 (Environment Doctor + how the brief is
// produced) and 部署与 Agent (the two run modes and copy-to-your-Agent
// requests). Config files are never shown as text.
//
// Only preferences registered as window-editable in config-rules.json
// ("preferences", engine.windowPreference) get a control, so every control
// changes a value the daily run actually reads. Edits are made on a draft copy
// of the canonical config, turned into minimal text edits by engine.js
// (planWrites also fans shared fields out to every config/profiles/<id>/
// snapshot and profile fields to the active one) and handed to
// settings-server.ps1, which validates, backs up, writes and rolls back.
// Profile switches are delegated to scripts/switch-profile.ps1.
//
// Agent handoff (handoff.js) only builds text for the user to paste into their
// own Agent conversation: no API, CLI, deeplink or vendor integration.
"use strict";
(function () {

const BRIEF = "daily-brief.config.json";
const TABS = ["daily", "prefs", "recap", "eng", "deploy"];

const S = {
  token: null, engine: null,
  files: {}, canonical: [], ws: null, orig: {}, draft: {},
  workspace: "", runWindow: null, activeId: "", profiles: [],
  health: null, doctor: null, loadError: "", staleExternal: false, busy: false, gone: false,
  tab: "daily", subjectModel: null, uiErrors: {}, scheduleBefore: null, editorText: {}, open: {},
  win: null
};

const $ = (sel) => document.querySelector(sel);
const H = window.handoffTools;
const D = window.doctorTools;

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
  plus: '<svg viewBox="0 0 24 24"><path d="M12 6v12M6 12h12"/></svg>',
  minus: '<svg viewBox="0 0 24 24"><path d="M6 12h12"/></svg>',
  x: '<svg viewBox="0 0 12 12"><path d="M2 2l8 8M10 2 2 10"/></svg>',
  grip: '<svg viewBox="0 0 12 12"><circle cx="4" cy="2.5" r="1.1"/><circle cx="8" cy="2.5" r="1.1"/><circle cx="4" cy="6" r="1.1"/><circle cx="8" cy="6" r="1.1"/><circle cx="4" cy="9.5" r="1.1"/><circle cx="8" cy="9.5" r="1.1"/></svg>',
  check: '<svg viewBox="0 0 24 24"><path d="m5 12.5 4.5 4.5L19 7.5"/></svg>',
  alert: '<svg viewBox="0 0 24 24"><path d="M12 8v5M12 16.5v.5"/><circle cx="12" cy="12" r="9"/></svg>',
  dots: '<svg viewBox="0 0 24 24"><path d="M7 12h.01M12 12h.01M17 12h.01"/></svg>',
  question: '<svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="9"/><path d="M9.6 9.3a2.5 2.5 0 0 1 4.8.9c0 1.7-2.4 2.2-2.4 3.6M12 17v.01"/></svg>',
  chev: '<svg viewBox="0 0 24 24"><path d="m9 6 6 6-6 6"/></svg>',
  trash: '<svg viewBox="0 0 24 24"><path d="M5 7h14M10 7V5h4v2M7 7l.8 12h8.4L17 7M10.5 10.5v5.5M13.5 10.5v5.5"/></svg>',
  calendar: '<svg viewBox="0 0 24 24"><rect x="4" y="5.5" width="16" height="14" rx="2"/><path d="M4 10h16M8.5 3.5v4M15.5 3.5v4"/></svg>',
  layers: '<svg viewBox="0 0 24 24"><path d="m12 4 8.5 4.5L12 13 3.5 8.5z"/><path d="m3.5 12.5 8.5 4.5 8.5-4.5"/><path d="m3.5 16 8.5 4.5 8.5-4.5"/></svg>',
  archive: '<svg viewBox="0 0 24 24"><rect x="3.5" y="4.5" width="17" height="4.5" rx="1.2"/><path d="M5 9v9.5a1.5 1.5 0 0 0 1.5 1.5h11a1.5 1.5 0 0 0 1.5-1.5V9M10 13h4"/></svg>'
};

function toast(msg) {
  const t = $("#toast");
  t.textContent = msg;
  t.classList.add("show");
  clearTimeout(toast.timer);
  toast.timer = setTimeout(() => t.classList.remove("show"), 2600);
}

// Returns whether the text reached the clipboard. Falls back to the legacy
// copy command when the Clipboard API is not allowed (embedded / restricted
// browsers); callers keep the text visible when both fail.
async function copyText(text, done) {
  let ok = false;
  try { await navigator.clipboard.writeText(text); ok = true; }
  catch (e) {
    const ta = el("textarea", { class: "copy-buffer", readonly: true, "aria-hidden": "true" });
    ta.value = text;
    ($("#dialog").open ? $("#dialog-body") : document.body).append(ta);
    ta.select();
    try { ok = document.execCommand("copy"); } catch (e2) { ok = false; }
    ta.remove();
  }
  toast(ok ? (done || "已复制") : "没能自动复制，请在下面选中的文字上按 Ctrl+C");
  return ok;
}

function selectText(node) {
  const range = document.createRange();
  range.selectNodeContents(node);
  const sel = window.getSelection();
  sel.removeAllRanges();
  sel.addRange(range);
}

function hoursLabel(h) { return h % 24 === 0 ? (h / 24) + " 天" : h + " 小时"; }
function domId(id) { return String(id).replace(/[^a-z0-9]+/gi, "-"); }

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
  S.dirs = r.data.dirs || [];
  S.workspace = r.data.workspace;
  S.runWindow = r.data.runWindow;
  S.staleExternal = false;
  S.uiErrors = {};
  S.editorText = {};
  if (!S.loadError && !files[BRIEF]) S.loadError = "缺少 config/" + BRIEF + "。";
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
  S.profiles = Object.keys(S.ws.files[BRIEF].snapshots).sort().map(id => {
    const v = S.ws.files[BRIEF].snapshots[id].value;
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

// Environment Doctor (daily-brief/doctor@1). Read-only and slower (a few
// seconds), so it runs after the config check and on demand. It never gates
// saving: the gate is about config/, the Doctor about this machine.
async function refreshDoctor() {
  S.doctor = { loading: true };
  renderEng(); renderChip(); renderDeploy();
  let r;
  try { r = await api("GET", "/api/doctor"); }
  catch (e) { S.doctor = { error: "环境检查没有完成（与设置服务的连接中断）。" }; renderEng(); renderChip(); renderDeploy(); return; }
  S.doctor = r.ok ? { view: D.doctorView(r.data.report) } : { error: r.data.message || "环境检查没有完成。" };
  renderEng(); renderChip(); renderDaily(); renderDeploy();
}

async function refreshAll() {
  await refreshHealth();
  await refreshDoctor();
}

function doctorView() { return S.doctor && S.doctor.view && S.doctor.view.valid ? S.doctor.view : null; }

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

// Every control is a registered, window-editable preference
// (engine.windowPreference): the daily run reads exactly this key, and the
// value is written to every file the registry lists plus all snapshots.
// The weather "nearby" lists are profile fields (only the active profile).
function settingDefs() {
  const E = S.engine;
  const list = (v, empty) => (Array.isArray(v) && v.length ? v.join("、") : empty);
  const onOff = (v) => (v === false ? "关闭" : "开启");
  const unit = (u) => (v) => v + " " + u;
  const pref = (id, label, fmt, extra) => {
    const p = E.windowPreference(id);
    if (!p) throw new Error("设置窗口只能修改已登记、会被运行流程读取的偏好：" + id);
    return Object.assign({ id, label, files: p.files, path: id.split("."), links: p.linked.map(x => x.split(".")), fmt, dflt: p.default }, extra || {});
  };
  const defs = [
    pref("news.count_target", "新闻目标条数", unit("条")),
    pref("news.count_max", "新闻最多条数", unit("条")),
    pref("news.timeliness.current_hours", "当天新闻的时间范围", hoursLabel),
    pref("news.timeliness.recent_hours", "近期新闻的时间范围", hoursLabel),
    pref("news.timeliness.hard_expiry_days", "旧闻不再入选", unit("天")),
    pref("news.region_order", "新闻地区（顺序与名称）", v => (v || []).join(" → ")),
    pref("news.preferred_sources", "优先参考的新闻来源", v => list(v, "（空）")),
    pref("deep_reading.enabled", "深度阅读", onOff),
    pref("deep_reading.count_target", "深度阅读每天篇数", unit("篇")),
    pref("deep_reading.count_max", "深度阅读最多篇数", unit("篇")),
    pref("deep_reading.freshness_days", "深度阅读优先时效", v => v + " 天内"),
    pref("deep_reading.dedupe_days", "深度阅读不重复推荐", v => v + " 天内"),
    pref("send_if_ready.enabled", "自动发送邮件", onOff),
    pref("email.subject_format", "邮件标题", v => "「" + formatNetDate(String(v || ""), briefToday()) + "」"),
    pref("email.palette", "邮件配色", v => PALETTE_TEXT[v === undefined ? "amber" : v] || String(v)),
    pref("email.cover", "邮件封面", v => COVER_TEXT[v === undefined ? "bing" : v] || String(v)),
    pref("schedule.collector", "运行时间 · 采集", String, { schedule: true }),
    pref("schedule.writer_sender", "运行时间 · 写作与发送", String, { schedule: true }),
    pref("schedule.supervisor", "运行时间 · 监督兜底", String, { schedule: true }),
    pref("schedule.recovery", "运行时间 · 兜底检查", String, { schedule: true }),
    pref("recovery.enabled", "兜底检查", onOff),
    pref("news.discovery_queries.ja", "新闻搜索词 · 日语发现", queryFmt, { diff: listDiff }),
    pref("news.discovery_queries.zh", "新闻搜索词 · 中文发现", queryFmt, { diff: listDiff }),
    pref("news.discovery_queries.en", "新闻搜索词 · 英语发现", queryFmt, { diff: listDiff }),
    pref("news.supplement_queries.queries", "新闻搜索词 · 补充查询", v => queryFmt(supplementLines(v)), { diff: (a, b) => listDiff(supplementLines(a), supplementLines(b)) }),
    pref("deep_reading.topic_queries", "深度阅读 · 关注主题", v => Array.isArray(v) && v.length ? v.map(t => (t.topic || "未命名") + "（" + (t.queries || []).length + " 条）").join("、") : "（空）", { diff: topicDiff }),
    pref("deep_reading.selection_priority", "深度阅读 · 推荐优先顺序", v => Array.isArray(v) && v.length ? v.join(" → ") : "跟随主题库顺序"),
    pref("deep_reading.discovery_queries", "深度阅读 · 备用发现查询", queryFmt, { diff: listDiff }),
    pref("recap.weekly.enabled", "周回顾开关", onOff, { schedule: true }),
    pref("recap.weekly.schedule.time", "周回顾时刻", String, { schedule: true }),
    pref("recap.monthly.enabled", "月回顾开关", onOff, { schedule: true }),
    pref("recap.monthly.schedule.time", "月回顾时刻", String, { schedule: true }),
    pref("recap.archive.enabled", "月归档开关", onOff, { schedule: true }),
    pref("recap.archive.schedule.time", "月归档时刻", String, { schedule: true }),
    pref("recap.weekly.trigger", "周回顾触发方式", triggerFmt, { schedule: true }),
    pref("recap.monthly.trigger", "月回顾触发方式", triggerFmt, { schedule: true }),
    pref("recap.archive.trigger", "月归档触发方式", triggerFmt, { schedule: true })
  ];
  // Current environment: profile fields, written to the canonical config and
  // the active snapshot only. validator_timezone_id follows timezone
  // (setTimezone); every draft difference is written, defs only describe them.
  const local = (id, label, path, fmt, extra) => Object.assign({ id, label, files: [BRIEF], path, links: [], fmt, local: true }, extra || {});
  defs.push(local("envName", "环境名称", ["profile", "display_name"], v => v || "（空）"));
  defs.push(local("envTimezone", "时区", ["timezone"], v => v || "（空）", { links: [["validator_timezone_id"]] }));

  // Weather locations, addressed by id so adding or removing one does not
  // shift the others. Sub-settings of a location that exists on one side only
  // are covered by the location list itself.
  const locsOf = which => E.getPath(S[which][BRIEF], ["weather", "locations"]) || [];
  const locOf = (which, id) => locsOf(which).find(l => l && l.id === id);
  const nameOf = id => (locOf("draft", id) || locOf("orig", id) || {}).display_area || id;
  defs.push(local("weatherLocations", "天气地点", ["weather", "locations"], ids => (ids || []).map(nameOf).join("、") || "（无）",
    { read: which => locsOf(which).map(l => l.id) }));
  const ids = locsOf("draft").map(l => l.id);
  for (const l of locsOf("orig")) if (!ids.includes(l.id)) ids.push(l.id);
  for (const id of ids) {
    const di = Math.max(0, locsOf("draft").findIndex(l => l.id === id));
    const field = (key, label, fmt, extra) => defs.push(local("loc:" + id + ":" + key, label + " · " + nameOf(id), ["weather", "locations", di, key], fmt, Object.assign({
      exists: which => !!locOf(which, id),
      read: which => { const l = locOf(which, id); return l ? l[key] : undefined; },
      write: value => {
        const l = locOf("draft", id), o = locOf("orig", id);
        if (!l) return;
        if (value === undefined || (Array.isArray(value) && !value.length && !(o && key in o))) delete l[key];
        else l[key] = E.clone(value);
      }
    }, extra || {})));
    field("location", "地点", v => v || "（空）");
    field("display_area", "显示名称", v => v || "（空）");
    field("latitude", "纬度", v => v === undefined ? "（无）" : String(v));
    field("longitude", "经度", v => v === undefined ? "（无）" : String(v));
    field("nearby_reference", "天气附近参考", v => list(v, "（无）"));
    field("forecast_sources", "预报来源", sourcesFmt);
    field("warning_sources", "警报来源", sourcesFmt);
    field("air_sources", "空气质量测站", sourcesFmt);
    field("dust_sources", "黄砂预报", sourcesFmt);
    field("search_queries", "天气搜索词", queryFmt, { diff: listDiff });
  }
  return defs;
}

const SOURCE_TYPES = {
  forecast: { tenki_forecast: "tenki.jp 预报页", open_meteo: "Open-Meteo 模型预报" },
  warning: { jma_warning: "气象厅 JMA", tenki_warning: "tenki.jp 警报页" },
  air: { soramame: "そらまめ 测站" },
  dust: { tenki_yellow_sand: "tenki.jp 黄砂" }
};
const SOURCE_NAME = Object.assign({}, SOURCE_TYPES.forecast, SOURCE_TYPES.warning, SOURCE_TYPES.air, SOURCE_TYPES.dust);
// tenki.jp yellow-sand pages: yellow-sand/<region>/<area>/ (read from the
// tenki.jp yellow-sand index on 2026-11-17; Hokkaido is split into four).
const YELLOW_SAND_PREFIX = "https://tenki.jp/yellow-sand/";
const YELLOW_SAND_AREAS = [
  ["1/1", "北海道·道北"], ["1/2", "北海道·道央"], ["1/3", "北海道·道东"], ["1/4", "北海道·道南"],
  ["2/5", "青森县"], ["2/6", "岩手县"], ["2/7", "宫城县"], ["2/8", "秋田县"], ["2/9", "山形县"], ["2/10", "福岛县"],
  ["3/11", "茨城县"], ["3/12", "栃木县"], ["3/13", "群马县"], ["3/14", "埼玉县"], ["3/15", "千叶县"], ["3/16", "东京都"], ["3/17", "神奈川县"], ["3/22", "山梨县"], ["3/23", "长野县"],
  ["4/18", "新潟县"], ["4/19", "富山县"], ["4/20", "石川县"], ["4/21", "福井县"],
  ["5/24", "岐阜县"], ["5/25", "静冈县"], ["5/26", "爱知县"], ["5/27", "三重县"],
  ["6/28", "滋贺县"], ["6/29", "京都府"], ["6/30", "大阪府"], ["6/31", "兵库县"], ["6/32", "奈良县"], ["6/33", "和歌山县"],
  ["7/34", "鸟取县"], ["7/35", "岛根县"], ["7/36", "冈山县"], ["7/37", "广岛县"], ["7/38", "山口县"],
  ["8/39", "德岛县"], ["8/40", "香川县"], ["8/41", "爱媛县"], ["8/42", "高知县"],
  ["9/43", "福冈县"], ["9/44", "佐贺县"], ["9/45", "长崎县"], ["9/46", "熊本县"], ["9/47", "大分县"], ["9/48", "宫崎县"], ["9/49", "鹿儿岛县"],
  ["10/50", "冲绳县"]
];
const yellowSandArea = url => { const m = YELLOW_SAND_AREAS.find(a => YELLOW_SAND_PREFIX + a[0] + "/" === url); return m ? m[1] : null; };
function sourceLabel(s) {
  if (!s || typeof s !== "object") return "?";
  const name = SOURCE_NAME[s.type] || String(s.type);
  if (s.type === "jma_warning") return name + " " + (s.office || "?") + "/" + (s.area || "?");
  if (s.type === "soramame") return name + " " + (s.name ? s.name + " " : "") + (s.station || "?");
  if (s.type === "tenki_yellow_sand") return name + " " + (yellowSandArea(s.url) || String(s.url || "?").replace(YELLOW_SAND_PREFIX, ""));
  if (s.url) return name + " " + String(s.url).replace(/^https:\/\/tenki\.jp\//, "");
  return name;
}
function sourcesFmt(v) { return Array.isArray(v) && v.length ? v.map(sourceLabel).join(" → ") : "（无）"; }

// Issue #66: a location moved by more than MOVE_KM keeps sources tied to its
// old place (tenki pages and JMA codes per municipality, stations a few km
// apart, yellow sand per prefecture). Open-Meteo follows the coordinates.
const MOVE_KM = 2;
function distanceKm(a, b) {
  const r = Math.PI / 180, dLat = (b.latitude - a.latitude) * r, dLon = (b.longitude - a.longitude) * r;
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(a.latitude * r) * Math.cos(b.latitude * r) * Math.sin(dLon / 2) ** 2;
  return 2 * 6371 * Math.asin(Math.min(1, Math.sqrt(h)));
}
// [{ name, km, sources: [label] }] for locations present on both sides whose
// coordinates moved more than MOVE_KM and that have place-bound sources.
function movedLocations(origLocs, draftLocs) {
  const hasXY = l => l && typeof l.latitude === "number" && typeof l.longitude === "number";
  const out = [];
  for (const l of draftLocs || []) {
    const o = (origLocs || []).find(x => x && l && x.id === l.id);
    if (!hasXY(o) || !hasXY(l)) continue;
    const km = distanceKm(o, l);
    if (km <= MOVE_KM) continue;
    const bound = [].concat(l.forecast_sources || [], l.warning_sources || [], l.air_sources || [], l.dust_sources || []).filter(s => s && s.type !== "open_meteo");
    if (bound.length) out.push({ name: l.display_area || l.id, km: Math.round(km * 10) / 10, sources: bound.map(sourceLabel) });
  }
  return out;
}

// Review-dialog wording for query lists: what was added / removed, not two
// walls of text.
function queryFmt(v) { return Array.isArray(v) && v.length ? v.length + " 条：" + v.join("、") : "（空）"; }
function supplementLines(v) { return (Array.isArray(v) ? v : []).map(x => "[" + ({ ja: "日", zh: "中", en: "英" }[x.lang] || x.lang) + "] " + x.query); }
function few(items, unit) { const q = items.map(x => "「" + x + "」"); return q.length > 3 ? q.slice(0, 3).join("、") + " 等 " + q.length + " " + unit : q.join("、"); }
function listDiff(a, b) {
  a = Array.isArray(a) ? a : []; b = Array.isArray(b) ? b : [];
  const added = b.filter(x => !a.includes(x)), removed = a.filter(x => !b.includes(x));
  const parts = [];
  if (added.length) parts.push("新增 " + few(added, "条"));
  if (removed.length) parts.push("删除 " + few(removed, "条"));
  if (!parts.length) parts.push("调整了顺序");
  return parts.join("；") + "（现在 " + b.length + " 条）";
}
function topicDiff(a, b) {
  a = Array.isArray(a) ? a : []; b = Array.isArray(b) ? b : [];
  const names = x => x.map(t => t.topic);
  const added = b.filter(t => !names(a).includes(t.topic)), removed = a.filter(t => !names(b).includes(t.topic));
  const edited = b.filter(t => { const o = a.find(x => x.topic === t.topic); return o && !S.engine.deepEqual(o.queries, t.queries); });
  const common = names(b).filter(n => names(a).includes(n));
  const parts = [];
  if (added.length) parts.push("新增主题 " + few(added.map(t => t.topic || "未命名"), "个"));
  if (removed.length) parts.push("删除主题 " + few(removed.map(t => t.topic), "个"));
  if (edited.length) parts.push("修改了 " + few(edited.map(t => t.topic), "个主题") + " 的搜索词");
  if (common.join("\n") !== names(a).filter(n => common.includes(n)).join("\n")) parts.push("调整了顺序");
  return (parts.join("；") || "调整了主题") + "（现在 " + b.length + " 个主题）";
}

// Recap trigger (Issue #45). An absent key means "scheduled".
const TRIGGER_TEXT = { scheduled: "自动运行", reminder: "提醒我" };
// Email look (email.palette / email.cover). An absent key means the default.
const PALETTE_TEXT = { amber: "琥珀", teal: "松石绿", indigo: "靛蓝" };
const COVER_TEXT = { bing: "必应每日壁纸", local: "本地图片", none: "不显示" };
function triggerFmt(v) { return TRIGGER_TEXT[v === undefined ? "scheduled" : v] || String(v); }

function defMap() { return Object.fromEntries(settingDefs().map(d => [d.id, d])); }

function readSetting(def, which) { return def.read ? def.read(which) : S.engine.getPath(S[which][def.files[0]], def.path); }
// The value the run follows: a registered default fills an absent key.
function effectiveSetting(def, which) { const v = readSetting(def, which); return v === undefined ? def.dflt : v; }

function writeSetting(def, value) {
  const E = S.engine;
  if (def.write) { def.write(value); rerenderEditors(); return; }
  for (const f of def.files) {
    if (!def.local) {
      E.setPreference(S.draft[f], def.id, value);
      // Choosing the default for a key the file never had leaves the file as it was.
      if (def.dflt !== undefined && E.deepEqual(value, def.dflt) && !E.hasPath(S.orig[f], def.path)) delete E.getPath(S.draft[f], def.path.slice(0, -1))[def.path[def.path.length - 1]];
      continue;
    }
    const parent = E.getPath(S.draft[f], def.path.slice(0, -1));
    if (parent == null || typeof parent !== "object") continue;
    const key = def.path[def.path.length - 1];
    if (Array.isArray(value) && !value.length && !E.hasPath(S.orig[f], def.path)) delete parent[key];
    else parent[key] = E.clone(value);
  }
  rerenderEditors();
}

function rerenderEditors() {
  withFocusKept(() => { renderDaily(); renderPrefs(); renderRecap(); });
  updateSavebar();
}

function changedDefs() {
  if (S.loadError || !S.engine) return [];
  return settingDefs().filter(isChanged);
}

function draftIssues() {
  const out = [];
  for (const f of S.canonical) for (const i of S.engine.validateConfig(S.draft[f], f)) if (i.severity === "error") out.push(i);
  return out;
}

// Plain-language messages for the relations a user can break with a control;
// anything else falls back to the rule's own message.
const ISSUE_TEXT = {
  "news-count-order-max": "目标条数不能多于最多条数。",
  "news-count-order-min": "目标条数不能少于最少条数。",
  "deep-count-order-max": "每天篇数不能多于最多篇数。",
  "deep-count-order-min": "每天篇数不能少于最少篇数。",
  "news-timeliness-current-le-recent": "「当天新闻」的时间范围不能长于「近期新闻」。",
  "news-timeliness-recent-lt-expiry": "「近期新闻」的时间范围必须短于「旧闻不再入选」的天数。",
  "schedule-order": "四个时刻必须按 采集 → 写作与发送 → 监督兜底 → 兜底检查 的顺序，且在同一天内。",
  "email-subject": "邮件标题不能为空。",
  "news-discovery-ja": "日语发现至少保留一条查询。",
  "news-discovery-zh": "中文发现至少保留一条查询。",
  "news-discovery-en": "英语发现至少保留一条查询。",
  "news-supplement-query-text": "补充查询的内容不能为空；不需要的话可以删掉这一条。",
  "deep-topic-name": "请填写主题名称。",
  "deep-topic-unique": "主题名称和其他主题重复了。",
  "deep-topic-query-list": "每个主题至少需要一条搜索词。",
  "deep-selection-priority-in-topics": "推荐优先顺序里有已经不在主题库中的主题。",
  "deep-priority-unique": "推荐优先顺序里有重复的主题。",
  "weather-location-queries": "至少保留一条天气搜索词。",
  "weather-location-queries-item": "天气搜索词不能为空。",
  "weather-location-location": "请填写地点。",
  "weather-location-display-area": "请填写显示名称。",
  "weather-location-display-area-unique": "显示名称和其他地点重复了。",
  "weather-location-latitude": "纬度是 -90 到 90 之间的数字。",
  "weather-location-longitude": "经度是 -180 到 180 之间的数字。",
  "weather-location-nearby-item": "附近参考地名不能为空。",
  "weather-location-forecast-source-url": "tenki 预报页地址不对：tenki.jp/forecast/ 后面应是数字路径，如 6/30/6200/27212/。",
  "weather-location-warning-source-url": "tenki 警报页地址不对：tenki.jp/bousai/warn/ 后面应是数字路径，如 6/30/2721200/。",
  "weather-location-warning-source-office": "府県コード是 6 位数字，如大阪 270000。",
  "weather-location-warning-source-area": "市町村代码是 7 位数字，如八尾 2721200。",
  "weather-location-tenki-forecast-url-required": "请填写 tenki 预报页地址。",
  "weather-location-tenki-warning-url-required": "请填写 tenki 警报页地址。",
  "weather-location-jma-warning-codes-required": "JMA 来源需要府県コード和市町村代码。",
  "profile-display-name": "环境名称不能为空。",
  "timezone": "时区要填 IANA 名称，如 Asia/Tokyo。",
  "monthly-before-archive": "每月回顾和每月归档都自动运行时，回顾的开始时间要早于归档前 10 分钟。",
  "recap.weekly-trigger": "触发方式只能是「自动运行」或「提醒我」。",
  "recap.monthly-trigger": "触发方式只能是「自动运行」或「提醒我」。",
  "recap.archive-trigger": "触发方式只能是「自动运行」或「提醒我」。"
};

function issuesForDefs(defs) {
  const paths = defs.flatMap(d => [d.path].concat(d.links || []));
  const seen = new Set(), out = [];
  for (const i of draftIssues()) {
    if (!paths.some(p => p.every((x, n) => i.path[n] === x))) continue;
    const text = ISSUE_TEXT[i.rule] || i.message;
    if (!seen.has(text)) { seen.add(text); out.push(text); }
  }
  for (const d of defs) if (S.uiErrors[d.id] && !seen.has(S.uiErrors[d.id])) { seen.add(S.uiErrors[d.id]); out.push(S.uiErrors[d.id]); }
  return out;
}

function hasUiErrors() { return Object.values(S.uiErrors).some(Boolean); }
function isChanged(def) {
  if (def.exists && !(def.exists("orig") && def.exists("draft"))) return false;
  return !S.engine.deepEqual(readSetting(def, "orig"), readSetting(def, "draft"));
}

// ---------------------------------------------------------------
// Controls
// ---------------------------------------------------------------

function toggle(def, label) {
  const on = readSetting(def, "draft") !== false;
  return el("button", { class: "switch", type: "button", role: "switch", id: "sw-" + domId(def.id), "aria-checked": String(on), "aria-label": label || def.label, title: (on ? "已开启" : "已关闭") + " · 点击切换", onclick: () => writeSetting(def, !on) },
    el("span", { class: "knob" }));
}

// Integer stepper. Bounds are UI comfort limits; the config rules (validator)
// stay the authority and are checked on every change and again by the server.
function stepper(def, opt) {
  const v = Number(readSetting(def, "draft"));
  const id = "num-" + domId(def.id);
  const step = opt.step || 1;
  const set = (n) => { S.uiErrors[def.id] = ""; writeSetting(def, Math.max(opt.min, Math.min(opt.max, n))); };
  const input = el("input", { class: "num-in", id, type: "number", inputmode: "numeric", min: opt.min, max: opt.max, step: 1, value: Number.isFinite(v) ? v : "", "aria-label": opt.label || def.label });
  input.addEventListener("change", () => {
    const n = Number(input.value);
    if (input.value === "" || !Number.isInteger(n) || n < opt.min || n > opt.max) {
      S.uiErrors[def.id] = (opt.label || def.label) + "请填 " + opt.min + "–" + opt.max + " 之间的整数。";
      rerenderEditors();
      return;
    }
    set(n);
  });
  return el("span", { class: "stepper" + (isChanged(def) ? " changed" : "") },
    el("button", { class: "iconbtn", type: "button", id: id + "-dec", "aria-label": (opt.label || def.label) + " 减少", disabled: !(v - step >= opt.min), svg: ICON.minus, onclick: () => set(v - step) }),
    input,
    el("button", { class: "iconbtn", type: "button", id: id + "-inc", "aria-label": (opt.label || def.label) + " 增加", disabled: !(v + step <= opt.max), svg: ICON.plus, onclick: () => set(v + step) }),
    opt.unit ? el("span", { class: "unit" }, opt.unit) : null);
}

function timeInput(def) {
  const input = el("input", { class: "time-in" + (isChanged(def) ? " changed" : ""), type: "time", id: "time-" + domId(def.id), value: readSetting(def, "draft") || "", "aria-label": def.label, required: true });
  input.addEventListener("change", () => {
    if (/^([01][0-9]|2[0-3]):[0-5][0-9]$/.test(input.value)) { S.uiErrors[def.id] = ""; writeSetting(def, input.value); }
    else { S.uiErrors[def.id] = "请填写完整的时刻（时:分）。"; rerenderEditors(); }
  });
  return input;
}

// ---------------------------------------------------------------
// Render: shell
// ---------------------------------------------------------------

function renderAll() {
  renderBanners();
  renderDaily();
  renderPrefs();
  renderRecap();
  renderEng();
  renderDeploy();
  renderChip();
  updateSavebar();
  $("#foot").replaceChildren(
    "正在管理：", el("strong", null, (S.workspace || "Daily Brief") + " / config"),
    " · 每次保存前都会校验，失败自动恢复");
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
// Machine-runtime visibility and the Doctor are not part of it.
function gate() { return window.settingsGate(S); }
function actionsBlocked() { return gate().blocked; }

function updateSavebar() {
  const n = changedDefs().length;
  const bar = $("#savebar");
  bar.classList.toggle("show", n > 0);
  const fix = n && (hasUiErrors() || draftIssues().length > 0);
  $("#savebar-text").textContent = n ? "有 " + n + " 处修改还没保存" + (fix ? " · 有内容需要修改后才能保存" : gate().reason === "config_checking" ? " · 正在确认配置一致性…" : "") : "";
  $("#btn-save").disabled = actionsBlocked() || hasUiErrors() || draftIssues().length > 0;
  $("#btn-discard").disabled = S.busy;
}

function section(title, sub, ...body) {
  return el("div", { class: "section" },
    el("div", { class: "section-head" }, el("h2", { class: "section-title" }, title), sub ? el("p", { class: "section-sub" }, sub) : null),
    body);
}

function withFocusKept(fn) {
  const a = document.activeElement;
  const id = a && a.id;
  const sel = a && typeof a.selectionStart === "number" ? [a.selectionStart, a.selectionEnd] : null;
  fn();
  if (id) {
    const n = document.getElementById(id);
    if (n) { n.focus(); if (sel && typeof n.setSelectionRange === "function") try { n.setSelectionRange(sel[0], sel[1]); } catch (e) { /* number inputs */ } }
  }
}

// ---------------------------------------------------------------
// Render: 日常设置
// ---------------------------------------------------------------

function renderDaily() {
  const p = $("#panel-daily");
  p.replaceChildren();
  if (S.loadError || !S.engine || !S.draft[BRIEF]) return;
  const E = S.engine, rt = S.draft[BRIEF], br = S.draft[BRIEF];
  const defs = defMap();

  // Column count follows the number of environments (1 / 2 / 3 / 4 across,
  // see .envs.n* in app.css); from 5 on, the current one plus two others show
  // and the rest open from "更多环境".
  const total = S.profiles.length;
  const many = total > 4;
  const ordered = [...S.profiles].sort((a, b) => (b.id === S.activeId) - (a.id === S.activeId));
  const shown = many && !S.open.allEnvs ? ordered.slice(0, 3) : ordered;
  const envs = el("div", { class: "envs n" + (many ? (S.open.allEnvs ? "all" : 3) : total) }, shown.map(pr => {
    const current = pr.id === S.activeId;
    const tz = tzInfo(pr.timezone);
    return el("div", { class: "env" + (current ? " current" : "") },
      el("div", { class: "env-name" }, pr.name),
      el("div", { class: "env-meta" },
        el("span", null, el("span", { class: "k" }, "天气"), pr.areas.join("、") || "—"),
        el("span", null, el("span", { class: "k" }, "时间"), (tz.now ? "当地 " + tz.now + " · " : "") + (tz.offset || pr.timezone))),
      el("div", { class: "env-foot" },
        current ? el("span", { class: "badge" }, "正在使用") : el("span"),
        current ? el("button", { class: "btn small ghost", type: "button", onclick: () => { selectTab("prefs"); focusId("env-name"); } }, "编辑")
          : el("span", { class: "env-actions" },
            el("button", { class: "btn small danger-ghost", type: "button", disabled: actionsBlocked() || S.profiles.length <= 1, onclick: () => onDeleteProfile(pr) }, "删除"),
            el("button", { class: "btn small", type: "button", disabled: actionsBlocked(), onclick: () => onSwitch(pr) }, "切换到这里"))));
  }));

  // Every value below is read from the draft config (what the run will do
  // after saving); nothing restates a default.
  const n = E.getPath(rt, ["news"]) || {};
  const dr = E.getPath(rt, ["deep_reading"]) || {};
  const topics = (dr.topic_queries || []).map(t => t.topic);
  const areas = ((E.getPath(rt, ["weather", "locations"]) || []).map(l => l.display_area)).join("、");
  const autoSend = E.getPath(br, ["send_if_ready", "enabled"]) !== false;
  const recoveryOn = E.getPath(br, ["recovery", "enabled"]) !== false;
  const recoveryAt = E.getPath(br, ["schedule", "recovery"]) || "";
  const drOn = dr.enabled !== false;
  const subject = formatNetDate(String(E.getPath(br, ["email", "subject_format"]) || ""), briefToday());
  const t = n.timeliness || {};
  const regions = (n.region_order || []).slice(0, 2).join("、");
  const v = doctorView();
  const emailCheck = v && v.check("email");

  const row = (icon, title, text, control, changedDefsList) => el("div", { class: "digest-row" + ((changedDefsList || []).some(isChanged) ? " changed" : "") },
    el("div", { class: "digest-icon", svg: icon }),
    el("div", null, el("div", { class: "digest-title" }, title), el("div", { class: "digest-text" }, text)),
    control ? el("div", { class: "digest-control" }, control) : null);

  const newsIssues = issuesForDefs([defs["news.count_target"]]);
  const digest = el("div", { class: "card digest" },
    row(ICON.sun, "天气 · " + areas, "气温、分时段降水概率、天气警报和带伞建议。地点随上面的环境切换。"),
    row(ICON.news, "新闻 · 约 " + n.count_target + " 条",
      [(regions ? regions + "和世界的" : "") + "重要新闻，都会打开原始页面核实；特别重大时最多 " + n.count_max + " 条。" + (t.recent_hours ? "只选最近 " + hoursLabel(t.recent_hours) + "内有实质进展的。" : ""),
        newsIssues.length ? el("div", { class: "pref-error" }, newsIssues.join(" ")) : null],
      stepper(defs["news.count_target"], { min: 1, max: Math.max(1, Number(n.count_max) || 1), unit: "条", label: "每天新闻条数" }),
      [defs["news.count_target"]]),
    row(ICON.book, drOn ? "深度阅读 · 每天 " + dr.count_target + " 篇" : "深度阅读 · 已关闭",
      drOn ? "值得花时间读的长文或研究报告，" + (dr.dedupe_days ? dr.dedupe_days + " 天内不重复推荐。" : "") + (topics.length ? "关注：" + topics.join("、") + "。" : "")
        : "简报保留这一栏，只写「今日未启用深度阅读推荐。」，不做深度阅读搜索。",
      toggle(defs["deep_reading.enabled"], "深度阅读"), [defs["deep_reading.enabled"]]),
    row(ICON.mail, autoSend ? "邮件 · 自动发送" : "邮件 · 不自动发送",
      [autoSend ? "检查通过后自动发到你的邮箱，标题如「" + subject + "」。" : "简报照常生成并通过检查，但不会自动发送邮件。",
        autoSend && emailCheck && emailCheck.lv !== "ok"
          ? el("div", { class: "hint warn-text" }, "环境检查：邮件发送工具「" + emailCheck.word + "」。", el("button", { class: "linkbtn", type: "button", onclick: () => selectTab("eng") }, "查看"))
          : null],
      toggle(defs["send_if_ready.enabled"], "自动发送邮件"), [defs["send_if_ready.enabled"]]),
    row(ICON.shield, recoveryOn ? "兜底 · 每天 " + recoveryAt + " 自动检查" : "兜底 · 已关闭",
      recoveryOn ? "早上没发出去的简报会自动补发；需要你处理时会弹出提醒。" : "早上没发出去的简报不会自动补发，也不会弹出提醒。",
      toggle(defs["recovery.enabled"], "兜底检查"), [defs["recovery.enabled"]]),
    el("div", { class: "note" },
      el("span", null, "最多条数、时效、深度阅读细节和运行时间在 ",
        el("button", { class: "linkbtn", type: "button", onclick: () => selectTab("prefs") }, "偏好设置"),
        "。天气地点和来源在偏好设置的「当前环境与天气」；其他复杂调整：",
        el("button", { class: "linkbtn", type: "button", onclick: openAgentRequest }, "让 Agent 帮我调整"))));

  p.append(
    section("当前环境", "简报按这里的地点取天气、按这里的时区算日期。每个环境的设置都会各自保留。", envs,
      el("div", { class: "envs-bar" },
        many ? el("button", { class: "linkbtn envs-more", type: "button", onclick: () => { S.open.allEnvs = !S.open.allEnvs; renderDaily(); } },
          S.open.allEnvs ? "收起" : "更多环境（" + (total - 3) + "）") : el("span"),
        el("button", { class: "btn small", type: "button", id: "env-new", disabled: actionsBlocked(), onclick: onNewProfile }, "新建环境"))),
    section("每天早上你会收到", "当前环境下，简报的内容和发送方式。改动在底部保存后生效，所有环境通用。", digest));
}

// ---------------------------------------------------------------
// Agent handoff (text only)
// ---------------------------------------------------------------

function handoffContext() {
  const E = S.engine, br = S.orig[BRIEF] || {}, rt = S.orig[BRIEF] || {};
  const n = E.getPath(rt, ["news"]) || {}, dr = E.getPath(rt, ["deep_reading"]) || {}, t = n.timeliness || {};
  const cur = S.profiles.find(p => p.id === S.activeId);
  const v = doctorView();
  const pf = v ? v.platformFacts || {} : {};
  return {
    skillRoot: v ? v.skillRoot : "",
    profile: { id: S.activeId, name: cur ? cur.name : S.activeId, timezone: br.timezone || "" },
    schedule: Object.assign({}, br.schedule || {}),
    recap: E.clone(br.recap || {}),
    prefs: {
      newsTarget: n.count_target, newsMax: n.count_max,
      currentHours: t.current_hours, recentHours: t.recent_hours, expiryDays: t.hard_expiry_days,
      deepOn: dr.enabled !== false, deepTarget: dr.count_target, dedupeDays: dr.dedupe_days,
      autoSend: E.getPath(br, ["send_if_ready", "enabled"]) !== false,
      recoveryOn: E.getPath(br, ["recovery", "enabled"]) !== false
    },
    platform: v ? { platform: pf.platform, os: pf.os, arch: pf.architecture, shell: (v.shellFacts || {}).version } : {},
    doctorContext: v ? v.context : {}
  };
}

// Dialog showing what will be copied. `build` returns the text; `extra`
// nodes may call the returned refresh() when they change the request.
function openHandoff(title, intro, build, extra, doneMsg) {
  const pre = el("pre", { class: "prompt-preview", tabindex: "0" });
  const preview = el("details", { class: "preview" }, el("summary", null, "查看将要复制的内容"), pre);
  const refresh = () => { pre.textContent = build(); };
  refresh();
  openDialog(
    el("h2", null, title),
    intro ? el("p", null, intro) : null,
    extra || null,
    preview,
    el("p", { class: "small-print" }, "只复制文字，由你粘贴到自己正在使用的 Agent 对话里；设置窗口不会联系任何 Agent、API 或命令行。"),
    actions(
      el("button", { class: "btn ghost", type: "button", onclick: closeDialog }, "关闭"),
      el("button", { class: "btn primary", type: "button", onclick: async () => {
        if (await copyText(build(), doneMsg || "已复制，粘贴到你的 Agent 对话里即可")) { closeDialog(); return; }
        // Clipboard unavailable: keep the dialog, show and select the text.
        preview.open = true;
        pre.focus();
        selectText(pre);
      } }, "复制请求")));
  return refresh;
}

function openAgentRequest() {
  const wish = el("textarea", { class: "request-in", id: "agent-wish", "aria-label": "你想要的效果", placeholder: "例如：深度阅读多关注城市规划；周末暂停深度阅读" });
  const refresh = openHandoff("让 Agent 帮我调整",
    "新闻条数和时效、搜索词、深度阅读和关注主题、自动发送、邮件标题、运行时间、兜底检查、定期回顾、环境和天气地点与来源都可以直接在这个窗口改。其他需要一起改多处的调整，交给你的 Agent：写下想要的效果，复制这份请求即可。",
    () => H.settingsRequest(handoffContext(), wish.value), wish, "修改请求已复制，粘贴到你的 Agent 对话里即可");
  wish.addEventListener("input", refresh);
  setTimeout(() => wish.focus(), 0);
}

// ---------------------------------------------------------------
// Render: 偏好设置
// ---------------------------------------------------------------

// hideIssues: the control shows its issues next to the affected rows itself.
function prefBlock(defsIn, title, desc, scope, control, extraError, hideIssues) {
  const defs = [].concat(defsIn).filter(Boolean);
  const changed = defs.some(isChanged);
  const issues = hideIssues ? [] : issuesForDefs(defs);
  return el("div", { class: "pref" + (changed ? " changed" : "") },
    el("div", { class: "pref-head" }, el("h3", { class: "pref-title" }, title), scope),
    el("p", { class: "pref-desc" }, desc),
    control,
    extraError ? el("div", { class: "pref-error" }, extraError) : null,
    issues.length ? el("div", { class: "pref-error" }, issues.join(" ")) : null);
}

// Email look: colour palette and cover picture (email.palette / email.cover).
function lookBlock(palette, cover) {
  const seg = (def, text) => {
    const cur = effectiveSetting(def, "draft");
    return el("div", { class: "segmented", role: "group", "aria-label": def.label }, Object.keys(text).map(v =>
      el("button", { type: "button", id: "look-" + domId(def.id) + "-" + v, "aria-pressed": String(cur === v), onclick: () => { if (cur !== v) writeSetting(def, v); } }, text[v])));
  };
  return prefBlock([palette, cover], "邮件外观",
    "配色决定标题、按钮和天气卡片的强调色。封面显示在邮件最上方：必应每日壁纸每天自动更换；本地图片从数据目录下的 covers 文件夹里按日期轮换（放 .jpg 或 .png）。图片取不到时照常发送，只是没有封面。",
    scopeAll(), fields(["配色", seg(palette, PALETTE_TEXT)], ["封面", seg(cover, COVER_TEXT)]));
}

function scopeAll() { return el("span", { class: "scope", title: "保存时同步到所有环境，切换环境后仍然有效" }, "所有环境通用"); }
function scopeLocal() {
  const cur = S.profiles.find(p => p.id === S.activeId);
  return el("span", { class: "scope local", title: "只改当前环境，其他环境不受影响" }, "仅当前环境 · " + (cur ? cur.name : S.activeId));
}
function fields(...pairs) {
  return el("div", { class: "form-grid" }, pairs.map(([label, control, hint]) => [
    el("label", { for: control && control.querySelector ? ((control.querySelector("input") || control).id || null) : null }, label),
    el("div", { class: "field" }, control, hint ? el("span", { class: "field-hint" }, hint) : null)
  ]));
}

// ---------------------------------------------------------------
// Search queries, Topic Library and fallback (Settings v2, Issue #42)
//
// Everyday view shows a one-line summary per list; the editor opens in place
// (native <details>, open state kept in S.open across re-renders). Each query
// is its own row. Raw rows (blank ones included) live in S.editorText so a
// freshly added empty row survives re-rendering; the draft only receives the
// trimmed, non-blank queries. tests/settings-ui.test.js runs searchBlock and
// the helpers up to topicBlock in a VM, so they only use what it provides.
// ---------------------------------------------------------------

function searchBlock(defs) {
  const rows = ["ja", "zh", "en"].map(lang => {
    const def = defs["news.discovery_queries." + lang];
    const items = readSetting(def, "draft") || [];
    return disclosure("news-" + lang, {
      title: LANG_NAME[lang] + "发现", meta: items.length + " 条查询", changed: isChanged(def), issues: issuesAt(def.id.split("."))
    }, [
      el("p", { class: "disc-hint" }, "每天先用这些查询寻找" + LANG_NAME[lang] + "新闻。每行是一条独立的搜索，至少保留一条。"),
      queryList("news-" + lang, items, v => writeSetting(def, v), { min: 1, label: LANG_NAME[lang] + "发现查询", placeholder: "输入一条搜索，回车添加下一条" })
    ]);
  });
  rows.push(supplementRow(defs["news.supplement_queries.queries"]));
  return prefBlock([], "搜索词", "采集新闻时实际使用的搜索。平时不需要改；点开一项即可查看和编辑。", scopeAll(), el("div", { class: "disc-group" }, rows));
}

const LANG_NAME = { ja: "日语", zh: "中文", en: "英语" };

function supplementRow(def) {
  const rows = readSetting(def, "draft") || [];
  const clearText = () => { for (const key of Object.keys(S.editorText)) if (key.startsWith("supplement-query-")) delete S.editorText[key]; };
  const change = (i, key, value) => { const copy = S.engine.clone(rows); copy[i][key] = value; writeSetting(def, copy); };
  const body = rows.map((row, i) => {
    const lang = el("select", { class: "select-in", id: "supplement-lang-" + i, "aria-label": "补充查询 " + (i + 1) + " 的语言", onchange: () => change(i, "lang", lang.value) },
      ["ja", "zh", "en"].map(x => el("option", { value: x }, LANG_NAME[x])));
    lang.value = row.lang;
    const key = "supplement-query-" + i;
    const bad = issuesAt(["news", "supplement_queries", "queries", i]).length > 0;
    const query = textField({ class: "field-in" + (bad ? " invalid" : ""), id: key, "aria-label": "补充查询 " + (i + 1), placeholder: "输入补充搜索", value: S.editorText[key] === undefined ? row.query : S.editorText[key] },
      v => { S.editorText[key] = v; change(i, "query", v.trim()); });
    return el("li", { class: "q-row" }, lang, query,
      el("button", { class: "iconbtn danger", type: "button", id: "supplement-remove-" + i, title: "删除这条补充查询", "aria-label": "删除补充查询 " + (i + 1), svg: ICON.trash, onclick: () => {
        clearText();
        writeSetting(def, rows.filter((_, n) => n !== i));
        focusId(rows.length > 1 ? "supplement-query-" + Math.max(0, i - 1) : "supplement-add");
      } }));
  });
  return disclosure("news-supplement", {
    title: "补充查询", meta: rows.length ? rows.length + " 条" : "未设置", changed: isChanged(def), issues: issuesAt(def.id.split("."))
  }, [
    el("p", { class: "disc-hint" }, "只在候选新闻不足或重点地区缺新闻时补搜，沿用现有触发条件和查询预算。可以全部删除，表示不做补充查询。"),
    rows.length ? el("ol", { class: "q-list" }, body) : el("p", { class: "empty" }, "没有补充查询。候选不足时不会额外补搜。"),
    el("button", { class: "add-row", type: "button", id: "supplement-add", svg: ICON.plus, onclick: () => {
      writeSetting(def, rows.concat([{ lang: rows.length ? rows[rows.length - 1].lang : "zh", query: "" }]));
      focusId("supplement-query-" + rows.length);
    } }, "添加补充查询")
  ]);
}

// Issues (plain language) whose path lies under `prefix`.
function issuesAt(prefix) {
  const seen = new Set();
  for (const i of draftIssues()) if (prefix.every((x, n) => i.path[n] === x)) seen.add(ISSUE_TEXT[i.rule] || i.message);
  return [...seen];
}

function focusId(id) {
  if (typeof document === "undefined") return;
  const n = document.getElementById(id);
  if (n) n.focus();
}

// Collapsible row: summary line (title, meta, state tags, chevron) and an
// in-place editor. opt.lead / opt.summaryAttrs let the Topic Library add its
// drag handle and keyboard reordering to the summary.
function disclosure(key, opt, body) {
  S.open = S.open || {};
  const issues = opt.issues || [];
  const d = el("details", { class: "disc" + (opt.changed ? " changed" : "") + (issues.length ? " invalid" : "") + (opt.cls ? " " + opt.cls : ""), open: !!S.open[key],
    ontoggle: () => { S.open[key] = d.open; } },
    // "toggle" fires asynchronously; the click records the new state at once
    // so a re-render in the same task keeps the row open.
    el("summary", Object.assign({ class: "disc-sum", id: "sum-" + key, onclick: () => { S.open[key] = !d.open; } }, opt.summaryAttrs || {}),
      opt.lead || null,
      el("span", { class: "disc-title" + (opt.placeholder ? " placeholder" : "") }, opt.title),
      el("span", { class: "disc-meta" }, opt.meta || ""),
      issues.length ? el("span", { class: "tag err" }, "需要修改") : opt.changed ? el("span", { class: "tag changed" }, "已修改") : null,
      el("span", { class: "disc-chev", svg: ICON.chev, "aria-hidden": "true" })),
    el("div", { class: "disc-body" }, body, issues.length ? el("div", { class: "pref-error" }, issues.join(" ")) : null));
  return d;
}

// Text input that does not re-render while an IME composition is open
// (Chinese / Japanese input), then commits on compositionend.
function textField(attrs, onValue) {
  let composing = false;
  const input = el("input", Object.assign({ type: "text" }, attrs, {
    oncompositionstart: () => { composing = true; },
    oncompositionend: () => { composing = false; onValue(input.value); },
    oninput: (e) => { if (composing || (e && e.isComposing)) return; onValue(input.value); }
  }));
  input.value = attrs.value == null ? "" : attrs.value;
  return input;
}

// One row per query. Enter adds a row below, Backspace on an empty row
// removes it; removing stops at opt.min rows.
function queryList(key, items, onChange, opt) {
  const raw = S.editorText[key] !== undefined ? S.editorText[key] : items.slice();
  const min = opt.min || 0;
  const commit = (next, focus) => {
    S.editorText[key] = next;
    onChange(next.map(x => x.trim()).filter(Boolean));
    if (focus) focusId(focus);
  };
  const rowId = i => "q-" + key + "-" + i;
  const rows = raw.map((q, i) => {
    const input = textField({ class: "field-in", id: rowId(i), "aria-label": opt.label + " " + (i + 1), placeholder: opt.placeholder || "输入一条搜索", value: q,
      onkeydown: (e) => {
        if (e.isComposing || e.keyCode === 229) return;
        if (e.key === "Enter") { e.preventDefault(); const next = raw.slice(); next.splice(i + 1, 0, ""); commit(next, rowId(i + 1)); }
        else if (e.key === "Backspace" && input.value === "" && raw.length > Math.max(1, min)) { e.preventDefault(); commit(raw.filter((_, n) => n !== i), rowId(Math.max(0, i - 1))); }
      } }, v => commit(raw.map((x, n) => n === i ? v : x)));
    const locked = raw.length <= min;
    return el("li", { class: "q-row" }, el("span", { class: "q-index", "aria-hidden": "true" }, i + 1), input,
      el("button", { class: "iconbtn danger", type: "button", id: rowId(i) + "-remove", disabled: locked, title: locked ? "至少保留 " + min + " 条" : "删除这条", "aria-label": "删除" + opt.label + " " + (i + 1), svg: ICON.trash,
        onclick: () => commit(raw.filter((_, n) => n !== i), raw.length > 1 ? rowId(Math.max(0, i - 1)) : key + "-add") }));
  });
  return el("div", { class: "q-editor" },
    raw.length ? el("ol", { class: "q-list" }, rows) : el("p", { class: "empty" }, opt.empty || "还没有查询。"),
    el("button", { class: "add-row", type: "button", id: key + "-add", svg: ICON.plus, onclick: () => commit(raw.concat([""]), rowId(raw.length)) }, opt.addLabel || "添加查询"));
}

function topicBlock(defs) {
  const E = S.engine;
  const td = defs["deep_reading.topic_queries"], pd = defs["deep_reading.selection_priority"], fd = defs["deep_reading.discovery_queries"];
  const topics = readSetting(td, "draft") || [], priority = readSetting(pd, "draft") || [];
  const origTopics = readSetting(td, "orig") || [];
  S.open = S.open || {};
  // Library and priority change together (rename follows into priority).
  // Structural changes reset per-row raw text and move the open state along.
  //
  // Rename origin: the priority entry a topic owns is identified by its
  // position, pinned in S.editorText["topic-slot-<i>"] at the first keystroke
  // of an edit (while the name is still unique). Later keystrokes rewrite only
  // that slot, so a name briefly identical to another topic never captures or
  // strands that topic's entry. Every structural change (update with
  // openFlags) and every priority edit (setPriority) drops the pinned slots.
  const slotKey = (i) => "topic-slot-" + i;
  const ownSlot = (i) => {
    if (slotKey(i) in S.editorText) return S.editorText[slotKey(i)];
    const name = topics[i].topic;
    return topics.some((o, n) => n !== i && o.topic === name) ? -1 : priority.indexOf(name);
  };
  const setPriority = (v) => {
    for (const key of Object.keys(S.editorText)) if (key.startsWith("topic-slot-")) delete S.editorText[key];
    writeSetting(pd, v);
  };
  const update = (next, nextPriority, openFlags) => {
    if (openFlags) {
      for (const key of Object.keys(S.editorText)) if (key.startsWith("topic-")) delete S.editorText[key];
      for (const key of Object.keys(S.open)) if (/^topic-\d+$/.test(key)) delete S.open[key];
      openFlags.forEach((on, n) => { if (on) S.open["topic-" + n] = true; });
    }
    E.setPreference(S.draft[BRIEF], td.id, next);
    E.setPreference(S.draft[BRIEF], pd.id, nextPriority);
    rerenderEditors();
  };
  const flags = () => topics.map((_, n) => !!S.open["topic-" + n]);
  const move = (a, b, focus) => {
    if (b < 0 || b >= topics.length || a === b) return;
    const next = E.clone(topics), f = flags();
    next.splice(b, 0, next.splice(a, 1)[0]);
    f.splice(b, 0, f.splice(a, 1)[0]);
    update(next, priority, f);
    focusId(focus ? focus(b) : "sum-topic-" + b);
  };
  const remove = (i) => {
    const t = topics[i], slot = ownSlot(i);
    openDialog(
      el("h2", null, t.topic ? "删除主题「" + t.topic + "」？" : "删除这个未命名主题？"),
      el("p", null, "它的 " + (t.queries || []).length + " 条查询会一起移除" + (slot >= 0 ? "，也会从推荐优先顺序里去掉" : "") + "。保存之前，可以用「放弃修改」恢复。"),
      actions(
        el("button", { class: "btn ghost", type: "button", onclick: closeDialog }, "取消"),
        el("button", { class: "btn danger", type: "button", onclick: () => {
          const f = flags(); f.splice(i, 1);
          closeDialog();
          update(topics.filter((_, n) => n !== i), priority.filter((_, n) => n !== slot), f);
          focusId(topics.length > 1 ? "sum-topic-" + Math.max(0, i - 1) : "topic-add");
        } }, "删除主题")));
  };

  let from = -1;
  const list = el("ol", { class: "topic-list", "aria-label": "主题库" }, topics.map((t, i) => {
    const issues = issuesAt(["deep_reading", "topic_queries", i]);
    const changed = !origTopics.some(o => E.deepEqual(o, t));
    const nameKey = "topic-name-" + i;
    const name = textField({ class: "field-in", id: nameKey, maxlength: "40", "aria-label": "主题名称", placeholder: "例如：城市规划", value: S.editorText[nameKey] === undefined ? t.topic : S.editorText[nameKey] }, v => {
      const slot = ownSlot(i);
      S.editorText[slotKey(i)] = slot;
      S.editorText[nameKey] = v;
      const next = E.clone(topics), renamed = v.trim(), nextPriority = priority.slice();
      next[i].topic = renamed;
      if (slot >= 0) nextPriority[slot] = renamed;
      update(next, nextPriority);
    });
    const li = el("li", { class: "topic-item" });
    const grip = el("span", { class: "grip", svg: ICON.grip, title: "拖动排序（或 Alt+↑/↓）", "aria-hidden": "true", onmousedown: () => { li.draggable = true; } });
    const n = (t.queries || []).length;
    const body = [
      el("div", { class: "topic-fields" },
        el("label", { class: "field-label", for: nameKey }, "名称"), name,
        el("span", { class: "field-label" }, "搜索词"),
        queryList("topic-q-" + i, t.queries || [], qs => { const next = E.clone(topics); next[i].queries = qs; update(next, priority); }, { min: 1, label: "「" + (t.topic || "未命名") + "」的查询", placeholder: "输入一条搜索，回车添加下一条" })),
      el("div", { class: "topic-foot" },
        el("span", { class: "topic-moves" },
          el("button", { class: "iconbtn", type: "button", id: "topic-up-" + i, title: "上移", "aria-label": (t.topic || "未命名主题") + " 上移", disabled: i === 0, svg: ICON.up, onclick: () => move(i, i - 1, b => "topic-up-" + b) }),
          el("button", { class: "iconbtn", type: "button", id: "topic-down-" + i, title: "下移", "aria-label": (t.topic || "未命名主题") + " 下移", disabled: i === topics.length - 1, svg: ICON.down, onclick: () => move(i, i + 1, b => "topic-down-" + b) })),
        el("button", { class: "btn small danger-ghost", type: "button", id: "topic-remove-" + i, svg: ICON.trash, onclick: () => remove(i) }, "删除主题"))
    ];
    li.append(disclosure("topic-" + i, {
      title: t.topic || "未命名主题", placeholder: !t.topic, meta: n + " 条查询", changed, issues, lead: grip,
      summaryAttrs: { onkeydown: (e) => { if (e.altKey && (e.key === "ArrowUp" || e.key === "ArrowDown")) { e.preventDefault(); move(i, i + (e.key === "ArrowUp" ? -1 : 1)); } } }
    }, body));
    const after = (e) => { const r = li.getBoundingClientRect(); return e.clientY > r.top + r.height / 2; };
    const clear = () => list.querySelectorAll("li").forEach(x => x.classList.remove("drop-before", "drop-after"));
    li.addEventListener("dragstart", (e) => { from = i; li.classList.add("dragging"); e.dataTransfer.effectAllowed = "move"; e.dataTransfer.setData("text/plain", String(i)); });
    li.addEventListener("dragend", () => { li.draggable = false; li.classList.remove("dragging"); clear(); });
    li.addEventListener("mouseup", () => { li.draggable = false; });
    li.addEventListener("dragover", (e) => { if (from < 0) return; e.preventDefault(); clear(); li.classList.add(after(e) ? "drop-after" : "drop-before"); });
    li.addEventListener("drop", (e) => {
      e.preventDefault(); clear();
      if (from < 0) return;
      let to = i + (after(e) ? 1 : 0);
      if (to > from) to--;
      move(from, to);
      from = -1;
    });
    return li;
  }));

  const library = prefBlock([td], "关注主题", "深度阅读按这些主题搜索。点开一个主题修改名称和搜索词；拖动左侧把手调整顺序。", scopeAll(), [
    topics.length ? list : el("p", { class: "empty" }, "主题库是空的。深度阅读只会使用下面的「备用发现查询」；两者都为空时，当天合法地不推荐深度阅读。不会自动恢复默认主题。"),
    el("button", { class: "add-row", type: "button", id: "topic-add", svg: ICON.plus, onclick: () => {
      const f = flags(); f.push(true);
      update(topics.concat([{ topic: "", queries: [] }]), priority, f);
      S.editorText["topic-q-" + topics.length] = [""]; // one empty row to type into
      rerenderEditors();
      focusId("topic-name-" + topics.length);
    } }, "添加主题")
  ], null, true);

  // Secondary: explicit priority and the fallback discovery queries.
  const missing = topics.map(t => t.topic).filter(x => x && !priority.includes(x));
  const libraryOrder = topics.map(t => t.topic).filter(Boolean);
  const prioBody = [
    el("p", { class: "disc-hint" }, "深度阅读按这个顺序挑选主题。列表为空时，直接跟随主题库的顺序；没有列进来的主题，按主题库顺序接在后面。"),
    priority.length
      ? [orderList("topic-priority", priority, setPriority),
        missing.length ? el("p", { class: "small-print" }, "接在后面：" + missing.join("、")) : null,
        el("div", { class: "inline-actions" },
          el("button", { class: "btn small", type: "button", id: "topic-priority-reset", disabled: E.deepEqual(priority, libraryOrder), onclick: () => setPriority(libraryOrder) }, "按主题库顺序重排"),
          el("button", { class: "btn small ghost", type: "button", id: "topic-priority-clear", onclick: () => { setPriority([]); focusId("topic-priority-custom"); } }, "清空，改为跟随主题库"))]
      : el("div", { class: "empty with-action" },
        el("span", null, topics.length ? "现在跟随主题库顺序。" : "主题库为空，没有可排序的主题。"),
        el("button", { class: "btn small", type: "button", id: "topic-priority-custom", disabled: !libraryOrder.length, onclick: () => setPriority(libraryOrder) }, "自定义顺序"))
  ];
  const fallback = readSetting(fd, "draft") || [];
  const advanced = el("div", { class: "pref pref-sub" },
    el("div", { class: "sub-head" }, "更多主题设置"),
    el("div", { class: "disc-group" },
      disclosure("topic-priority", {
        title: "推荐优先顺序", meta: priority.length ? "自定义 · " + priority.length + " 个主题" : "跟随主题库", changed: isChanged(pd), issues: issuesAt(pd.id.split("."))
      }, prioBody),
      disclosure("dr-fallback", {
        title: "备用发现查询", meta: fallback.length ? fallback.length + " 条查询" : "未设置", changed: isChanged(fd), issues: issuesAt(fd.id.split("."))
      }, [
        el("p", { class: "disc-hint" }, "主题库提供不了可用的查询时，用这些独立的搜索发现文章。和主题库互不影响，可以为空；两者都为空时，当天不推荐深度阅读。"),
        queryList("dr-fallback", fallback, v => writeSetting(fd, v), { min: 0, label: "备用发现查询", empty: "没有备用发现查询。", placeholder: "输入一条搜索，回车添加下一条" })
      ])));
  return [library, advanced];
}

function renderRecap() {
  const p = $("#panel-recap");
  if (!p) return;
  p.replaceChildren();
  if (S.loadError || !S.engine || !S.draft[BRIEF]) return;
  const defs = defMap(), cfg = S.draft[BRIEF];
  const recap = cfg.recap || {};
  const archiveAt = (recap.archive && recap.archive.schedule && recap.archive.schedule.time) || "";
  const deadline = minusMinutes(archiveAt, 10);
  // Issue #45: the derived deadline exists only when monthly and archive are
  // both enabled and both run automatically (absent trigger = automatic).
  const auto = t => !!t && t.enabled !== false && t.trigger !== "reminder";
  const archiveAuto = auto(recap.archive);
  const jobs = [
    { k: "weekly", icon: ICON.calendar, title: "每周回顾", when: "每周日", what: "整理这一周的日报，沉淀一阶知识。",
      remind: "到时间只发一封提醒邮件，告诉你本周日报是否齐全；周报由你手动开始，也可以指定周数补跑之前的一周。" },
    { k: "monthly", icon: ICON.layers, title: "每月回顾", when: "每月 1 日", what: "综合各周回顾和跨周趋势，沉淀二阶知识。",
      remind: "到时间只发一封提醒邮件；由你手动开始，没有截止时间。上个月已经归档也能运行，月报会写回归档目录。" },
    { k: "archive", icon: ICON.archive, title: "每月归档", when: "每月 1 日", what: "整理并归档上个月的资料。",
      remind: "到时间只发一封提醒邮件，告诉你月回顾是否已完成；由你手动开始。已经归档过的月份会跳过，不会重复移动。" }
  ];
  const rows = jobs.map(j => {
    const on = defs["recap." + j.k + ".enabled"], time = defs["recap." + j.k + ".schedule.time"], trig = defs["recap." + j.k + ".trigger"];
    const enabled = readSetting(on, "draft") !== false;
    const mode = effectiveSetting(trig, "draft");
    const remind = mode === "reminder";
    const at = readSetting(time, "draft") || "—";
    const issues = issuesForDefs([on, time, trig]);
    const modeSwitch = el("div", { class: "segmented recap-trigger", role: "group", "aria-label": j.title + "的触发方式" },
      ["scheduled", "reminder"].map(m => el("button", {
        type: "button", id: "trigger-" + j.k + "-" + m, "aria-pressed": String(mode === m),
        onclick: () => { if (mode !== m) writeSetting(trig, m); }
      }, TRIGGER_TEXT[m])));
    let hint = null;
    if (enabled && !remind && j.k === "monthly" && archiveAuto && deadline)
      hint = "需在 " + deadline + " 前完成（每月归档 " + archiveAt + " 自动运行前 10 分钟）";
    else if (enabled && !remind && j.k === "monthly")
      hint = "每月归档" + (recap.archive && recap.archive.enabled === false ? "已关闭" : "设为提醒") + "，月回顾没有截止时间。";
    return el("div", { class: "recap-row" + (enabled ? "" : " off") + (isChanged(on) || isChanged(time) || isChanged(trig) ? " changed" : "") },
      el("div", { class: "digest-icon", svg: j.icon }),
      el("div", { class: "recap-main" },
        el("div", { class: "digest-title" }, j.title, el("span", { class: "recap-when" }, j.when + " · " + at + (remind ? " 提醒" : ""))),
        el("div", { class: "digest-text" }, enabled ? (remind ? j.remind : j.what + "到时间由你平台上的定时任务自动运行。") : "已关闭：到时间不运行、也不提醒；手动开始也会直接结束，不写数据、不通知、不归档。"),
        el("div", { class: "recap-time" },
          modeSwitch,
          el("span", { class: "recap-at" }, el("label", { for: "time-" + domId(time.id) }, remind ? "提醒时间" : "运行时间"), timeInput(time)),
          hint ? el("span", { class: "field-hint" }, hint) : null),
        issues.length ? el("div", { class: "pref-error" }, issues.join(" ")) : null),
      el("div", { class: "digest-control" }, toggle(on, j.title)));
  });
  const flow = ["日报", "每周回顾", "一阶知识", "每月回顾", "二阶知识", "每月归档"];
  p.append(
    section("定期回顾", "在每天的简报之外，按周、按月回顾已经发出的内容。时间按当前环境的时区（" + cfg.timezone + "）计算。",
      el("div", { class: "card" },
        el("div", { class: "card-head" }, el("span", { class: "card-head-text" }, "开关和时间是期望状态，保存后写入配置"), scopeAll()),
        rows,
        el("div", { class: "state-note" },
          el("div", null,
            el("div", null, el("strong", null, "期望状态"), "　回顾和提醒任务每次启动时，按这里的开关和触发方式决定做什么。"),
            el("div", null, el("strong", null, "提醒我"), "　到时间不自动运行，只按本机的邮件工具给你发一封提醒，列出材料是否齐全；之后由你让 Agent 手动开始。"),
            el("div", null, el("strong", null, "实际定时任务"), "　无法确认。设置窗口看不到你平台上的定时任务，保存也不会修改它们。")),
          el("button", { class: "btn small", type: "button", onclick: () => openScheduleSync(S.scheduleBefore) }, "同步定时任务…")))),
    section("知识从哪里来", null,
      el("div", { class: "card flow-card" },
        el("ol", { class: "flow" }, flow.map((x, i) => el("li", { class: i === 2 || i === 4 ? "k" : null }, el("span", null, x)))),
        el("p", { class: "small-print" }, "知识是回顾任务成功后的产物：一阶知识随每周回顾写入，二阶知识随每月回顾写入。没有单独的知识开关；关闭回顾会保留已有的知识。"))));
}

function minusMinutes(hhmm, m) {
  const x = /^([01][0-9]|2[0-3]):([0-5][0-9])$/.exec(hhmm || "");
  if (!x) return "";
  const t = (Number(x[1]) * 60 + Number(x[2]) - m + 1440) % 1440;
  return String(Math.floor(t / 60)).padStart(2, "0") + ":" + String(t % 60).padStart(2, "0");
}

function renderPrefs() {
  const p = $("#panel-prefs");
  p.replaceChildren();
  if (S.loadError || !S.engine || !S.draft[BRIEF]) return;
  const defs = defMap();
  const E = S.engine;
  const nd = E.getPath(S.draft[BRIEF], ["news"]) || {};
  const dd = E.getPath(S.draft[BRIEF], ["deep_reading"]) || {};
  const br = S.draft[BRIEF];
  const tz = (S.orig[BRIEF] && S.orig[BRIEF].timezone) || "";

  const newsCard = el("div", { class: "card" },
    prefBlock([defs["news.count_target"], defs["news.count_max"]], "每天几条新闻",
      "通常选够「目标」条就停；只有出现特别重大的独立事件时才会多选，最多不超过「最多」。可靠来源不够时宁可少于目标，也不凑数。",
      scopeAll(), fields(
        ["目标", stepper(defs["news.count_target"], { min: 1, max: Math.max(1, Number(nd.count_max) || 1), unit: "条", label: "新闻目标条数" })],
        ["最多", stepper(defs["news.count_max"], { min: Math.max(1, Number(nd.count_target) || 1), max: 15, unit: "条", label: "新闻最多条数" })])),
    prefBlock([defs["news.timeliness.current_hours"], defs["news.timeliness.recent_hours"], defs["news.timeliness.hard_expiry_days"]], "新闻时效",
      "按事件「最新一次实质进展」的时间判断，不按文章发布时间。",
      scopeAll(), fields(
        ["当天新闻", stepper(defs["news.timeliness.current_hours"], { min: 1, max: 72, step: 6, unit: "小时内", label: "当天新闻的时间范围" }), "优先入选"],
        ["近期新闻", stepper(defs["news.timeliness.recent_hours"], { min: 1, max: 336, step: 12, unit: "小时内", label: "近期新闻的时间范围" }), "仍可入选，同等重要时排在当天新闻之后"],
        ["旧闻不再入选", stepper(defs["news.timeliness.hard_expiry_days"], { min: 1, max: 30, unit: "天后", label: "旧闻不再入选的天数" }), "超过这么久没有新进展就排除"])),
    prefBlock(defs["news.region_order"], "新闻地区",
      "简报按这些地区平衡新闻，排在前两位的地区如果当天一条新闻都没找到，会额外补搜一次。拖动或用箭头调整顺序；点地区名可以改名，也可以添加或删除地区。地区名只用于排序和补搜判断，不会改动搜索词。",
      scopeAll(), orderList("region", readSetting(defs["news.region_order"], "draft") || [], v => writeSetting(defs["news.region_order"], v), { editable: true, addPlaceholder: "添加地区，回车确认" })),
    prefBlock(defs["news.preferred_sources"], "优先参考的新闻来源",
      "采集新闻时优先从这些媒体核实；名单之外的可靠来源仍然可以入选。",
      scopeAll(), chipEditor("sources", readSetting(defs["news.preferred_sources"], "draft") || [], v => writeSetting(defs["news.preferred_sources"], v), "添加媒体，回车确认")),
    searchBlock(defs));

  const drOn = dd.enabled !== false;
  const deepCard = el("div", { class: "card" + (drOn ? "" : " muted-card") },
    drOn ? null : el("div", { class: "card-note" }, "深度阅读目前已关闭（在", el("button", { class: "linkbtn", type: "button", onclick: () => selectTab("daily") }, "日常设置"), "开启）。下面的设置会保留，重新开启后生效。"),
    prefBlock([defs["deep_reading.count_target"], defs["deep_reading.count_max"]], "每天几篇",
      "找到「每天」的篇数就停止搜索，不为凑数降低标准；没有合适的就不推荐。",
      scopeAll(), fields(
        ["每天", stepper(defs["deep_reading.count_target"], { min: 1, max: Math.max(1, Number(dd.count_max) || 1), unit: "篇", label: "深度阅读每天篇数" })],
        ["最多", stepper(defs["deep_reading.count_max"], { min: Math.max(1, Number(dd.count_target) || 1), max: 5, unit: "篇", label: "深度阅读最多篇数" })])),
    prefBlock([defs["deep_reading.freshness_days"], defs["deep_reading.dedupe_days"]], "时效与去重",
      "优先推荐较新的内容；经久不衰的好文章也可以入选，但会注明不是当天新闻。推荐过的文章在一段时间内不会重复出现。",
      scopeAll(), fields(
        ["优先推荐", stepper(defs["deep_reading.freshness_days"], { min: 1, max: 365, step: 5, unit: "天内的内容", label: "深度阅读优先时效" })],
        ["不重复推荐", stepper(defs["deep_reading.dedupe_days"], { min: 1, max: 90, unit: "天内推荐过的", label: "深度阅读不重复推荐的天数" })])),
    topicBlock(defs));

  const autoSend = E.getPath(br, ["send_if_ready", "enabled"]) !== false;
  const mailCard = el("div", { class: "card" },
    autoSend ? null : el("div", { class: "card-note" }, "自动发送目前已关闭（在", el("button", { class: "linkbtn", type: "button", onclick: () => selectTab("daily") }, "日常设置"), "开启），标题会在重新开启后使用。"),
    subjectBlock(defs["email.subject_format"]),
    lookBlock(defs["email.palette"], defs["email.cover"]));

  const schedDefs = ["schedule.collector", "schedule.writer_sender", "schedule.supervisor", "schedule.recovery"].map(id => defs[id]);
  const schedChanged = schedDefs.some(isChanged);
  const recoveryOn = E.getPath(br, ["recovery", "enabled"]) !== false;
  const scheduleCard = el("div", { class: "card" },
    prefBlock(schedDefs, "每天的运行时间",
      "四个阶段每天开始的时刻，按当前环境的时区（" + tz + "）计算。从「采集」到「兜底检查」这段时间里，设置窗口不能保存或切换环境。",
      scopeAll(), [
        fields(
          ["采集", timeInput(defs["schedule.collector"]), "搜索并核实天气、新闻和深度阅读"],
          ["写作与发送", timeInput(defs["schedule.writer_sender"]), "写成简报、检查并发送"],
          ["监督兜底", timeInput(defs["schedule.supervisor"]), "前面没完成时接手补救"],
          ["兜底检查", timeInput(defs["schedule.recovery"]), recoveryOn ? "补发没发出去的简报" : "兜底检查已关闭，这个时刻只用于计算不能保存的时段"]),
        el("div", { class: "callout" + (schedChanged ? " warn" : "") },
          el("span", null, "这里改的是配置里的时间：运行流程和设置窗口都按它执行，但你的 Agent 平台上的定时任务不会自动跟着变。保存后，把「同步定时任务」请求交给你的 Agent。"),
          el("button", { class: "btn small", type: "button", onclick: () => openScheduleSync(S.scheduleBefore) }, "同步定时任务…"))
      ]));

  p.append(
    section("新闻", null, newsCard),
    section("深度阅读", null, deepCard),
    section("邮件", null, mailCard),
    section("运行时间", null, scheduleCard),
    section("当前环境与天气", "名称、时区和天气地点只属于当前环境，其他环境各自保留。", envCard(defs)),
    section("设置窗口", "这个窗口用什么浏览器、在哪里打开。只存在这台电脑上，点选后立即保存，不需要底部的保存按钮。", windowCard()));
}

// ---------------------------------------------------------------
// Current environment and weather (偏好设置): name, timezone, locations,
// fixed weather sources with a 测试 button, nearby names, search queries.
// ---------------------------------------------------------------

function locDef(defs, id, key) { return defs["loc:" + id + ":" + key]; }

async function setTimezone(iana) {
  const v = String(iana || "").trim();
  if (!v) { S.uiErrors.envTimezone = "请填写时区。"; rerenderEditors(); return; }
  let r;
  try { r = await api("POST", "/api/timezone", { iana: v }); } catch (e) { return; }
  if (!r.ok) { S.uiErrors.envTimezone = r.data.message || "不认识这个时区。"; rerenderEditors(); return; }
  S.uiErrors.envTimezone = "";
  S.draft[BRIEF].timezone = r.data.iana;
  S.draft[BRIEF].validator_timezone_id = r.data.windows;
  rerenderEditors();
}

function envCard(defs) {
  const E = S.engine, br = S.draft[BRIEF];
  const nameDef = defs.envName, tzDef = defs.envTimezone;
  const zones = (typeof Intl.supportedValuesOf === "function") ? Intl.supportedValuesOf("timeZone") : [];
  const tzIn = el("input", { class: "field-in", id: "env-timezone", list: "tz-list", value: br.timezone || "", "aria-label": "时区", onchange: () => setTimezone(tzIn.value) });
  const envBlock = prefBlock([nameDef, tzDef], "环境", "环境名称显示在环境卡片上。时区决定简报的日期和每天的运行时间；改时区时，对应的 Windows 时区（" + (br.validator_timezone_id || "—") + "）会自动换算。", scopeLocal(), [
    fields(
      ["名称", textField({ class: "field-in", id: "env-name", "aria-label": "环境名称", value: S.editorText["env-name"] === undefined ? (br.profile && br.profile.display_name) || "" : S.editorText["env-name"] },
        v => { S.editorText["env-name"] = v; writeSetting(nameDef, v.trim()); })],
      ["时区", el("span", null, tzIn, el("datalist", { id: "tz-list" }, zones.map(z => el("option", { value: z })))), "IANA 名称，如 Asia/Tokyo、Asia/Shanghai"]),
    isChanged(tzDef) ? el("div", { class: "callout warn" }, el("span", null, "改了时区：保存后，平台上的定时任务可能也要按新时区同步。"),
      el("button", { class: "btn small", type: "button", onclick: () => openScheduleSync(S.scheduleBefore) }, "同步定时任务…")) : null
  ]);

  const locs = E.getPath(br, ["weather", "locations"]) || [];
  const listDef = defs.weatherLocations;
  const moveLoc = (i, d) => { const a = locs.slice(); const [x] = a.splice(i, 1); a.splice(i + d, 0, x); br.weather.locations = a; rerenderEditors(); };
  const blocks = locs.map((l, i) => locationBlock(defs, l, i, locs.length, moveLoc));
  const addLoc = () => {
    let n = locs.length + 1;
    while (locs.some(l => l.id === "place-" + n)) n++;
    br.weather.locations = locs.concat([{ id: "place-" + n, role: "other", location: "", display_area: "", nearby_reference: [], search_queries: [] }]);
    rerenderEditors();
    focusId("loc-place-" + n + "-location");
  };
  return el("div", { class: "card" }, envBlock, blocks,
    el("div", { class: "pref" + (isChanged(listDef) ? " changed" : "") },
      el("button", { class: "add-row", type: "button", id: "loc-add", svg: ICON.plus, onclick: addLoc }, "添加天气地点"),
      el("p", { class: "hint" }, "第一个「本人」地点用于判断时区与带伞建议，不能删除；其他地点可以增删和调整顺序。")));
}

function locationBlock(defs, l, i, count, moveLoc) {
  const id = l.id, key = "loc-" + domId(id);
  const d = k => locDef(defs, id, k);
  const sub = ["location", "display_area", "latitude", "longitude", "nearby_reference", "forecast_sources", "warning_sources", "air_sources", "dust_sources", "search_queries"].map(d).filter(Boolean);
  const self = l.role === "self";
  const text = (k, label, placeholder) => textField({ class: "field-in", id: key + "-" + k, "aria-label": label, placeholder, value: S.editorText[key + "-" + k] === undefined ? (l[k] || "") : S.editorText[key + "-" + k] },
    v => { S.editorText[key + "-" + k] = v; writeSetting(d(k), v.trim()); });
  const num = (k, label) => {
    const input = el("input", { class: "num-in wide", id: key + "-" + k, type: "number", step: "0.01", "aria-label": label, value: l[k] === undefined ? "" : l[k] });
    input.addEventListener("change", () => writeSetting(d(k), input.value === "" ? undefined : Number(input.value)));
    return input;
  };
  const hasSources = (l.forecast_sources || []).length + (l.warning_sources || []).length > 0;
  const qdef = d("search_queries");
  const queries = readSetting(qdef, "draft") || [];
  const queryEditor = queryList(key + "-q", queries, v => writeSetting(qdef, v), { min: 1, label: "天气搜索词", placeholder: "输入一条搜索，回车添加下一条" });
  const issues = issuesForDefs(sub.filter(x => !/sources|search_queries/.test(x.id)));
  return el("div", { class: "pref loc" + (sub.some(isChanged) ? " changed" : "") },
    el("div", { class: "pref-head" },
      el("h3", { class: "pref-title" }, (l.display_area || "新地点") + (self ? "（本人）" : "")),
      el("span", { class: "loc-tools" },
        el("button", { class: "iconbtn", type: "button", id: key + "-up", "aria-label": "上移", disabled: i === 0, svg: ICON.up, onclick: () => moveLoc(i, -1) }),
        el("button", { class: "iconbtn", type: "button", id: key + "-down", "aria-label": "下移", disabled: i === count - 1, svg: ICON.down, onclick: () => moveLoc(i, 1) }),
        el("button", { class: "iconbtn danger", type: "button", id: key + "-remove", "aria-label": "删除这个地点", title: self ? "「本人」地点不能删除" : "删除这个地点", disabled: self, svg: ICON.trash,
          onclick: () => { S.draft[BRIEF].weather.locations = S.draft[BRIEF].weather.locations.filter(x => x.id !== id); rerenderEditors(); } }))),
    fields(
      ["地点", text("location", "地点", "如 大阪府八尾市")],
      ["显示名称", text("display_area", "显示名称", "如 大阪·八尾"), "简报里显示的名字"],
      ["经纬度", el("span", { class: "pair" }, num("latitude", "纬度"), num("longitude", "经度")), "Open-Meteo 来源按经纬度取预报"]),
    issues.length ? el("div", { class: "pref-error" }, issues.join(" ")) : null,
    sourceEditor(d("forecast_sources"), "forecast", l, i),
    sourceEditor(d("warning_sources"), "warning", l, i),
    sourceEditor(d("air_sources"), "air", l, i),
    sourceEditor(d("dust_sources"), "dust", l, i),
    el("div", { class: "field-label" }, "附近参考地名"),
    chipEditor(key + "-nearby", readSetting(d("nearby_reference"), "draft") || [], v => writeSetting(d("nearby_reference"), v), "添加地名，回车确认"),
    el("p", { class: "hint" }, "用来确认搜到的是你所在的区域，不会写进简报。"),
    el("div", { class: "disc-group single" },
      disclosure(key + "-q", { title: hasSources ? "高级 · 天气搜索词" : "天气搜索词", meta: queries.length + " 条查询", changed: isChanged(qdef), issues: issuesForDefs([qdef]) }, [
        el("p", { class: "disc-hint" }, hasSources
          ? "这个地点有固定来源，每天由脚本直接取数；只有固定来源都取不到时，才会用这些搜索词去搜。至少保留一条。"
          : "这个地点没有固定来源，每天按这些搜索词搜索天气和预警。至少保留一条。"),
        queryEditor
      ])));
}

// Fixed weather sources of one location: ordered rows (type + parameters),
// each with a 测试 button that fetches it once through the settings server
// (same fixed addresses and parsing as scripts/fetch-weather.ps1).
const TENKI_PREFIX = { tenki_forecast: "https://tenki.jp/forecast/", tenki_warning: "https://tenki.jp/bousai/warn/" };
const TEST_STATE = { ok: "可用", attention: "可用，但需要注意", failed: "失效", unconfirmed: "无法确认" };

function newSource(type) {
  if (type === "jma_warning") return { type, office: "", area: "" };
  if (TENKI_PREFIX[type]) return { type, url: "" };
  if (type === "soramame") return { type, station: "", name: "" };
  if (type === "tenki_yellow_sand") return { type, url: "" };
  return { type };
}
const SOURCE_KIND_TEXT = {
  forecast: { title: "预报来源", hint: "按顺序取天气、气温和降水概率，缺的字段由下一个来源补上", empty: "两类来源都没有时，这个地点按搜索词采集。" },
  warning: { title: "警报来源", hint: "全部都会取：第一个可用的作答，下一个用来交叉核对", empty: "" },
  air: { title: "空气质量测站", hint: "按顺序取第一个有实测数据的测站；都取不到时简报写明暂缺，不改用模型预报", empty: "没有测站时，空气质量用 Open-Meteo（CAMS）模型预报。" },
  dust: { title: "黄砂预报", hint: "按顺序取第一个能读到的页面；只有达到提示线才写进简报", empty: "没有黄砂预报时，简报不写黄砂。" }
};

function sourceEditor(def, kind, loc, li) {
  if (!def) return null;
  const rows = readSetting(def, "draft") || [];
  const types = SOURCE_TYPES[kind];
  const key = "src-" + domId(loc.id) + "-" + kind;
  const set = next => { for (const k of Object.keys(S.editorText)) if (k.startsWith(key + "-")) delete S.editorText[k]; writeSetting(def, next); };
  const change = (n, patch, keepText) => { const copy = S.engine.clone(rows); copy[n] = patch; if (keepText) writeSetting(def, copy); else set(copy); };
  S.srcTest = S.srcTest || {};
  const body = rows.map((src, n) => {
    const rid = key + "-" + n;
    const typeSel = el("select", { class: "select-in", id: rid + "-type", "aria-label": "来源 " + (n + 1) + " 的类型", onchange: () => change(n, newSource(typeSel.value)) },
      Object.keys(types).map(x => el("option", { value: x }, types[x])));
    typeSel.value = src.type;
    let params;
    if (TENKI_PREFIX[src.type]) {
      const prefix = TENKI_PREFIX[src.type];
      const shown = S.editorText[rid + "-url"] !== undefined ? S.editorText[rid + "-url"] : String(src.url || "").replace(prefix, "");
      params = el("span", { class: "src-url" }, el("span", { class: "src-prefix" }, prefix.replace("https://", "")),
        textField({ class: "field-in", id: rid + "-url", "aria-label": "来源 " + (n + 1) + " 的地址路径", placeholder: src.type === "tenki_forecast" ? "6/30/6200/27212/" : "6/30/2721200/", value: shown }, v => {
          S.editorText[rid + "-url"] = v;
          let path = v.trim().replace(/^https?:\/\/tenki\.jp\//, "").replace(src.type === "tenki_forecast" ? /^forecast\// : /^bousai\/warn\//, "").replace(/^\/+/, "");
          if (path && !path.endsWith("/")) path += "/";
          change(n, Object.assign({}, src, { url: path ? prefix + path : "" }), true);
        }));
    } else if (src.type === "jma_warning") {
      const code = (k, label, ph) => textField({ class: "field-in code", id: rid + "-" + k, "aria-label": label, placeholder: ph, inputmode: "numeric", value: S.editorText[rid + "-" + k] !== undefined ? S.editorText[rid + "-" + k] : (src[k] || "") },
        v => { S.editorText[rid + "-" + k] = v; change(n, Object.assign({}, src, { [k]: v.trim() }), true); });
      params = el("span", { class: "pair" },
        el("span", { class: "src-url" }, el("span", { class: "src-prefix" }, "府県"), code("office", "府県コード", "270000")),
        el("span", { class: "src-url" }, el("span", { class: "src-prefix" }, "市町村"), code("area", "市町村代码", "2721200")));
    } else if (src.type === "soramame") {
      const field = (k, label, ph, extra) => textField(Object.assign({ class: "field-in" + (k === "station" ? " code" : ""), id: rid + "-" + k, "aria-label": label, placeholder: ph, value: S.editorText[rid + "-" + k] !== undefined ? S.editorText[rid + "-" + k] : (src[k] || "") }, extra || {}),
        v => {
          S.editorText[rid + "-" + k] = v;
          const next = Object.assign({}, src, { [k]: v.trim() });
          if (k === "name" && !next.name) delete next.name;
          change(n, next, true);
        });
      params = el("span", { class: "pair" },
        el("span", { class: "src-url" }, el("span", { class: "src-prefix" }, "测站编号"), field("station", "测站编号", "27212010", { inputmode: "numeric" })),
        el("span", { class: "src-url" }, el("span", { class: "src-prefix" }, "名称"), field("name", "测站名称", "八尾站")));
    } else if (src.type === "tenki_yellow_sand") {
      const known = yellowSandArea(src.url);
      const areaSel = el("select", { class: "select-in", id: rid + "-area", "aria-label": "来源 " + (n + 1) + " 的都道府县",
        onchange: () => change(n, Object.assign({}, src, { url: areaSel.value ? YELLOW_SAND_PREFIX + areaSel.value + "/" : "" })) },
        el("option", { value: "" }, "选择都道府县…"),
        !known && src.url ? el("option", { value: String(src.url).replace(YELLOW_SAND_PREFIX, "").replace(/\/$/, "") }, "其他：" + src.url) : null,
        YELLOW_SAND_AREAS.map(a => el("option", { value: a[0] }, a[1])));
      areaSel.value = String(src.url || "").replace(YELLOW_SAND_PREFIX, "").replace(/\/$/, "");
      params = areaSel;
    } else {
      const has = typeof loc.latitude === "number" && typeof loc.longitude === "number";
      params = el("span", { class: has ? "src-note" : "src-note warn-text" }, has ? "按地点经纬度 " + loc.latitude + ", " + loc.longitude : "需要先填写地点的经纬度");
    }
    const tkey = JSON.stringify([src, loc.latitude, loc.longitude]);
    const res = S.srcTest[tkey];
    const bad = issuesAt(["weather", "locations", li, def.path[3], n]);
    return el("li", { class: "src-row" + (bad.length ? " invalid" : "") },
      el("span", { class: "q-index", "aria-hidden": "true" }, n + 1), typeSel, params,
      el("span", { class: "src-tools" },
        el("button", { class: "btn small", type: "button", id: rid + "-test", disabled: !!(res && res.loading), onclick: () => testSource(tkey, src, loc) }, res && res.loading ? "测试中…" : "测试"),
        el("button", { class: "iconbtn", type: "button", id: rid + "-up", "aria-label": "上移", disabled: n === 0, svg: ICON.up, onclick: () => { const a = rows.slice(); [a[n - 1], a[n]] = [a[n], a[n - 1]]; set(a); } }),
        el("button", { class: "iconbtn", type: "button", id: rid + "-down", "aria-label": "下移", disabled: n === rows.length - 1, svg: ICON.down, onclick: () => { const a = rows.slice(); [a[n + 1], a[n]] = [a[n], a[n + 1]]; set(a); } }),
        el("button", { class: "iconbtn danger", type: "button", id: rid + "-remove", "aria-label": "删除来源 " + (n + 1), svg: ICON.trash, onclick: () => set(rows.filter((_, x) => x !== n)) })),
      bad.length ? el("div", { class: "pref-error src-msg" }, bad.join(" ")) : null,
      res && !res.loading ? testResult(res) : null);
  });
  const text = SOURCE_KIND_TEXT[kind], title = text.title;
  return el("div", { class: "src-block" + (isChanged(def) ? " changed" : "") },
    el("div", { class: "field-label" }, title, el("span", { class: "field-hint" }, text.hint)),
    rows.length ? el("ol", { class: "q-list src-list" }, body) : el("p", { class: "empty" }, "没有" + title + "。" + text.empty),
    el("button", { class: "add-row", type: "button", id: key + "-add", svg: ICON.plus, onclick: () => set(rows.concat([newSource(Object.keys(types)[0])])) }, "添加" + title));
}

async function testSource(tkey, src, loc) {
  S.srcTest[tkey] = { loading: true };
  rerenderEditors();
  let r;
  try { r = await api("POST", "/api/weather-source-test", { source: src, location: { latitude: loc.latitude, longitude: loc.longitude } }); }
  catch (e) { S.srcTest[tkey] = { error: "与设置服务的连接中断。" }; rerenderEditors(); return; }
  S.srcTest[tkey] = r.ok ? r.data.result : { error: r.data.message || "测试没有完成。" };
  rerenderEditors();
}

function testResult(res) {
  if (res.error) return el("div", { class: "src-msg test-fail" }, res.error);
  const good = res.state === "ok" || res.state === "attention";
  return el("div", { class: "src-msg " + (good ? "test-ok" : "test-fail") },
    el("strong", null, TEST_STATE[res.state] || res.state),
    res.data_time ? " · 数据时刻 " + res.data_time : "",
    res.summary ? el("div", null, res.summary) : null,
    res.detail ? el("div", { class: "small-print" }, res.detail) : null,
    good ? null : el("div", { class: "small-print" }, "测试没通过也可以保存；每天运行时会自动换用下一个来源。"));
}
// ---------------------------------------------------------------
// Settings window: browser, where it opens, last position
// (machine-local, /api/window; see scripts/lib/settings-window.ps1)
// ---------------------------------------------------------------

const WIN_BROWSER = { chrome: "Chrome", edge: "Edge", firefox: "Firefox", default: "系统默认浏览器" };
const WIN_APP_BROWSERS = ["chrome", "edge"];  // app windows: the page can move and resize itself
const WIN_MODE = { centered: "居中", maximized: "最大化", remember: "记住上次的位置和大小" };
const WIN_ASPECT = { "16:10": "16:10", "16:9": "16:9" };
const WIN_SCALE = { 70: "70%", 80: "80%", 90: "90%", 100: "100%" };

function winArea() {
  return { x: screen.availLeft || 0, y: screen.availTop || 0, w: screen.availWidth, h: screen.availHeight };
}
// Same formula as Get-SettingsWindowCentered in settings-window.ps1.
function winCentered(prefs) {
  const a = winArea(), ratio = prefs.aspect === "16:9" ? 16 / 9 : 16 / 10;
  let w = a.w * prefs.scale / 100, h = w / ratio;
  const maxH = a.h * prefs.scale / 100;
  if (h > maxH) { h = maxH; w = h * ratio; }
  w = Math.round(w); h = Math.round(h);
  return { x: a.x + Math.floor((a.w - w) / 2), y: a.y + Math.floor((a.h - h) / 2), w, h };
}
function winIsMaximized() {
  const a = winArea();
  return window.outerWidth >= a.w - 2 && window.outerHeight >= a.h - 2;
}
function winTarget(prefs) {
  const last = prefs.last;
  if (prefs.open_mode === "maximized" || (prefs.open_mode === "remember" && last && last.maximized)) return "max";
  if (prefs.open_mode === "remember" && last) {
    const a = winArea();
    const visible = last.x < a.x + a.w - 80 && last.x + last.w > a.x + 80 && last.y >= a.y - 20 && last.y < a.y + a.h - 80;
    if (visible) return { x: last.x, y: last.y, w: Math.min(last.w, a.w), h: Math.min(last.h, a.h) };
  }
  return winCentered(prefs);
}
// moveTo/resizeTo work in Chrome/Edge app windows even when the browser was
// already running (when the launch flags are ignored); a normal tab ignores them.
function placeWindow(prefs) {
  const t = winTarget(prefs);
  try {
    if (t === "max") {
      if (winIsMaximized()) return;
      const a = winArea();
      window.moveTo(a.x, a.y); window.resizeTo(a.w, a.h);
    } else {
      // Resize first: a browser keeps a big window on screen, so moving it
      // down before it shrinks gets clamped. Move again once the size settled.
      window.resizeTo(t.w, t.h); window.moveTo(t.x, t.y);
      setTimeout(() => { try { window.moveTo(t.x, t.y); } catch (e) { /* ignore */ } }, 150);
    }
  } catch (e) { /* not allowed here: leave the window as it is */ }
}

async function loadWindowPrefs() {
  let r;
  try { r = await api("GET", "/api/window"); } catch (e) { return; }
  if (!r.ok) return;
  S.win = r.data.prefs;
  let placed = false;
  try { placed = sessionStorage.getItem("daily-brief-window-placed") === "1"; } catch (e) { /* ignore */ }
  if (!placed) {
    placeWindow(S.win);
    try { sessionStorage.setItem("daily-brief-window-placed", "1"); } catch (e) { /* ignore */ }
  }
  trackWindow();
  if (S.tab === "prefs") renderPrefs();
}

// Report the window's position and size (moves fire no event, so poll),
// once it has stayed put for a moment.
function trackWindow() {
  const read = () => winIsMaximized()
    ? { x: screen.availLeft || 0, y: screen.availTop || 0, w: winArea().w, h: winArea().h, maximized: true }
    : { x: window.screenX, y: window.screenY, w: window.outerWidth, h: window.outerHeight, maximized: false };
  const same = (a, b) => a && b && a.x === b.x && a.y === b.y && a.w === b.w && a.h === b.h && a.maximized === b.maximized;
  let seen = read(), sent = S.win && S.win.last;
  const send = (b, keepalive) => {
    if (b.w < 400 || b.h < 300 || same(b, sent)) return;
    sent = b;
    if (S.win) S.win.last = b;
    if (keepalive) {
      try { fetch("/api/window", { method: "POST", keepalive: true, headers: { "Content-Type": "application/json", "X-Settings-Token": S.token || "", "X-Settings-Client": S.clientId }, body: JSON.stringify({ last: b }) }); } catch (e) { /* ignore */ }
    } else api("POST", "/api/window", { last: b }).catch(() => {});
  };
  setInterval(() => {
    if (S.gone) return;
    const now = read();
    if (same(now, seen)) send(now, false); else seen = now;
  }, 1500);
  window.addEventListener("pagehide", () => send(read(), true));
}

async function saveWindowPrefs(update) {
  let r;
  try { r = await api("POST", "/api/window", update); } catch (e) { return; }
  if (!r.ok) { toast(r.data.message || "窗口设置没有保存。"); return; }
  S.win = r.data.prefs;
  renderPrefs();
  toast("已保存，下次打开设置窗口时生效。");
}

function windowCard() {
  const w = S.win;
  if (!w) return el("div", { class: "card" }, el("div", { class: "pref" }, el("p", { class: "pref-desc" }, "正在读取窗口设置…读取失败时，窗口按默认方式（Chrome、居中 16:10、占屏幕 80%）打开。")));
  const seg = (key, text, label) => el("div", { class: "segmented", role: "group", "aria-label": label }, Object.keys(text).map(v =>
    el("button", { type: "button", "aria-pressed": String(String(w[key]) === v), onclick: () => { if (String(w[key]) !== v) saveWindowPrefs({ [key]: key === "scale" ? Number(v) : v }); } }, text[v])));
  const app = WIN_APP_BROWSERS.includes(w.browser);
  const centered = w.open_mode === "centered" || (w.open_mode === "remember" && !w.last);
  const browserHint = app ? "以独立的应用窗口打开；找不到所选浏览器时依次换用 Chrome、Edge。"
    : w.browser === "firefox" ? "Firefox 没有应用窗口模式，以普通窗口打开；网页不能移动或缩放普通窗口，所以下面的位置和大小不起作用。没装 Firefox 时换用 Chrome、Edge。"
    : "用系统默认浏览器打开普通窗口，下面的位置和大小不起作用。";
  const rows = [
    ["浏览器", seg("browser", WIN_BROWSER, "用哪个浏览器打开"), browserHint]
  ];
  if (app) rows.push(["打开方式", seg("open_mode", WIN_MODE, "窗口打开方式"), w.open_mode === "remember" ? (w.last ? "按上次关闭时的位置和大小打开。" : "还没有记录，先按居中打开。") : null]);
  if (app && centered) {
    rows.push(["比例", seg("aspect", WIN_ASPECT, "窗口比例")]);
    rows.push(["大小", seg("scale", WIN_SCALE, "窗口占屏幕的比例"), "占屏幕可用区域的比例。"]);
  }
  return el("div", { class: "card" },
    el("div", { class: "pref" }, fields(...rows),
      !app ? null : el("div", { class: "callout" },
        el("span", null, "想先看看效果，可以让这个窗口现在就按上面的设置摆放。"),
        el("button", { class: "btn small", type: "button", onclick: () => placeWindow(S.win) }, "现在摆放"))));
}

// Reorderable list. With opt.editable: names can be renamed in place
// (click the name), removed (at least one stays) and added. Blank and
// duplicate names are refused here; the config rules check them again.
function orderList(id, items, onChange, opt) {
  opt = opt || {};
  const ol = el("ol", { class: "order", "aria-label": "拖动排序" });
  const hint = el("div", { class: "hint", "aria-live": "polite" });
  const taken = (v, except) => items.some((x, n) => n !== except && x.trim().toLowerCase() === v.toLowerCase());
  const rename = (i, raw) => {
    const v = raw.trim();
    if (v === items[i]) return true;
    if (!v) { hint.textContent = "地区名不能为空。"; return false; }
    if (taken(v, i)) { hint.textContent = "「" + v + "」已经在列表里了。"; return false; }
    const next = items.slice(); next[i] = v; onChange(next);
    return true;
  };
  const editName = (i, span) => {
    const input = el("input", { class: "name-in", id: id + "-name-" + i, type: "text", maxlength: "20", value: items[i], "aria-label": "修改地区名 " + items[i] });
    let done = false;
    const finish = (commit) => {
      if (done) return;
      done = true;
      if (commit && !rename(i, input.value)) { done = false; input.focus(); return; }
      if (!commit || input.value.trim() === items[i]) input.replaceWith(span);
    };
    input.addEventListener("keydown", (e) => {
      if (e.key === "Enter") { e.preventDefault(); finish(true); }
      if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); hint.textContent = ""; finish(false); }
    });
    input.addEventListener("blur", () => finish(true));
    span.replaceWith(input);
    input.focus(); input.select();
  };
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
    const nameNode = opt.editable
      ? el("button", { class: "name name-btn", type: "button", id: id + "-rename-" + i, title: "点击改名", "aria-label": "修改地区名 " + name })
      : el("span", { class: "name" }, name);
    if (opt.editable) { nameNode.textContent = name; nameNode.addEventListener("click", () => editName(i, nameNode)); }
    const li = el("li", { draggable: "true" },
      el("span", { class: "rank" }, i + 1),
      el("span", { class: "grip", svg: ICON.grip, "aria-hidden": "true" }),
      nameNode,
      el("span", { class: "moves" },
        el("button", { class: "iconbtn", type: "button", id: id + "-up-" + i, title: "上移", "aria-label": name + " 上移", disabled: i === 0, svg: ICON.up, onclick: () => move(i, i - 1) }),
        el("button", { class: "iconbtn", type: "button", id: id + "-down-" + i, title: "下移", "aria-label": name + " 下移", disabled: i === items.length - 1, svg: ICON.down, onclick: () => move(i, i + 1) }),
        opt.editable ? el("button", { class: "iconbtn danger", type: "button", id: id + "-remove-" + i, title: items.length > 1 ? "删除" : "至少保留一个地区", "aria-label": "删除 " + name, disabled: items.length <= 1, svg: ICON.x, onclick: () => onChange(items.filter((_, n) => n !== i)) }) : null));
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
  if (!opt.editable) return ol;
  const add = el("input", { class: "text-in", id: id + "-add", type: "text", maxlength: "20", placeholder: opt.addPlaceholder || "添加，回车确认", "aria-label": opt.addPlaceholder || "添加" });
  add.addEventListener("keydown", (e) => {
    if (e.key !== "Enter") return;
    e.preventDefault();
    const v = add.value.trim();
    if (!v) return;
    if (taken(v, -1)) { hint.textContent = "「" + v + "」已经在列表里了。"; return; }
    onChange(items.concat([v]));
  });
  add.addEventListener("input", () => { hint.textContent = ""; });
  return el("div", null, ol, el("div", { class: "order-add" }, add), hint);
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
    if (!S.subjectModel.text.trim()) { S.uiErrors.subject = "标题文字不能为空。"; rerenderEditors(); return; }
    S.uiErrors.subject = "";
    writeSetting(def, buildSubject(S.subjectModel));
  };
  const seg = (options, key) => el("div", { class: "segmented", role: "group" }, options.map(o =>
    el("button", { type: "button", "aria-pressed": String(!custom && model[key] === o.value), id: "subject-" + key + "-" + o.value, onclick: () => apply({ [key]: o.value }) }, o.label)));
  const text = textField({ class: "text-in", id: "subject-text", maxlength: "30", value: custom ? "" : model.text, placeholder: custom ? "早间简报" : "" }, v => apply({ text: v }));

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

const LEVEL_RANK = D.RANK;
const LEVEL_WORD = D.WORD;

// config/ consistency (the save gate's input). The settings window is
// authoritative for config/, so this one can be "err".
function configLevel() {
  const h = S.health;
  if (!h) return null;
  if (h.error) return "unknown";
  return h.config.status === "error" ? "err" : h.config.status === "unknown" ? "unknown" : "ok";
}

function doctorLevel() {
  const d = S.doctor;
  if (!d || d.loading) return null;
  if (d.error) return "unknown";
  return d.view.overall;
}

function overallLevel() {
  if (S.loadError) return "err";
  const cfg = configLevel(), doc = doctorLevel();
  if (cfg === "err" || doc === "err") return "err";
  if (cfg === null || doc === null) return "loading";
  return LEVEL_RANK[doc] > LEVEL_RANK[cfg] ? doc : cfg;
}

function renderChip() {
  const c = $("#health-chip");
  const lv = overallLevel();
  c.dataset.state = lv;
  c.querySelector(".label").textContent = { loading: "正在检查…", ok: "运行状态正常", warn: "有项目需要注意", unknown: "部分状态无法确认", err: "需要处理" }[lv];
}

function checkItem(c) {
  return el("li", { class: c.lv },
    el("span", { class: "sdot" }),
    el("span", { class: "t" }, c.title, c.lv !== "ok" ? el("span", { class: "lv-tag " + c.lv }, c.word) : null),
    el("span", { class: "d" }, c.summary),
    c.lv !== "ok" && c.nextStep ? el("span", { class: "d next" }, el("strong", null, "下一步："), c.nextStep) : null,
    c.factLines.length || c.actionable ? el("div", { class: "check-foot" },
      c.factLines.length ? el("details", { class: "tech" }, el("summary", null, "技术细节"), el("pre", null, ["id: " + c.id, "status: " + c.status, "state: " + c.state].concat(c.factLines).join("\n"))) : el("span"),
      c.actionable ? el("button", { class: "btn small ghost", type: "button", onclick: () => openHandoff("让 Agent 排查：" + c.title,
        "这份请求包含这一项的检查结果、原因和建议的下一步。Agent 会先在普通终端复查，再和你确认处理方案。",
        () => H.doctorCheckRequest(handoffContext(), c)) }, "复制给 Agent") : null) : null);
}

function renderEng() {
  const p = $("#panel-eng");
  p.replaceChildren();
  const d = S.doctor;
  const v = doctorView();
  const lv = !d || d.loading ? "loading" : d.error || !v ? "unknown" : v.overall;
  const head = !d || d.loading
    ? { title: "正在检查这台电脑的运行环境…", text: "系统、PowerShell、本机运行配置、数据目录、配置一致性、邮件工具和可选能力，大约需要几秒。" }
    : d.error ? { title: "暂时无法完成环境检查", text: d.error + " 这不代表 Daily Brief 出了问题；可以重新检查，仍不行请让 Agent 协助。" }
    : d.view.headline;
  const hero = el("div", { class: "status-hero " + lv },
    el("div", { class: "big-dot", svg: lv === "ok" ? ICON.check : lv === "loading" ? ICON.dots : lv === "unknown" ? ICON.question : ICON.alert }),
    el("div", null, el("h3", null, head.title), el("p", null, head.text)));

  const groups = [];
  if (v) {
    groups.push(el("div", { class: "group-head" }, "运行必需", el("span", null, "决定 Daily Brief 能否在这台电脑上运行")));
    groups.push(el("ul", { class: "checks" }, v.required.map(checkItem)));
    groups.push(el("div", { class: "group-head" }, "可选能力", el("span", null, "缺少时只影响对应的功能，不代表 Daily Brief 坏了")));
    groups.push(el("ul", { class: "checks" }, v.optional.map(checkItem)));
    const found = v.agentTools.filter(t => t.state === "detected").map(t => t.label);
    groups.push(el("div", { class: "group-head" }, "已安装的 Agent 工具", el("span", null, "只是事实记录；Daily Brief 不依赖其中任何一个")));
    groups.push(el("p", { class: "facts-line" }, found.length ? found.join("、") : "没有检测到常见的 Agent 工具。"));
    const c = v.context;
    groups.push(el("p", { class: "facts-line small-print" },
      "检查于 " + (v.generatedAt ? new Date(v.generatedAt).toLocaleString("zh-CN") : "—") + " · 从设置窗口所在的进程检查（" + (c.packaged || "unknown") + (c.simulated ? "，模拟目录" : "") + "）。其他程序看到的情况可能不同，「无法确认」不等于故障。"));
  }

  const envCard = el("div", { class: "card" }, hero, groups,
    el("div", { class: "agent-note" },
      el("span", null, "这里只做检查，不会修改任何文件。"),
      el("span", null,
        el("button", { class: "btn small ghost", type: "button", onclick: () => refreshAll(), disabled: !d || d.loading }, "重新检查"), " ",
        el("button", { class: "btn small", type: "button", disabled: !v, onclick: () => openHandoff("让 Agent 检查运行环境", "包含所有不是「正常」的检查项。只有「异常」和必需项的「需要注意」需要处理。", () => H.doctorReportRequest(handoffContext(), v)) }, "复制完整诊断给 Agent"))));

  // How the brief is produced + this window's own files. Info only.
  const items = [];
  const info = (state, title, desc, word) => items.push(el("li", { class: state },
    el("span", { class: "sdot" }),
    el("span", { class: "t" }, title, word ? el("span", { class: "lv-tag " + state }, word) : null),
    el("span", { class: "d" }, desc)));
  const h = S.health, cfgLv = configLevel();
  if (cfgLv && cfgLv !== "ok") info(cfgLv, "配置一致性", cfgLv === "err" ? "发现 " + h.config.issues.length + " 个问题，保存和切换环境已暂停。详情见上方环境检查的「配置一致性」。" : "校验没能完成，暂时无法确认配置是否一致，因此保存和切换环境暂停。", LEVEL_WORD[cfgLv]);
  // Who runs the brief is decided by the scheduled tasks on the user's Agent
  // platform, which this window cannot see. The agent ids recorded in config
  // (main_controller / recovery.agent_id) do not route anything, so they are
  // not shown: only behavior the config really controls is described here.
  const br = S.orig[BRIEF] || {}, rt = S.orig[BRIEF] || {};
  info("info", "谁来运行", "每天由你在 Agent 平台上建立的定时任务运行（一次完整运行或四阶段，见「部署与 Agent」）。设置窗口看不到是哪个 Agent 或模型在运行；Daily Brief 也不依赖某个特定的 Agent。");
  if (!S.loadError && S.engine && br.writer_pipeline) {
    const E = S.engine;
    info("info", "写作方式", E.getPath(br, ["writer_pipeline", "mode"]) === "pipeline"
      ? "写作阶段按配置依次调用写作子 Agent，都失败时由运行这个阶段的 Agent 自己写。"
      : "写作阶段由运行它的 Agent 直接写成简报，不另外启动写作子 Agent。");
    const selfCheck = E.getPath(rt, ["self_check", "required"]) !== false;
    info("info", "发送门禁", "格式校验（validator）通过" + (selfCheck ? "、运行的 Agent 完成发送前自检" : "") + "，才会发送邮件。");
  }
  if (h && !h.error) {
    info("info", "保存与历史", "保存前先在副本上校验，写入失败会自动恢复到保存前的样子；不保留备份副本，以前的设置从 Git 历史找回。");
    if (h.git) info("info", "Git 记录", "这个窗口保存只改文件，不会自动提交到 Git。" + (h.git.changedFiles ? "现在 config/ 有 " + h.git.changedFiles + " 个文件改过但还没提交；需要同步到其他电脑或留存历史时，可以让 Agent 帮你提交。" : "现在 config/ 没有未提交的改动。"));
  }

  p.append(
    section("运行环境", "这台电脑能否运行 Daily Brief：正常 / 需要注意 / 无法确认 / 异常。", envCard),
    section("来源可用性", "新闻优先来源和天气固定来源能不能取到、是否在更新。每天采集前检查一次；失效的来源只是排到最后再试，不会跳过核实。", sourceHealthCard()),
    section("运行与保存", "简报由谁运行、按什么门禁发送，以及这个窗口保存设置的方式和 Git 状态。", el("div", { class: "card" }, el("ul", { class: "checks" }, items))));
}

// ---------------------------------------------------------------
// 工程状态 → 来源可用性 (/api/source-health, read-only; "立即检查" runs
// scripts/check-news-sources.ps1 -NoWrite and stores nothing)
// ---------------------------------------------------------------

const SRC_LV = { ok: "ok", attention: "warn", failed: "err", unconfirmed: "unknown" };
const SRC_WORD = { ok: "正常", attention: "需要注意", failed: "失效", unconfirmed: "无法确认" };

async function loadSourceHealth() {
  S.srcHealth = { loading: true };
  renderEng();
  let r;
  try { r = await api("GET", "/api/source-health"); } catch (e) { S.srcHealth = { error: "与设置服务的连接中断。" }; renderEng(); return; }
  S.srcHealth = r.ok ? r.data : { error: r.data.message || "读不到来源记录。" };
  renderEng();
}

async function checkSourcesNow() {
  S.srcCheck = { loading: true };
  renderEng();
  let r;
  try { r = await api("POST", "/api/source-health/check"); } catch (e) { S.srcCheck = { error: "与设置服务的连接中断。" }; renderEng(); return; }
  S.srcCheck = r.ok ? r.data : { error: r.data.message || "检查没有完成。" };
  renderEng();
}

function fmtTime(iso) {
  if (!iso) return "—";
  const day = /^(\d{4})-(\d{2})-(\d{2})$/.exec(String(iso));
  if (day) return Number(day[2]) + "/" + Number(day[3]);
  const d = new Date(iso);
  return isNaN(d) ? String(iso) : d.toLocaleString("zh-CN", { month: "numeric", day: "numeric", hour: "2-digit", minute: "2-digit" });
}

function sourceItem(name, state, detail, dataTime, checkedAt, extra) {
  const lv = SRC_LV[state] || "unknown";
  return el("li", { class: lv },
    el("span", { class: "sdot" }),
    el("span", { class: "t" }, name, el("span", { class: "lv-tag " + lv }, SRC_WORD[state] || "无法确认")),
    el("span", { class: "d" }, [detail || null, "最新内容 " + fmtTime(dataTime), "检查于 " + fmtTime(checkedAt), extra || null].filter(Boolean).join(" · ")));
}

function sourceHealthCard() {
  const h = S.srcHealth, c = S.srcCheck;
  const body = [];
  if (c && c.loading) body.push(el("p", { class: "facts-line" }, "正在检查新闻来源和天气来源，大约需要二三十秒…"));
  else if (c && c.error) body.push(el("p", { class: "facts-line warn-text" }, c.error));
  else if (c && c.sources) {
    for (const [kind, title] of [["news", "刚才的检查 · 新闻优先来源"], ["weather", "刚才的检查 · 天气固定来源"]]) {
      const list = c.sources.filter(s => (s.kind || "news") === kind);
      body.push(el("div", { class: "group-head" }, title, el("span", null, "只显示，不写入每天运行用的记录")));
      body.push(list.length ? el("ul", { class: "checks" }, list.map(s => sourceItem(s.name, s.state, s.detail, s.data_time, s.checked_at)))
        : el("p", { class: "facts-line" }, kind === "weather" ? "当前环境没有配置天气固定来源，天气按搜索词采集。" : "没有优先新闻来源。"));
    }
  }
  if (!h || h.loading) body.push(el("p", { class: "facts-line" }, "正在读取每天运行时记录的结果…"));
  else if (h.error) body.push(el("p", { class: "facts-line warn-text" }, h.error));
  else if (!h.available) body.push(el("p", { class: "facts-line" }, h.message));
  else {
    for (const [kind, title, sub] of [["news", "新闻优先来源", "每天采集前的检查结果"], ["weather", "天气固定来源", "天气脚本每天取数时的记录"]]) {
      const list = h.entries.filter(e => e.kind === kind);
      if (!list.length) continue;
      body.push(el("div", { class: "group-head" }, title, el("span", null, sub)));
      body.push(el("ul", { class: "checks" }, list.map(e => sourceItem(e.name, e.state, e.detail, e.data_time, e.checked_at,
        e.degraded_until && new Date(e.degraded_until) > new Date() ? "暂时排到最后，到 " + fmtTime(e.degraded_until) : null))));
    }
  }
  return el("div", { class: "card" }, body,
    el("div", { class: "agent-note" },
      el("span", null, "单次超时或被拒绝（403）只算「无法确认」；连续两次失败才算「失效」。"),
      el("span", null, el("button", { class: "btn small", type: "button", id: "src-check-now", disabled: !!(c && c.loading), onclick: checkSourcesNow }, "立即检查"))));
}
// ---------------------------------------------------------------
// Render: 部署与 Agent
// ---------------------------------------------------------------

function openDeploy(modeId) {
  let mode = modeId || "staged";
  const seg = el("div", { class: "segmented", role: "group", "aria-label": "运行方式" });
  let refresh = () => {};
  const paint = () => {
    seg.replaceChildren(...["full", "staged"].map(m => el("button", { type: "button", "aria-pressed": String(mode === m), id: "deploy-mode-" + m, onclick: () => { mode = m; paint(); refresh(); } }, H.MODES[m].name)));
  };
  paint();
  refresh = openHandoff("让 Agent 把 Daily Brief 部署到这台电脑",
    "Agent 会先运行环境检查、初始化本机运行配置，再按你选的方式在它的平台上建立每日任务；建任务前会先列给你确认。",
    () => H.deployRequest(handoffContext(), mode), el("div", { class: "dialog-field" }, el("span", null, "运行方式"), seg));
}

function openScheduleSync(before) {
  openHandoff("同步定时任务",
    "配置里的运行时间和回顾的触发方式不会自动改动你平台上的定时任务。这份请求让 Agent 找到 Daily Brief 的任务，按新的时刻调整；设为「提醒我」的回顾改成只发提醒的任务（改之前会先列给你确认）。",
    () => H.scheduleSyncRequest(handoffContext(), before));
}

function openAdaptation() {
  openHandoff("让 Agent 适配到这台电脑的系统",
    "Windows + PowerShell 7 是目前唯一经过真机验证的平台。其他系统上，Agent 会检测环境，只适配启动器、浏览器、通知、定时任务等外围部分，不改变 Daily Brief 的配置和流程，最后说明哪些能力还没验证。",
    () => H.adaptationRequest(handoffContext()));
}

function renderDeploy() {
  const p = $("#panel-deploy");
  if (!p) return;
  p.replaceChildren();
  if (S.loadError || !S.engine || !S.orig[BRIEF]) return;
  const sch = S.orig[BRIEF].schedule || {};
  const tz = S.orig[BRIEF].timezone || "";
  const v = doctorView();
  const platform = v ? (v.platformFacts || {}).platform : "";

  const modeCard = (id, tag, lines, extra) => el("div", { class: "mode-card" },
    el("div", { class: "mode-head" }, el("h3", null, H.MODES[id].name), el("span", { class: "scope" }, tag)),
    el("ul", { class: "mode-points" }, lines.map(l => el("li", null, l))),
    extra || null,
    el("div", { class: "mode-foot" }, el("button", { class: "btn small", type: "button", onclick: () => openDeploy(id) }, "复制部署请求…")));

  const stageList = el("ol", { class: "stage-list" }, H.STAGES.map(st => el("li", null, el("span", { class: "stage-time" }, sch[st.key] || "—"), el("span", null, st.name))));
  const modes = el("div", { class: "modes" },
    modeCard("full", "强 Agent / 强模型", [
      "一个任务在 " + (sch.collector || "—") + " 完成采集、写作、检查和发送。",
      "Agent 自己理解 Core 契约（prompt/full-run.md），不必拆成四段。",
      "建议保留 " + (sch.recovery || "—") + " 的兜底检查：它只运行脚本，不需要强模型。"
    ]),
    modeCard("staged", "低成本模型 / 自动化", [
      "Collector 与 Writer/Sender 是必需阶段；Supervisor 与 Recovery 是建议保留的可选兜底。",
      "每段只做一件事，便宜的模型也能稳定完成；前一段失败时后一段接手。",
      "目前 Windows 参考部署使用这种方式。"
    ], stageList));

  const row = (title, desc, label, onclick, badge, disabled) => el("li", null,
    el("div", null, el("div", { class: "t" }, title, badge ? el("span", { class: "lv-tag warn" }, badge) : null), el("div", { class: "d" }, desc)),
    el("button", { class: "btn small", type: "button", onclick, disabled: !!disabled }, label));
  const doctorBusy = !S.doctor || S.doctor.loading;
  const handoffs = el("ul", { class: "handoff-list" },
    row("初次部署到这台电脑", "选择运行方式，让 Agent 初始化本机运行配置并建立每日任务。", "生成请求…", () => openDeploy("staged")),
    row("调整复杂设置", "复杂天气地点和来源、工程参数等调整。", "生成请求…", openAgentRequest),
    row("排查环境问题", doctorBusy ? "正在检查运行环境…" : v ? v.headline.title + "。把诊断交给 Agent 处理。" : "环境检查没有完成，也可以让 Agent 直接检查。", "生成请求…",
      () => openHandoff("让 Agent 检查运行环境", null, () => H.doctorReportRequest(handoffContext(), v || {})), null, doctorBusy),
    row("同步定时任务", "改了运行时间（" + tz + "）或换了运行方式后，让 Agent 调整它平台上的任务。", "生成请求…", () => openScheduleSync(S.scheduleBefore), S.scheduleBefore ? "刚改过" : null),
    row("适配到其他系统", "macOS、Linux 或其他尚未验证的环境：只适配外围部分，并说明哪些能力还没验证。", "生成请求…", openAdaptation, platform && platform !== "windows" ? "这台电脑可能需要" : null));

  p.append(
    section("运行方式", "两种方式共用同一份配置、同样的检查和发送门禁，只是由谁、分几次执行不同。可以随时换，不需要改配置。", modes),
    section("让 Agent 帮我…", "生成一份带上当前情况的请求，复制到你自己正在使用的 Agent 对话里。设置窗口不会联系任何 Agent。", el("div", { class: "card" }, handoffs)));
}

// ---------------------------------------------------------------
// Dialog flows
// ---------------------------------------------------------------

function openDialog(...nodes) {
  $("#dialog-body").replaceChildren(...nodes.filter(n => n != null && n !== false));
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
  const schedule = defs.some(d => d.schedule);
  openDialog(
    el("h2", null, "保存这些修改？"),
    el("ul", { class: "changes" }, defs.map(d => el("li", null,
      el("div", { class: "what" }, d.label),
      d.diff ? el("div", { class: "to" }, d.diff(readSetting(d, "orig"), readSetting(d, "draft"))) : [
        el("div", { class: "from" }, d.fmt(readSetting(d, "orig"))),
        el("div", { class: "to" }, d.fmt(readSetting(d, "draft")))]))),
    schedule ? el("p", { class: "callout warn" }, "运行时间和触发方式只改配置；你平台上的定时任务需要另外同步，保存后会提供同步请求。") : null,
    ...movedLocations(S.engine.getPath(S.orig[BRIEF], ["weather", "locations"]), S.engine.getPath(S.draft[BRIEF], ["weather", "locations"])).map(m =>
      el("div", { class: "callout warn", id: "moved-" + domId(m.name) },
        el("span", null, "「" + m.name + "」的经纬度移动了约 " + m.km + " km。下面这些来源按原来的位置设置，可能也要换掉或清除："),
        el("ul", null, m.sources.map(s => el("li", null, s))),
        el("span", null, "可以先取消，回去改好来源再保存；不改也能保存。"))),
    el("p", { class: "small-print" },
      "会写入 " + plan.length + " 个配置文件：当前使用的配置" + (snapshots ? "，以及" + (everyEnv ? "各环境" : "当前环境") + "的快照（" + snapshots + " 个），切换环境后设置不会丢失" : "") + "。保存前会先校验，失败会自动恢复（不保留备份）。下一次运行就会按新设置执行。"),
    actions(
      el("button", { class: "btn ghost", type: "button", onclick: closeDialog }, "取消"),
      el("button", { class: "btn primary", type: "button", onclick: () => doSave(plan, schedule, defs.some(d => d.id.endsWith(".trigger"))) }, "保存")));
}

async function doSave(plan, scheduleChanged, triggerChanged) {
  S.busy = true; updateSavebar();
  busyDialog("正在校验并保存…");
  const before = { daily: Object.assign({}, S.orig[BRIEF].schedule || {}), recap: S.engine.clone(S.orig[BRIEF].recap || {}) };
  const writes = {};
  for (const p of plan) writes[p.rel] = p.newText;
  let r;
  try { r = await api("POST", "/api/save", { base: baseShas(), writes }); }
  catch (e) { S.busy = false; return; }
  S.busy = false;
  if (r.ok) {
    closeDialog();
    await loadState();
    toast("已保存");
    if (scheduleChanged) {
      S.scheduleBefore = before;
      renderDeploy();
      openHandoff(triggerChanged ? "定期回顾设置已保存" : "运行时间已保存",
        triggerChanged
          ? "配置已经按新的触发方式和时间生效。你平台上的定时任务不会自动改动：复制下面的请求给你的 Agent，让它把「自动运行」的回顾设成到点运行，把「提醒我」的回顾改成到点只发提醒的任务。"
          : "配置、设置窗口的保护时段和各阶段的说明已经按新时间生效。你平台上的定时任务不会自动改动：复制下面的请求给你的 Agent，让它把任务改到新的时刻。",
        () => H.scheduleSyncRequest(handoffContext(), before), null, "同步请求已复制，粘贴到你的 Agent 对话里即可");
    }
    refreshAll();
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
        S.uiErrors = {}; S.editorText = {};
        closeDialog(); renderDaily(); renderPrefs(); renderRecap(); updateSavebar(); toast("已放弃修改");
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
    el("p", null, "之后的简报会使用 " + (target.areas.join("、") || target.name) + " 的天气，日期和每天的运行时间按 " + target.timezone + " 计算。"),
    el("p", { class: "small-print" }, "只替换当前使用的配置；" + (cur ? "「" + cur.name + "」" : "原环境") + "和其他环境的设置都会保留，随时可以切回来。切换失败会自动恢复。如果你平台上的定时任务按固定时区设置，切换时区后可能需要同步（见「部署与 Agent」）。"),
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
    refreshAll();
    return;
  }
  errorDialog("没有切换", r.data.message || "切换失败。", r.data.issues);
}

// ---------------------------------------------------------------
// Environments: create (copy of the current one, or blank) and delete.
// The new snapshot is built from the active snapshot's text with the same
// minimal text edits as a save (engine.applyEdit), so its formatting and every
// shared setting stay identical; the server validates, writes and undoes on
// failure (settings-server.ps1 Invoke-ProfileChange).
// ---------------------------------------------------------------

function needsCleanDraft() {
  if (!changedDefs().length) return false;
  openDialog(el("h2", null, "先处理没保存的修改"), el("p", null, "你有修改还没保存。请先保存或放弃，再新建或删除环境。"),
    actions(el("button", { class: "btn primary", type: "button", onclick: closeDialog }, "知道了")));
  return true;
}

function suggestId(name) {
  const base = String(name || "").toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "");
  return base || "env-" + (S.profiles.length + 1);
}

function buildProfileText(id, name, blank) {
  const E = S.engine;
  const src = S.ws.files[BRIEF].snapshots[S.activeId];
  let text = src.text;
  text = E.applyEdit(text, ["profile", "id"], id);
  text = E.applyEdit(text, ["profile", "display_name"], name);
  if (blank) {
    text = E.applyEdit(text, ["timezone"], blank.timezone);
    text = E.applyEdit(text, ["validator_timezone_id"], blank.windows);
    text = E.applyEdit(text, ["weather", "locations"], [{
      id: "place-1", role: "self", location: blank.location, display_area: blank.area, nearby_reference: [],
      search_queries: [blank.location + " 天气预报", blank.location + " 天气预警"]
    }]);
  }
  return text;
}

function onNewProfile() {
  if (actionsBlocked() || needsCleanDraft()) return;
  const zones = (typeof Intl.supportedValuesOf === "function") ? Intl.supportedValuesOf("timeZone") : [];
  const name = el("input", { class: "field-in", id: "new-env-name", "aria-label": "环境名称", placeholder: "如 日本·东京" });
  const id = el("input", { class: "field-in", id: "new-env-id", "aria-label": "环境 ID", placeholder: "如 japan-tokyo" });
  let idTouched = false;
  id.addEventListener("input", () => { idTouched = true; });
  name.addEventListener("input", () => { if (!idTouched) id.value = suggestId(name.value); });
  const mode = el("div", { class: "segmented", role: "group", "aria-label": "新环境从哪里开始" });
  let blank = false;
  const tz = el("input", { class: "field-in", id: "new-env-tz", list: "new-tz-list", "aria-label": "时区", placeholder: "如 Asia/Tokyo" });
  const loc = el("input", { class: "field-in", id: "new-env-loc", "aria-label": "地点", placeholder: "如 东京都新宿区" });
  const area = el("input", { class: "field-in", id: "new-env-area", "aria-label": "显示名称", placeholder: "如 东京·新宿" });
  const blankFields = el("div", { hidden: true }, fields(["时区", el("span", null, tz, el("datalist", { id: "new-tz-list" }, zones.map(z => el("option", { value: z }))))], ["地点", loc], ["显示名称", area]),
    el("p", { class: "hint" }, "新环境沿用所有通用设置（新闻、深度阅读、邮件、运行时间等），只有时区和天气地点从头填写；天气来源可以之后在偏好设置里添加。"));
  const copyHint = el("p", { class: "hint" }, "复制当前环境的时区和天气地点（含来源与搜索词），之后再改。");
  const pick = b => { blank = b; for (const btn of mode.children) btn.setAttribute("aria-pressed", String(btn.dataset.v === String(b))); blankFields.hidden = !b; copyHint.hidden = b; };
  mode.append(el("button", { type: "button", "data-v": "false", onclick: () => pick(false) }, "复制当前环境"), el("button", { type: "button", "data-v": "true", onclick: () => pick(true) }, "从空白开始"));
  pick(false);
  const err = el("div", { class: "pref-error", hidden: true });
  const fail = m => { err.textContent = m; err.hidden = false; };
  openDialog(el("h2", null, "新建环境"),
    fields(["名称", name], ["ID", id, "小写字母、数字和连字符，创建后不能改"], ["开始方式", mode]),
    copyHint, blankFields, err,
    actions(el("button", { class: "btn ghost", type: "button", onclick: closeDialog }, "取消"),
      el("button", { class: "btn primary", type: "button", id: "new-env-create", onclick: async () => {
        const n = name.value.trim(), i = id.value.trim();
        if (!n) return fail("请填写环境名称。");
        if (!/^[a-z0-9][a-z0-9-]*$/.test(i)) return fail("ID 只能用小写字母、数字和连字符，并以字母或数字开头。");
        if ((S.dirs || []).includes(i)) return fail("已经有 ID 为 " + i + " 的环境。");
        let b = null;
        if (blank) {
          if (!tz.value.trim() || !loc.value.trim() || !area.value.trim()) return fail("请填写时区、地点和显示名称。");
          const r = await api("POST", "/api/timezone", { iana: tz.value.trim() });
          if (!r.ok) return fail(r.data.message || "不认识这个时区。");
          b = { timezone: r.data.iana, windows: r.data.windows, location: loc.value.trim(), area: area.value.trim() };
        }
        let text;
        try { text = buildProfileText(i, n, b); } catch (e) { return fail(e.message); }
        await doProfileChange("create", { id: i, files: { [BRIEF]: text } }, "正在创建「" + n + "」…", "已创建「" + n + "」，需要时在环境卡片上切换过去");
      } }, "创建")));
  setTimeout(() => name.focus(), 0);
}

function onDeleteProfile(pr) {
  if (actionsBlocked() || needsCleanDraft()) return;
  openDialog(el("h2", null, "删除「" + pr.name + "」？"),
    el("p", null, "这个环境的配置（时区 " + (pr.timezone || "—") + "、天气 " + (pr.areas.join("、") || "—") + "）会从 config/profiles/" + pr.id + "/ 删除。正在使用的环境不受影响。"),
    el("p", { class: "small-print" }, "不保留备份；需要找回时可以从 Git 历史恢复。"),
    actions(el("button", { class: "btn ghost", type: "button", onclick: closeDialog }, "取消"),
      el("button", { class: "btn danger", type: "button", id: "env-delete-confirm", onclick: () => doProfileChange("delete", { id: pr.id }, "正在删除「" + pr.name + "」…", "已删除「" + pr.name + "」") }, "删除")));
}

async function doProfileChange(op, body, busyText, doneText) {
  S.busy = true;
  busyDialog(busyText);
  let r;
  try { r = await api("POST", "/api/profile/" + op, Object.assign({ base: baseShas(), dirs: S.dirs || [] }, body)); }
  catch (e) { S.busy = false; return; }
  S.busy = false;
  if (r.ok) { closeDialog(); await loadState(); toast(doneText); refreshAll(); return; }
  const reload = r.data.code === "changed"
    ? el("button", { class: "btn", type: "button", onclick: async () => { closeDialog(); await loadState(); refreshHealth(); } }, "重新载入")
    : null;
  errorDialog(op === "create" ? "没有创建" : "没有删除", r.data.message || "操作失败。", r.data.issues, reload);
}
// ---------------------------------------------------------------
// Tabs, lifecycle
// ---------------------------------------------------------------

function selectTab(name, focus) {
  S.tab = name;
  for (const t of TABS) {
    const btn = $("#tab-" + t);
    btn.setAttribute("aria-selected", String(t === name));
    btn.tabIndex = t === name ? 0 : -1;
    $("#panel-" + t).hidden = t !== name;
    if (t === name && focus) btn.focus();
  }
  placeInk();
  try { sessionStorage.setItem("daily-brief-settings-tab", name); } catch (e) { /* ignore */ }
}
function placeInk() { $(".tabs").dataset.index = String(TABS.indexOf(S.tab)); }

async function main() {
  initToken();
  for (const t of TABS) $("#tab-" + t).addEventListener("click", () => selectTab(t));
  $(".tabs").addEventListener("keydown", (e) => {
    const i = TABS.indexOf(S.tab);
    if (e.key === "ArrowRight") selectTab(TABS[(i + 1) % TABS.length], true);
    if (e.key === "ArrowLeft") selectTab(TABS[(i + TABS.length - 1) % TABS.length], true);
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
  selectTab(TABS.includes(saved) ? saved : "daily");

  if (!S.token) { serverGone(); return; }
  loadWindowPrefs().catch(() => {});
  for (const id of ["panel-daily", "panel-prefs", "panel-deploy"]) $("#" + id).replaceChildren(el("div", { class: "skeleton" }));
  try {
    const rules = await (await fetch("config-rules.json", { cache: "no-store" })).json();
    S.engine = window.createConfigEngine(rules);
    await loadState();
  } catch (e) {
    if (!S.gone) { S.loadError = S.loadError || e.message; renderAll(); }
  }
  refreshAll().catch(() => {});
  loadSourceHealth().catch(() => {});
  setInterval(() => { if (!S.gone) api("POST", "/api/ping").catch(() => {}); }, 15000);
}

main();

})();
