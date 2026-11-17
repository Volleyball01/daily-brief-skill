// Issue #37 Phase C — settings window product layer (run by
// tests/test-settings-ui.ps1 through Node). Prints PASS lines; exits 1 on the
// first failure.
//
//   node settings-ui.test.js <workspace>
//
// <workspace> is a scratch copy of config/. The test applies the edits the
// settings window makes for its new controls (through engine.setPreference +
// planWrites, exactly like app.js) and writes the planned files there, so the
// PowerShell side can validate them with validate-config.ps1 and run the real
// scripts against them (UI change -> config -> behavior).
"use strict";
const fs = require("fs");
const path = require("path");

const repo = path.resolve(__dirname, "..");
const ws = process.argv[2];
const { createConfigEngine } = require(path.join(repo, "scripts/settings/engine.js"));
const DT = require(path.join(repo, "scripts/settings/doctor-view.js"));
const H = require(path.join(repo, "scripts/settings/handoff.js"));
const rules = JSON.parse(fs.readFileSync(path.join(repo, "scripts/settings/config-rules.json"), "utf8"));
const E = createConfigEngine(rules);

const BRIEF = "daily-brief.config.json", RUNTIME = "daily-brief.config.json";
function assert(cond, msg) { if (!cond) { console.log("FAIL: " + msg); process.exit(1); } }
function pass(msg) { console.log("PASS: " + msg); }
function read(rel) {
  // Keep the implicit-default fixture independent of whether the real config
  // has been migrated. Only the scratch workspace is written by this test.
  const text = fs.readFileSync(path.join(ws, rel), "utf8").replace(/^[ \t]*"trigger": "scheduled",\r?\n/gm, "");
  return { text, value: E.parseJsonStrict(text, rel) };
}

// ---------------------------------------------------------------------
// 1. Only registered, window-editable preferences get a control.
// ---------------------------------------------------------------------
{
  const appSrc = fs.readFileSync(path.join(repo, "scripts/settings/app.js"), "utf8");
  const used = [...appSrc.matchAll(/pref\("([a-z_.]+)"/g)].map(m => m[1]).sort();
  const offered = E.windowPreferenceIds().slice().sort();
  assert(used.length && JSON.stringify(used) === JSON.stringify(offered),
    "app.js controls must be exactly the window-editable preferences.\n  app.js:   " + used.join(", ") + "\n  registry: " + offered.join(", "));
  for (const item of rules.preferences.items) {
    if (item.user_facing === false) assert(E.windowPreference(item.id) === null, "run parameter " + item.id + " must not be offered");
    if (item.window === false) assert(E.windowPreference(item.id) === null && !used.includes(item.id), item.id + " is window=false and must not get a control");
  }
  assert(E.windowPreference("throttle.enabled") === null && E.windowPreference("weather.require_warning_check") === null, "unregistered paths are never settings");
  let threw = false;
  try { E.setPreference({}, "news.query_limit", 1); } catch (e) { threw = true; }
  assert(threw, "setPreference must refuse a run parameter");
  assert(!/raw json|JSON 编辑|textarea class="json/i.test(appSrc), "no raw JSON editing mode");
  // Which Agent runs the brief is decided by the user's platform tasks; the
  // agent ids recorded in config route nothing and must not be presented as fact.
  assert(!/main_controller|agent_name|"recovery", "agent_id"|recovery\.agent_id\b(?! do not)/.test(appSrc.replace(/^\s*\/\/.*$/gm, "")), "app.js must not show the agent ids recorded in config as who runs the brief");
  pass("controls = registered window-editable preferences (" + used.length + "); run parameters and window=false items not offered");
}

// ---------------------------------------------------------------------
// 2. Edits the new controls make: every copy changes, links follow, plan valid.
// ---------------------------------------------------------------------
const wsModel = { files: {} };
const profiles = fs.readdirSync(path.join(ws, "profiles"), { withFileTypes: true }).filter(d => d.isDirectory() && !d.name.startsWith(".")).map(d => d.name).sort();
for (const name of [BRIEF]) {
  wsModel.files[name] = { canonical: read(name), snapshots: {} };
  for (const id of profiles) wsModel.files[name].snapshots[id] = read("profiles/" + id + "/" + name);
}
const orig = { [BRIEF]: wsModel.files[BRIEF].canonical.value, [RUNTIME]: wsModel.files[RUNTIME].canonical.value };
const draft = { [BRIEF]: E.clone(orig[BRIEF]), [RUNTIME]: E.clone(orig[RUNTIME]) };
const setPref = (id, v) => { for (const f of E.windowPreference(id).files) E.setPreference(draft[f], id, v); };
const plan = () => E.planWrites(wsModel, Object.fromEntries([BRIEF].map(f => [f, E.diffValues(orig[f], draft[f])])));
// Execute the actual supplement control's last-row deletion handler. No DOM
// implementation is needed for this control contract; its generated nodes
// retain the same attributes and event handlers as the real browser.
{
  const vm = require("vm");
  const app = fs.readFileSync(path.join(repo, "scripts/settings/app.js"), "utf8");
  const start = app.indexOf("function searchBlock("), end = app.indexOf("function topicBlock(");
  assert(start > 0 && end > start, "app.js must define searchBlock before topicBlock");
  const control = app.slice(start, end);
  const id = "news.supplement_queries.queries";
  setPref(id, [E.clone(orig[BRIEF].news.supplement_queries.queries[0])]);
  const defs = Object.fromEntries([id, ...["ja", "zh", "en"].map(lang => "news.discovery_queries." + lang)].map(id => [id, { id }]));
  const node = (tag, attrs, ...kids) => ({ tag, attrs: attrs || {}, kids });
  const sandbox = {
    S: { engine: E, editorText: {} }, el: node, ICON: {}, ISSUE_TEXT: {},
    prefBlock: (...kids) => node("block", {}, ...kids), scopeAll: () => null,
    isChanged: () => false,
    draftIssues: () => E.validateConfig(draft[BRIEF], BRIEF).filter(i => i.severity === "error"),
    readSetting: def => E.getPath(draft[BRIEF], def.id.split(".")),
    writeSetting: (def, value) => setPref(def.id, value)
  };
  // Each render gets a fresh context (the slice declares consts); S is shared.
  const render = () => { const ctx = Object.assign({}, sandbox, { defs }); vm.runInNewContext(control + "\nthis.card = searchBlock(defs);", ctx); return ctx.card; };
  const card = render();
  const nodes = [];
  const visit = n => { if (Array.isArray(n)) n.forEach(visit); else if (n && typeof n === "object") { nodes.push(n); (n.kids || []).forEach(visit); } };
  visit(card);
  const removes = nodes.filter(n => n.tag === "button" && /^删除补充查询 /.test(n.attrs["aria-label"] || ""));
  assert(removes.length === 1, "one delete button per supplement query (got " + removes.length + ")");
  const remove = removes[0];
  assert(remove && !remove.attrs.disabled, "the final supplement query must be deletable");
  // Discovery lists keep their last query: the delete button of a single row is disabled.
  for (const lang of ["ja", "zh", "en"]) {
    const rows = nodes.filter(n => n.tag === "button" && (n.attrs.id || "").startsWith("q-news-" + lang + "-") && (n.attrs.id || "").endsWith("-remove"));
    assert(rows.length === orig[BRIEF].news.discovery_queries[lang].length, lang + " discovery renders one row per query");
    assert(rows.every(b => !b.attrs.disabled) === (rows.length > 1), lang + " discovery delete is enabled only while more than one query remains");
  }
  remove.attrs.onclick();
  assert(draft[BRIEF].news.supplement_queries.queries.length === 0, "last-row handler must produce []");
  const writes = plan();
  assert(writes.length === profiles.length + 1, "empty supplements must propagate to every Profile");
  for (const w of writes) {
    const cfg = JSON.parse(w.newText);
    assert(Array.isArray(cfg.news.supplement_queries.queries) && cfg.news.supplement_queries.queries.length === 0, "save plan must retain []");
    assert(!E.validateConfig(cfg, BRIEF).some(x => x.severity === "error"), "frontend must allow saving []");
  }
  // With [] the supplement editor offers an add action and no rows.
  sandbox.S.editorText = {};
  const emptyCard = render();
  const after = []; const visit2 = n => { if (Array.isArray(n)) n.forEach(visit2); else if (n && typeof n === "object") { after.push(n); (n.kids || []).forEach(visit2); } };
  visit2(emptyCard);
  assert(!after.some(n => /^删除补充查询 /.test((n.attrs || {})["aria-label"] || "")) && after.some(n => n.attrs && n.attrs.id === "supplement-add"), "empty supplements render no rows and keep the add action");
  // A discovery list down to one query: its delete button is disabled.
  const ja = orig[BRIEF].news.discovery_queries.ja;
  setPref("news.discovery_queries.ja", [ja[0]]);
  const oneCard = render();
  const one = []; const visit3 = n => { if (Array.isArray(n)) n.forEach(visit3); else if (n && typeof n === "object") { one.push(n); (n.kids || []).forEach(visit3); } };
  visit3(oneCard);
  const lone = one.find(n => n.attrs && n.attrs.id === "q-news-ja-0-remove");
  assert(lone && lone.attrs.disabled === true && !one.some(n => n.attrs && n.attrs.id === "q-news-ja-1-remove"), "the last discovery query cannot be deleted");
  setPref("news.discovery_queries.ja", E.clone(ja));
  pass("actual last-supplement deletion handler: enabled, [] draft, valid shared save plan; discovery keeps its last query");
}
// Topic rename identity: drive the real topicBlock handlers (name input,
// delete dialog, move, priority actions) with S.editorText carried across
// re-renders exactly as in the browser.
{
  const vm = require("vm");
  const app = fs.readFileSync(path.join(repo, "scripts/settings/app.js"), "utf8");
  const start = app.indexOf("function searchBlock("), end = app.indexOf("function renderRecap(");
  assert(start > 0 && end > start, "app.js must define the search / topic controls before renderRecap");
  const code = app.slice(start, end);
  const td = "deep_reading.topic_queries", pd = "deep_reading.selection_priority", fd = "deep_reading.discovery_queries";
  const saved = { topics: E.clone(draft[BRIEF].deep_reading.topic_queries), priority: E.clone(draft[BRIEF].deep_reading.selection_priority) };
  const node = (tag, attrs, ...kids) => ({ tag, attrs: attrs || {}, kids, append(...k) { this.kids.push(...k); }, addEventListener() {} });
  let dialog = null, card = null;
  const S = { engine: E, editorText: {}, open: {}, draft };
  const ctxBase = {
    S, el: node, ICON: {}, ISSUE_TEXT: {}, BRIEF,
    prefBlock: (...kids) => node("block", {}, ...kids), scopeAll: () => null, isChanged: () => false,
    orderList: (id, items, onChange) => node("order", { id, items, onChange }),
    draftIssues: () => E.validateConfig(draft[BRIEF], BRIEF).filter(i => i.severity === "error"),
    readSetting: (def, which) => E.getPath((which === "orig" ? orig : draft)[BRIEF], def.id.split(".")),
    writeSetting: (def, value) => { setPref(def.id, value); render(); },
    rerenderEditors: () => render(),
    openDialog: (...kids) => { dialog = kids; }, closeDialog: () => {}, actions: (...kids) => node("actions", {}, ...kids)
  };
  const defs = Object.fromEntries([td, pd, fd].map(id => [id, { id }]));
  function render() { const ctx = Object.assign({}, ctxBase, { defs }); vm.runInNewContext(code + "\nthis.card = topicBlock(defs);", ctx); card = ctx.card; }
  const all = (root) => { const out = []; const v = n => { if (Array.isArray(n)) n.forEach(v); else if (n && typeof n === "object") { out.push(n); (n.kids || []).forEach(v); } }; v(root); return out; };
  const byId = (id) => { const n = all(card).find(x => x.attrs && x.attrs.id === id); assert(n, "rendered control #" + id + " not found"); return n; };
  const type = (i, text) => { const input = byId("topic-name-" + i); input.value = text; input.attrs.oninput({}); };
  const click = (id) => byId(id).attrs.onclick({});
  const topics = () => draft[BRIEF].deep_reading.topic_queries.map(t => t.topic);
  const prio = () => draft[BRIEF].deep_reading.selection_priority.slice();
  const errors = () => ctxBase.draftIssues().map(i => i.rule);
  const reset = (names, priority) => {
    S.editorText = {}; S.open = {}; ctxBase.S = S;
    setPref(td, names.map(n => ({ topic: n, queries: ["q " + n] })));
    setPref(pd, priority);
    render();
  };
  const same = (a, b, msg) => assert(JSON.stringify(a) === JSON.stringify(b), msg + ": expected " + JSON.stringify(b) + ", got " + JSON.stringify(a));

  // 1. A / B, priority A / B: A -> B (temporary duplicate) -> B2.
  reset(["A", "B"], ["A", "B"]);
  type(0, "B");
  assert(errors().includes("deep-topic-unique"), "a temporary duplicate name is reported as invalid");
  same(prio(), ["B", "B"], "while duplicated, only topic 0's own entry follows");
  type(0, "B2");
  same(topics(), ["B2", "B"], "topics after A -> B -> B2");
  same(prio(), ["B2", "B"], "priority recovers to the unique new name");
  same(errors(), [], "config validation passes after A -> B -> B2");

  // 2. Reverse direction: edit B -> A -> A2.
  reset(["A", "B"], ["A", "B"]);
  type(1, "A"); type(1, "A2");
  same(prio(), ["A", "A2"], "reverse rename keeps A's entry and follows B -> A2");
  same(errors(), [], "reverse rename validates");

  // 3. Three topics, priority order differs from the library: C -> A -> A3.
  reset(["A", "B", "C"], ["C", "A", "B"]);
  type(2, "A");
  same(prio(), ["A", "A", "B"], "C's entry (slot 0) follows; A's own entry untouched");
  type(2, "A3");
  same(topics(), ["A", "B", "A3"], "three-topic rename topics");
  same(prio(), ["A3", "A", "B"], "three-topic rename priority");
  same(errors(), [], "three-topic rename validates");

  // 4. Delete while duplicated removes this topic's entry, not the other topic's.
  reset(["A", "B"], ["A", "B"]);
  type(0, "B");
  click("topic-remove-0");
  const confirm = all(dialog).find(n => n.tag === "button" && n.kids.includes("删除主题"));
  confirm.attrs.onclick({});
  same(topics(), ["B"], "delete of the duplicated topic");
  same(prio(), ["B"], "the surviving topic keeps its priority entry");
  same(errors(), [], "delete while duplicated validates");

  // 5. No stale rename state after reorder: the slot moves with the topic.
  reset(["A", "B"], ["A", "B"]);
  type(0, "A1");
  click("topic-down-0");
  same(topics(), ["B", "A1"], "reorder after rename");
  assert(!Object.keys(S.editorText).some(k => k.startsWith("topic-slot-")), "reorder clears pinned rename slots");
  type(1, "A9");
  same(prio(), ["A9", "B"], "rename after reorder rewrites the moved topic's own entry");
  same(errors(), [], "rename after reorder validates");

  // 6. No stale rename state after priority actions.
  reset(["A", "B"], ["A", "B"]);
  type(1, "Bx");
  click("topic-priority-clear");
  same(prio(), [], "priority cleared");
  type(1, "By");
  same(prio(), [], "a cleared priority stays empty while renaming (no stale slot)");
  click("topic-priority-custom");
  same(prio(), ["A", "By"], "custom order starts from the library");
  byId("topic-priority").attrs.onChange(["By", "A"]);
  type(1, "Bz");
  same(prio(), ["Bz", "A"], "after a priority reorder the rename follows the entry's new position");
  same(errors(), [], "priority actions + rename validate");

  // 7. Zero Topic Library still renders and validates.
  reset([], []);
  assert(all(card).some(n => n.attrs && n.attrs.id === "topic-add") && errors().length === 0, "zero Topic Library renders the add action and validates");

  setPref(td, saved.topics); setPref(pd, saved.priority);
  pass("topic rename identity: A->B->B2, reverse, three topics, delete while duplicated, reorder / priority actions leave no stale state, zero library");
}
{
  const n = orig[RUNTIME].news, dr = orig[RUNTIME].deep_reading, t = n.timeliness;
  const sch = orig[BRIEF].schedule;
  const shift = (hhmm, m) => { const [h, mm] = hhmm.split(":").map(Number); const x = h * 60 + mm + m; return String(Math.floor(x / 60)).padStart(2, "0") + ":" + String(x % 60).padStart(2, "0"); };

  setPref("news.count_max", n.count_max + 2);
  setPref("news.count_target", n.count_target + 1);
  setPref("news.timeliness.current_hours", t.current_hours + 6);
  setPref("news.timeliness.recent_hours", t.recent_hours + 12);
  setPref("news.timeliness.hard_expiry_days", t.hard_expiry_days + 1);
  setPref("deep_reading.enabled", false);
  setPref("deep_reading.count_max", dr.count_max + 1);
  setPref("deep_reading.count_target", dr.count_target + 1);
  setPref("deep_reading.freshness_days", dr.freshness_days + 5);
  setPref("deep_reading.dedupe_days", dr.dedupe_days + 3);
  setPref("send_if_ready.enabled", false);
  setPref("recovery.enabled", false);
  setPref("email.subject_format", "'UI Test' yyyy-MM-dd");
  // region list: rename one, drop the last, add a new one (names are free labels)
  const regions = n.region_order.slice(0, -1);
  regions[1] = regions[1] + "（测试改名）";
  regions.push("欧洲");
  setPref("news.region_order", regions);
  for (const k of ["collector", "writer_sender", "supervisor", "recovery"]) setPref("schedule." + k, shift(sch[k], 60));

  // linked: expansion.max_count follows count_max in every file carrying it
  for (const f of [BRIEF]) assert(draft[f].news.selection_policy.expansion.max_count === n.count_max + 2, "count_max must carry news.selection_policy.expansion.max_count in " + f);
  // recovery.enabled lives only in the brief config
  assert(draft[BRIEF].recovery.enabled === false, "recovery switch lives in canonical config");

  for (const f of [BRIEF]) {
    const errs = E.validateConfig(draft[f], f).filter(i => i.severity === "error");
    assert(errs.length === 0, "UI edits must keep " + f + " valid: " + JSON.stringify(errs));
  }
  const p = plan();
  const rels = p.map(w => w.rel).sort();
  const expected = [BRIEF].concat(profiles.flatMap(id => ["profiles/" + id + "/" + BRIEF])).sort();
  assert(JSON.stringify(rels) === JSON.stringify(expected), "shared preference edits must reach canonical and every snapshot, got " + rels.join(", "));
  for (const w of p) {
    const v = E.parseJsonStrict(w.newText, w.rel);
    assert(v.news.count_target === n.count_target + 1 && v.news.selection_policy.expansion.max_count === n.count_max + 2, w.rel + " must carry the new news counts");
    assert(v.schedule.collector === shift(sch.collector, 60), w.rel + " must carry the new schedule");
    assert(v.deep_reading.enabled === false && v.send_if_ready.enabled === false, w.rel + " must carry the switches");
    assert(JSON.stringify(v.news.region_order) === JSON.stringify(regions), w.rel + " must carry the renamed / added / removed regions");
    if (w.rel.endsWith(BRIEF)) assert(v.recovery.enabled === false, w.rel + " must carry recovery.enabled=false");
    fs.writeFileSync(path.join(ws, w.rel), w.newText);
  }
  pass("new controls: " + p.length + " files planned, every copy changed, linked expansion.max_count, all valid; written to the workspace");
}

// Issue #45: drive the real recap rows (renderRecap + settingDefs +
// writeSetting from app.js) to switch 自动运行 / 提醒我, then save into the
// workspace so the PowerShell side validates what the window would write.
{
  const vm = require("vm");
  const app = fs.readFileSync(path.join(repo, "scripts/settings/app.js"), "utf8");
  const cut = (from, to) => { const a = app.indexOf(from), b = app.indexOf(to); assert(a > 0 && b > a, "app.js slice " + from + " .. " + to); return app.slice(a, b); };
  const code = cut("function settingDefs()", "function rerenderEditors(") + cut("function renderRecap()", "function renderPrefs()");
  const node = (tag, attrs, ...kids) => ({ tag, attrs: attrs || {}, kids: kids.flat(Infinity).filter(k => k != null && k !== false), append(...k) { this.kids.push(...k.flat(Infinity)); }, addEventListener() {} });
  const S = { engine: E, orig, draft, uiErrors: {} };
  const ISSUE = { "monthly-before-archive": "每月回顾和每月归档都自动运行时，回顾的开始时间要早于归档前 10 分钟。" };
  let panel = null, syncOpened = 0;
  const ctx = {
    S, BRIEF, el: node, ICON: {}, console, hoursLabel: String, formatNetDate: String, briefToday: () => null,
    $: () => panel,
    isChanged: def => !E.deepEqual(E.getPath(orig[BRIEF], def.path), E.getPath(draft[BRIEF], def.path)),
    issuesForDefs: defs => E.validateConfig(draft[BRIEF], BRIEF).filter(i => i.severity === "error" && defs.some(d => d.path.every((x, n) => i.path[n] === x))).map(i => ISSUE[i.rule] || i.message),
    timeInput: def => node("input", { id: "time-" + def.id.replace(/\./g, "-"), value: E.getPath(draft[BRIEF], def.path) }),
    toggle: def => node("button", { id: "sw-" + def.id.replace(/\./g, "-") }),
    domId: id => id.replace(/\./g, "-"),
    section: (title, desc, ...kids) => node("section", { title, desc }, ...kids),
    scopeAll: () => null,
    openScheduleSync: () => { syncOpened++; },
    rerenderEditors: () => render()
  };
  vm.createContext(ctx);
  vm.runInContext(code, ctx);
  function render() { panel = node("panel", {}); panel.replaceChildren = (...k) => { panel.kids = k; }; vm.runInContext("renderRecap()", ctx); }
  const all = () => { const out = []; const v = n => { if (Array.isArray(n)) n.forEach(v); else if (n && typeof n === "object") { out.push(n); (n.kids || []).forEach(v); } }; v(panel); return out; };
  const byId = id => { const n = all().find(x => x.attrs && x.attrs.id === id); assert(n, "rendered control #" + id + " not found"); return n; };
  const text = n => (n.kids || []).map(k => typeof k === "string" ? k : k && typeof k === "object" ? text(k) : "").join("");
  const row = k => all().find(n => n.attrs && /recap-row/.test(n.attrs.class || "") && text(n).startsWith({ weekly: "每周回顾", monthly: "每月回顾", archive: "每月归档" }[k]));
  const defs = vm.runInContext("defMap()", ctx);
  const recapBefore = E.clone(orig[BRIEF].recap);
  for (const k of ["weekly", "monthly", "archive"]) assert(!("trigger" in recapBefore[k]), "fixture: implicit-default coverage must omit the trigger");

  render();
  for (const k of ["weekly", "monthly", "archive"]) {
    assert(byId("trigger-" + k + "-scheduled").attrs["aria-pressed"] === "true" && byId("trigger-" + k + "-reminder").attrs["aria-pressed"] === "false", k + ": absent trigger renders as 自动运行");
    assert(text(row(k)).includes("运行时间") && !text(row(k)).includes("提醒时间"), k + ": scheduled row labels the run time");
  }
  const archiveAt = orig[BRIEF].recap.archive.schedule.time;
  assert(/需在 \d\d:\d\d 前完成/.test(text(row("monthly"))) && text(row("monthly")).includes(archiveAt + " 自动运行前 10 分钟"), "both scheduled: monthly shows the derived deadline");
  assert(!/需在 .* 前完成/.test(text(row("weekly")) + text(row("archive"))), "deadline hint only on the monthly row: " + text(row("weekly")) + " / " + text(row("archive")));
  assert(defs["recap.monthly.trigger"].fmt(undefined) === "自动运行" && defs["recap.monthly.trigger"].fmt("reminder") === "提醒我", "review dialog wording");
  assert(defs["recap.monthly.trigger"].schedule === true, "a trigger change offers the schedule-sync request after saving");

  // Clicking the already-active option changes nothing.
  byId("trigger-weekly-scheduled").attrs.onclick();
  assert(E.deepEqual(draft[BRIEF].recap, recapBefore), "re-selecting 自动运行 must not add a key");

  // 自动运行 -> 提醒我 on monthly.
  byId("trigger-monthly-reminder").attrs.onclick();
  assert(draft[BRIEF].recap.monthly.trigger === "reminder", "提醒我 writes recap.monthly.trigger=reminder");
  assert(JSON.stringify(Object.keys(draft[BRIEF].recap.monthly)) === JSON.stringify(["enabled", "trigger", "schedule"]), "trigger lands right after enabled");
  assert(byId("trigger-monthly-reminder").attrs["aria-pressed"] === "true", "re-render shows 提醒我 pressed");
  const m = text(row("monthly"));
  assert(m.includes("提醒时间") && m.includes(orig[BRIEF].recap.monthly.schedule.time + " 提醒") && m.includes("没有截止时间") && !/需在 .* 前完成/.test(m), "reminder monthly: reminder label, no deadline: " + m);
  assert(text(row("weekly")).includes("运行时间"), "other rows keep their own mode");

  // Reminder monthly may be reminded after the archive time (manual run, no deadline).
  vm.runInContext("writeSetting(defMap()['recap.monthly.schedule.time'], '09:00')", ctx);
  assert(E.validateConfig(draft[BRIEF], BRIEF).filter(i => i.severity === "error").length === 0, "reminder monthly after the archive time is valid");
  // Switching back to 自动运行 at 09:00 is refused by the shared rule, shown on the row.
  byId("trigger-monthly-scheduled").attrs.onclick();
  assert(!("trigger" in draft[BRIEF].recap.monthly), "back to the default removes the key the file never had");
  assert(E.validateConfig(draft[BRIEF], BRIEF).some(i => i.rule === "monthly-before-archive") && text(row("monthly")).includes("都自动运行时"), "scheduled monthly after the deadline is reported on the row");
  // Archive in reminder mode or disabled: its time is no monthly deadline (Issue #45).
  byId("trigger-archive-reminder").attrs.onclick();
  assert(E.validateConfig(draft[BRIEF], BRIEF).filter(i => i.severity === "error").length === 0, "archive reminder time is not a monthly deadline");
  assert(text(row("monthly")).includes("每月归档设为提醒，月回顾没有截止时间") && !/需在 .* 前完成/.test(text(row("monthly"))), "monthly row: no deadline while archive only reminds");
  byId("trigger-archive-scheduled").attrs.onclick();
  vm.runInContext("writeSetting(defMap()['recap.archive.enabled'], false)", ctx);
  assert(E.validateConfig(draft[BRIEF], BRIEF).filter(i => i.severity === "error").length === 0 && text(row("monthly")).includes("每月归档已关闭，月回顾没有截止时间"), "disabled archive: no archive-derived deadline");
  vm.runInContext("writeSetting(defMap()['recap.archive.enabled'], true)", ctx);
  assert(!("trigger" in draft[BRIEF].recap.archive) && draft[BRIEF].recap.archive.enabled === true, "archive restored");
  vm.runInContext("writeSetting(defMap()['recap.monthly.schedule.time'], " + JSON.stringify(recapBefore.monthly.schedule.time) + ")", ctx);
  assert(E.deepEqual(draft[BRIEF].recap, recapBefore), "round trip leaves the draft unchanged (nothing to save)");
  assert(E.diffValues(orig[BRIEF], draft[BRIEF]).every(e => e.path[0] !== "recap"), "round trip plans no recap write");

  // Disabled keeps its meaning in both modes.
  byId("trigger-weekly-reminder").attrs.onclick();
  vm.runInContext("writeSetting(defMap()['recap.archive.enabled'], false)", ctx);
  assert(text(row("archive")).includes("不运行、也不提醒") && text(row("archive")).includes("手动开始也会直接结束"), "disabled row: no run, no reminder, manual exits");
  vm.runInContext("writeSetting(defMap()['recap.archive.enabled'], true)", ctx);
  byId("trigger-monthly-reminder").attrs.onclick();
  const s2 = all().find(n => n.tag === "button" && text(n).includes("同步定时任务"));
  s2.attrs.onclick();
  assert(syncOpened === 1, "the recap tab offers the schedule-sync request");

  // Save plan: weekly + monthly reminder reach canonical and every snapshot with
  // one inserted line each; the rest of each file is byte-identical.
  const writes = plan();
  assert(writes.length === profiles.length + 1, "trigger reaches canonical and every snapshot");
  for (const w of writes) {
    const v = E.parseJsonStrict(w.newText, w.rel);
    assert(v.recap.weekly.trigger === "reminder" && v.recap.monthly.trigger === "reminder" && !("trigger" in v.recap.archive), w.rel + " carries the triggers");
    assert(E.validateConfig(v, BRIEF).filter(i => i.severity === "error").length === 0, w.rel + " valid");
    const inserted = w.newText.split("\n").filter(l => /^\s*"trigger": "reminder",$/.test(l));
    assert(inserted.length === 2, w.rel + " gains exactly two trigger lines");
    const before = wsModel.files[BRIEF][w.rel === BRIEF ? "canonical" : "snapshots"];
    const oldText = w.rel === BRIEF ? before.text : before[w.rel.split("/")[1]].text;
    const strip = t => t.split("\n").filter(l => !/^\s*"trigger": "reminder",$/.test(l)).join("\n");
    // Other edits from the previous section share this draft; compare the recap span only.
    const block = t => { const sp = E.parseSpans(t).get(JSON.stringify(["recap"])); return t.slice(sp.start, sp.end); };
    assert(strip(block(w.newText)) === block(oldText), w.rel + " recap block changed beyond the inserted lines");
    fs.writeFileSync(path.join(ws, w.rel), w.newText);
  }
  pass("recap trigger UI: 自动运行 / 提醒我 segmented rows, labels and deadline follow the mode, default stays implicit, shared rule on the row, save plan written to the workspace");

  // A migrated config retains explicit scheduled after a reminder round trip.
  // Exercise the same rendering, click handlers and shared write planner.
  const migrated = E.clone(wsModel);
  const entries = [migrated.files[BRIEF].canonical, ...Object.values(migrated.files[BRIEF].snapshots)];
  for (const entry of entries) {
    for (const k of ["weekly", "monthly", "archive"]) E.setPreference(entry.value, "recap." + k + ".trigger", "scheduled");
    entry.text = JSON.stringify(entry.value, null, 2) + "\n";
  }
  S.orig = { [BRIEF]: E.clone(migrated.files[BRIEF].canonical.value) };
  S.draft = E.clone(S.orig);
  const migratedPlan = () => E.planWrites(migrated, { [BRIEF]: E.diffValues(S.orig[BRIEF], S.draft[BRIEF]) });
  render();
  for (const k of ["weekly", "monthly", "archive"]) {
    byId("trigger-" + k + "-reminder").attrs.onclick();
    const reminderWrites = migratedPlan();
    assert(reminderWrites.length === profiles.length + 1, k + ": explicit trigger edit reaches every snapshot");
    for (const w of reminderWrites) assert(E.parseJsonStrict(w.newText, w.rel).recap[k].trigger === "reminder", k + ": explicit scheduled -> reminder save: " + w.rel);
    byId("trigger-" + k + "-scheduled").attrs.onclick();
    assert(S.draft[BRIEF].recap[k].trigger === "scheduled" && migratedPlan().length === 0, k + ": explicit scheduled round trip keeps the field and plans no writes");
  }
  S.orig = orig; S.draft = draft;
  pass("migrated recap trigger UI: explicit scheduled -> reminder reaches every snapshot; round trip retains scheduled without changes");
}

// Out-of-range relations are caught by the same rules the window shows.
{
  const d = E.clone(draft[RUNTIME]);
  E.setPreference(d, "news.count_target", d.news.count_max + 1);
  assert(E.validateConfig(d, RUNTIME).some(i => i.rule === "news-count-order-max"), "target above max must be reported");
  const b = E.clone(draft[BRIEF]);
  E.setPreference(b, "schedule.supervisor", b.schedule.writer_sender);
  assert(E.validateConfig(b, BRIEF).some(i => i.rule === "schedule-order"), "non-ascending schedule must be reported");
  const r = E.clone(draft[RUNTIME]);
  E.setPreference(r, "news.timeliness.recent_hours", r.news.timeliness.hard_expiry_days * 24);
  assert(E.validateConfig(r, RUNTIME).some(i => i.rule === "news-timeliness-recent-lt-expiry"), "recent_hours >= expiry must be reported");
  pass("relations between controls are enforced by the config rules");
}

// ---------------------------------------------------------------------
// 3. Doctor view consumes daily-brief/doctor@1 without changing its semantics.
// ---------------------------------------------------------------------
function check(id, required, status, extra) { return Object.assign({ id, category: "machine", title: id, required, status, label: "", state: status, summary: id + " summary", facts: {}, next_step: null }, extra || {}); }
function report(overall, checks) { return { schema: "daily-brief/doctor@1", generated_at: "2026-10-02T10:00:00+09:00", skill_root: "<skill_root>", overall, overall_label: "", counts: {}, labels: {}, context: { platform: "windows", packaged: "unpackaged", simulated_roots: false, runtime_path: "<home>/.daily-brief/runtime.local.json", runtime_source: "default:user-home" }, checks }; }
{
  const base = [check("platform", true, "ok", { facts: { platform: "windows", os: "Windows 11", architecture: "X64" } }), check("shell", true, "ok", { facts: { version: "7.4.6" } }), check("runtime", true, "ok"), check("config", true, "ok")];
  const opt = [check("git", false, "attention", { next_step: "install git" }), check("browser", false, "unknown"), check("notification", false, "error"), check("web_search", false, "unknown"),
    check("agent_tools", false, "ok", { facts: { tools: [{ id: "a", label: "Tool A", state: "detected" }, { id: "b", label: "Tool B", state: "not_detected" }] } })];

  let v = DT.doctorView(report("ok", base.concat(opt)));
  assert(v.valid && v.overall === "ok", "optional findings must not change overall (got " + v.overall + ")");
  assert(/可以运行/.test(v.headline.title) && !/异常|坏/.test(v.headline.title), "ok headline must say Daily Brief can run: " + v.headline.title);
  assert(v.required.length === 4 && v.optional.length === 4 && !v.optional.some(c => c.id === "agent_tools"), "agent tools are facts, not an optional status row");
  assert(v.agentTools.length === 2 && v.agentTools[0].label === "Tool A", "agent tools listed as facts");
  assert(v.optional.find(c => c.id === "notification").lv === "err" && v.optional.find(c => c.id === "git").lv === "warn", "status mapping attention->warn, error->err");
  assert(v.optional.find(c => c.id === "git").actionable && !v.required.find(c => c.id === "runtime").actionable, "only non-ok checks offer a handoff");
  assert(!v.optional.find(c => c.id === "web_search").actionable && v.optional.find(c => c.id === "notification").actionable, "an 'unknown' without a next step (agent-provided web search) offers no handoff; an error does");

  const levels = { ok: "ok", attention: "warn", unknown: "unknown", error: "err" };
  for (const [st, lv] of Object.entries(levels)) {
    const r = DT.doctorView(report(st, base.slice(0, 3).concat([check("config", true, st)])));
    assert(r.overall === lv && r.required.find(c => c.id === "config").word === DT.WORD[lv], "status " + st + " must render as " + lv);
  }
  v = DT.doctorView(report("unknown", base.slice(0, 2).concat([check("runtime", true, "unknown", { state: "not_visible" })])));
  assert(/无法确认/.test(v.headline.title) && /不代表 Daily Brief 出了问题/.test(v.headline.text), "unknown must never read as broken: " + JSON.stringify(v.headline));
  v = DT.doctorView(report("error", base.slice(0, 2).concat([check("runtime", true, "error", { state: "not_initialized", next_step: "pwsh -File init-runtime.ps1", facts: { path: "p", exists: false } })])));
  assert(/异常/.test(v.headline.title) && v.requiredCounts.err === 1, "error must be reported with its count");
  const rt = v.check("runtime");
  assert(rt.factLines.includes("path: p") && rt.factLines.includes("exists: false"), "facts must become readable lines: " + rt.factLines.join(" | "));

  for (const bad of [null, {}, { schema: "daily-brief/doctor@2", checks: [] }, { schema: "daily-brief/doctor@1" }]) {
    const b = DT.doctorView(bad);
    assert(!b.valid && b.overall === "unknown" && /不代表 Daily Brief 出了问题/.test(b.headline.text), "unrecognised report must be 'unknown', never broken: " + JSON.stringify(bad));
  }
  pass("doctor view: four levels kept, overall from required checks only, optional never 'broken', unknown/unrecognised worded as unknown");
}

// ---------------------------------------------------------------------
// 4. Handoff requests: specific, copyable, vendor-neutral.
// ---------------------------------------------------------------------
{
  const sch = orig[BRIEF].schedule;
  const ctx = {
    skillRoot: "<skill_root>",
    profile: { id: orig[BRIEF].profile.id, name: orig[BRIEF].profile.display_name, timezone: orig[BRIEF].timezone },
    schedule: Object.assign({}, sch),
    prefs: { newsTarget: 4, newsMax: 6, currentHours: 24, recentHours: 72, expiryDays: 7, deepOn: true, deepTarget: 1, dedupeDays: 7, autoSend: true, recoveryOn: true },
    platform: { platform: "linux", os: "Ubuntu 24.04", arch: "X64", shell: "7.4.6" },
    doctorContext: { platform: "linux", packaged: "not-applicable", runtimeSource: "default:user-home" }
  };
  const view = DT.doctorView(report("error", [check("platform", true, "attention", { state: "unverified_platform", summary: "linux unverified" }), check("runtime", true, "error", { title: "本机运行配置", state: "not_initialized", summary: "还没有初始化", next_step: "pwsh -File scripts/init-runtime.ps1", facts: { path: "<home>/.daily-brief/runtime.local.json" } }), check("git", false, "ok")]));
  const texts = {
    settings: H.settingsRequest(ctx, "深度阅读多关注城市规划"),
    check: H.doctorCheckRequest(ctx, view.check("runtime")),
    report: H.doctorReportRequest(ctx, view),
    deployFull: H.deployRequest(ctx, "full"),
    deployStaged: H.deployRequest(ctx, "staged"),
    sync: H.scheduleSyncRequest(ctx, Object.assign({}, sch, { collector: "07:00" })),
    adapt: H.adaptationRequest(ctx)
  };
  const vendors = /claude|codex|hana\s*agent|hanaagent|workbuddy|gemini|openai|chatgpt|\bgpt\b|copilot|cursor/i;
  for (const [k, t] of Object.entries(texts)) {
    const prose = t.replace(/[\w./<>-]*\.(md|ps1|json|cmd)\b/g, "");
    assert(!vendors.test(prose), k + " must not name an Agent product: " + (prose.match(vendors) || [])[0]);
    assert(/validate-config\.ps1/.test(t) && /doctor\.ps1/.test(t), k + " must end with validation");
    assert(/哪些已经验证、哪些还没验证/.test(t), k + " must ask for verified vs unverified");
    assert(new RegExp(sch.collector.replace(":", "\\:")).test(t) && /含 .* 这一分钟/.test(t), k + " must state the run window from config");
    assert(/不改 config schema/.test(t) && /不保存密码、令牌等密钥/.test(t), k + " must carry the guard rails");
  }
  assert(/城市规划/.test(texts.settings) && /设置窗口里已经能直接改/.test(texts.settings), "settings request carries the wish and points to the window first");
  assert(/not_initialized/.test(texts.check) && /init-runtime\.ps1/.test(texts.check) && /普通终端/.test(texts.check) && /runtime\.local\.json/.test(texts.check), "check request carries the finding, next step, facts and the re-check in a normal process");
  assert(/本机运行配置/.test(texts.report) && /platform/.test(texts.report) && !/\[正常/.test(texts.report), "report request lists the non-ok checks only");
  assert(/prompt\/full-run\.md/.test(texts.deployFull) && /prompt\/recovery-policy\.md/.test(texts.deployFull) && /不需要为它新增或修改任何配置项/.test(texts.deployFull), "full-run deploy request uses the full-run entry and shared config");
  for (const st of H.STAGES) assert(texts.deployStaged.includes(st.prompt.split(" ")[0]) && texts.deployStaged.includes(sch[st.key]), "staged deploy request lists " + st.key + " with its config time");
  assert(/确认后再建立/.test(texts.deployStaged) && /-DryRun/.test(texts.deployStaged), "deploy requests confirm tasks first and offer a dry run");
  for (const t of [texts.deployFull, texts.deployStaged, texts.sync]) {
    for (const need of ["唯一 canonical scheduler template", "bootstrap", "runtime/data path authority", "已有授权覆盖", "actual state 未验证", "task name", "enabled state", "schedule/timezone", "task prompt", "workspace/working directory", "model/agent assignment", "扩写则验收失败"]) {
      assert(t.includes(need), "deployment handoff must carry " + need);
    }
    assert(/无(?:控制)?能力时输出同一份人工 task spec/.test(t), "scheduler control unavailable must fall back to the same manual spec");
    assert(!/和上面列出的 prompt|运行 pwsh -File <skill 目录>/.test(t), "handoff must not preload entries or bypass the Recovery entry");
    assert(!t.includes("执行 Daily Brief <任务名>。"), "handoff points to the sole template authority rather than copying its body");
    const commands = [...t.matchAll(/pwsh(?: -NoProfile)? -File /g)];
    const rooted = [...t.matchAll(/pwsh -NoProfile -File "<skill_root>\/(?:scripts|tests)\/[^"\n]+\.ps1"/g)];
    assert(commands.length >= 2 && commands.length === rooted.length, "every executable handoff command must be quoted and skill-root-based");
    assert(!/pwsh(?: -NoProfile)? -File (?:scripts|tests)[\/\\]/.test(t), "cross-workspace handoff must not use bare relative script calls");
  }
  const unknownRoot = H.deployRequest(Object.assign({}, ctx, { skillRoot: "" }), "staged");
  assert(unknownRoot.includes("尚未确认") && unknownRoot.includes("不从平台 workspace 猜测"), "missing skill root must be reported rather than replaced with a workspace guess");
  const recapCtx = Object.assign({}, ctx, { recap: {
    weekly: { enabled: true, schedule: { weekday: "Sunday", time: "10:00" } },
    monthly: { enabled: true, trigger: "reminder", schedule: { day_of_month: 1, time: "10:00" } },
    archive: { enabled: false, trigger: "scheduled", schedule: { day_of_month: 1, time: "11:00" } }
  } });
  const recapSync = H.scheduleSyncRequest(recapCtx);
  assert(recapSync.includes("自动运行") && recapSync.includes("提醒我") && recapSync.includes("关闭"), "handoff retains all recap states including implicit scheduled");
  for (const k of ["weekly", "monthly", "archive"]) assert(recapSync.includes("task=" + k), "reminder task selector must be explicit for " + k);
  assert(recapSync.includes("暂停还是删除") && recapSync.includes("不要两个都留"), "sync preserves disabled/trigger replacement choices");
  assert(/07:00 → /.test(texts.sync) && /不要新建重复任务/.test(texts.sync), "schedule sync request shows the change and forbids duplicates");
  for (const need of ["操作系统", "CPU 架构", "shell", "浏览器", "系统定时器", "文件系统", "只适配这些外围 glue", "不改 config schema", "运行全部测试", "尚未验证", "不要宣称"]) {
    assert(texts.adapt.includes(need), "adaptation request must include: " + need);
  }
  assert(/Ubuntu 24\.04/.test(texts.adapt), "adaptation request carries the detected platform");
  const compatible = Object.assign({}, ctx, { recap: {
    weekly: { enabled: true, trigger: "reminder", schedule: { weekday: "Sunday", time: "21:00" } },
    monthly: { enabled: true, trigger: "reminder", schedule: { day_of_month: 1, time: "10:00" } },
    archive: { enabled: true, trigger: "reminder", schedule: { day_of_month: 1, time: "10:00" } }
  } });
  const snapshot = JSON.stringify(compatible);
  const independent = H.recapReminderTasks(compatible);
  const combined = H.recapReminderTasks(compatible, true);
  assert(H.monthlyMaintenanceEligible(compatible), "matching enabled reminder schedules permit the optional combined choice");
  assert(JSON.stringify(independent.map(t => t.task)) === JSON.stringify(["weekly", "monthly", "archive"]), "independent reminders remain the default");
  assert(JSON.stringify(combined.map(t => t.task)) === JSON.stringify(["weekly", "monthly-maintenance"]), "combined plan covers both monthly tasks once, with Weekly independent");
  assert(combined.every(t => t.entry === "prompt/recap-reminder.md") && combined[1].schedule.time === "10:00" && combined[1].timezone === ctx.profile.timezone, "combined spec uses existing entry and schedule, never a third time");
  assert(!combined.some(t => t.task === "monthly" || t.task === "archive"), "combined actual-state proposal must not also include either old reminder");
  combined[1].schedule.time = "11:00";
  assert(JSON.stringify(compatible) === snapshot, "spec generation and returned metadata never mutate config context");
  const optionText = H.scheduleSyncRequest(compatible);
  for (const phrase of ["合并方案（可选）", "一次只应用一个方案", "不能同时保留三个", "是否选择合并以用户授权为准", "recurrence", "不从 config 或旧 config 推断平台已合并"]) assert(optionText.includes(phrase), "combined handoff must state " + phrase);
  assert(H.deployRequest(compatible, "staged").includes("合并方案（可选）"), "deployment can also express the optional recap plan");
  const invalidCombined = [
    ["monthly disabled", c => c.recap.monthly.enabled = false],
    ["archive disabled", c => c.recap.archive.enabled = false],
    ["monthly scheduled", c => c.recap.monthly.trigger = "scheduled"],
    ["archive scheduled", c => c.recap.archive.trigger = "scheduled"],
    ["absent trigger", c => delete c.recap.monthly.trigger],
    ["invalid trigger", c => c.recap.archive.trigger = null],
    ["different day", c => c.recap.archive.schedule.day_of_month = 2],
    ["invalid matching day", c => c.recap.monthly.schedule.day_of_month = c.recap.archive.schedule.day_of_month = 2],
    ["different time", c => c.recap.archive.schedule.time = "11:00"],
    ["missing schedule", c => delete c.recap.archive.schedule],
    ["missing time", c => delete c.recap.monthly.schedule.time],
    ["invalid matching time", c => c.recap.monthly.schedule.time = c.recap.archive.schedule.time = "25:00"],
    ["unknown timezone", c => c.profile.timezone = ""]
  ];
  for (const [name, mutate] of invalidCombined) {
    const changed = JSON.parse(snapshot); mutate(changed);
    assert(!H.monthlyMaintenanceEligible(changed), name + " must reject combined eligibility");
    assert(!H.recapReminderTasks(changed, true).some(t => t.task === "monthly-maintenance"), name + " must never produce a combined spec");
    const text = H.scheduleSyncRequest(changed, { daily: compatible.schedule, recap: compatible.recap });
    assert(text.includes("当前 config 不满足合并条件") && !text.includes("- 合并方案（可选）"), name + " must keep the independent choice");
    assert(text.includes("task diff：停用旧 combined task") && text.includes("不启用已关闭项"), name + " must explain how an actually deployed combined task is retired");
  }
  pass("optional combined reminder: mutually exclusive specs, default independent, metadata preserved, 13 stale/incompatible conditions rejected");
  pass("handoff requests (" + Object.keys(texts).length + "): context-specific, validation + verified/unverified, guard rails, vendor-neutral");
}
