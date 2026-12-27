// Issue #18 — engine checks for scripts/settings/engine.js (run by
// tests/test-settings-engine.ps1 through Node). Prints PASS lines; exits 1 on
// the first failure. Writes rule-parity fixtures into argv[2] for the
// PowerShell side to cross-check against scripts/validate-config.ps1.
"use strict";
const fs = require("fs");
const path = require("path");

const repo = path.resolve(__dirname, "..");
const outDir = process.argv[2];
const { createConfigEngine, subjectTools: T, settingsGate } = require(path.join(repo, "scripts/settings/engine.js"));
const rules = JSON.parse(fs.readFileSync(path.join(repo, "scripts/settings/config-rules.json"), "utf8"));
const E = createConfigEngine(rules);

const BRIEF = "daily-brief.config.json", RUNTIME = "daily-brief.config.json";
function assert(cond, msg) { if (!cond) { console.log("FAIL: " + msg); process.exit(1); } }
function pass(msg) { console.log("PASS: " + msg); }
function read(rel) { const text = fs.readFileSync(path.join(repo, "examples/config", rel), "utf8"); return { text, value: E.parseJsonStrict(text, rel) }; }
function changedLines(a, b) {
  const x = a.split("\n"), y = b.split("\n");
  let n = 0;
  for (let i = 0; i < Math.max(x.length, y.length); i++) if (x[i] !== y[i]) n++;
  return n;
}

// Workspace as the settings window builds it.
const ws = { files: {} };
const profiles = fs.readdirSync(path.join(repo, "examples/config/profiles"), { withFileTypes: true }).filter(d => d.isDirectory() && !d.name.startsWith(".")).map(d => d.name).sort();
for (const name of [BRIEF]) {
  ws.files[name] = { canonical: read(name), snapshots: {} };
  for (const id of profiles) ws.files[name].snapshots[id] = read("profiles/" + id + "/" + name);
}
const active = ws.files[BRIEF].canonical.value.profile.id;
const draft = (name) => E.clone(ws.files[name].canonical.value);
const plan = (edited) => E.planWrites(ws, Object.fromEntries(Object.entries(edited).map(([n, v]) => [n, E.diffValues(ws.files[n].canonical.value, v)])));

// Real config passes the browser rules.
for (const name of [BRIEF]) {
  const errs = E.validateConfig(ws.files[name].canonical.value, name).filter(i => i.severity === "error");
  assert(errs.length === 0, name + " must pass browser rules: " + JSON.stringify(errs));
}
pass("repository config passes browser rules");

// Shared edit (reorder) fans out to canonical + every snapshot, minimal diff.
{
  const b = draft(BRIEF), r = draft(RUNTIME);
  for (const v of [b, r]) { const o = v.news.region_order; [o[0], o[1]] = [o[1], o[0]]; }
  const p = plan({ [BRIEF]: b, [RUNTIME]: r });
  assert(p.length === (1 + profiles.length), "shared edit must touch 1 canonical + all snapshots, got " + p.length);
  for (const w of p) {
    const n = changedLines(w.entry.text, w.newText);
    assert(n >= 1 && n <= 2, "region swap must change only the region lines (1 inline / 2 multi-line) in " + w.rel + ", changed " + n);
  }
  const rt = p.find(w => w.rel === RUNTIME);
  assert(JSON.parse(rt.newText).news.region_order[0] === "中国", "region order must change");
  pass("shared edit: all snapshots, minimal diff, formatting kept");
}

// Profile-only edit goes to canonical + active snapshot only.
{
  const b = draft(BRIEF), r = draft(RUNTIME);
  for (const v of [b, r]) v.weather.locations[0].nearby_reference = (v.weather.locations[0].nearby_reference || []).concat(["测试地名"]);
  const p = plan({ [BRIEF]: b, [RUNTIME]: r });
  const rels = p.map(w => w.rel).sort();
  const expected = [BRIEF, "profiles/" + active + "/" + BRIEF].sort();
  assert(JSON.stringify(rels) === JSON.stringify(expected), "profile edit must touch canonical + active snapshot only, got " + rels.join(", "));
  pass("profile-only edit: canonical + active snapshot");
}

// Config authority (Issue #37): a registered preference is written to every
// file the registry lists (canonical unless narrowed), so the window can
// never leave two values for one preference.
{
  assert(JSON.stringify(E.preferenceFiles("news.preferred_sources")) === JSON.stringify([BRIEF]), "news.preferred_sources must live in canonical");
  assert(JSON.stringify(E.preferenceFiles("recovery.enabled")) === JSON.stringify([BRIEF]), "recovery.enabled lives only in daily-brief.config.json");
  assert(E.preferenceFiles("weather.require_warning_check") === null, "unregistered paths are not preferences");
  const edited = {};
  for (const f of E.preferenceFiles("news.preferred_sources")) { const v = draft(f); v.news.preferred_sources = v.news.preferred_sources.concat(["Bloomberg"]); edited[f] = v; }
  const p = plan(edited);
  const rels = p.map(w => w.rel).sort();
  const expected = [BRIEF].concat(profiles.flatMap(id => ["profiles/" + id + "/" + BRIEF])).sort();
  assert(JSON.stringify(rels) === JSON.stringify(expected), "a preference edit must touch every listed canonical + all their snapshots, got " + rels.join(", "));
  for (const w of p) {
    const errs = E.validateConfig(E.parseJsonStrict(w.newText, w.rel), w.rel.split("/").pop()).filter(i => i.severity === "error");
    assert(errs.length === 0, "preference edit must keep " + w.rel + " valid");
  }
  pass("preference registry: one value written to every listed file and snapshot");
}

// A snapshot whose shared value already differs is never overwritten.
{
  const other = profiles.find(id => id !== active);
  const snap = ws.files[BRIEF].snapshots[other];
  const saved = snap.value;
  snap.value = E.clone(saved); snap.value.deep_reading.dedupe_days = 99;
  const b = draft(BRIEF); b.deep_reading.dedupe_days = 8;
  let threw = false;
  try { plan({ [BRIEF]: b }); } catch (e) { threw = /为避免覆盖/.test(e.message); }
  snap.value = saved;
  assert(threw, "planWrites must refuse when a snapshot's current value differs from canonical.");
  pass("drifted snapshot is not overwritten");
}

// Email subject preview uses the active profile's timezone, not the browser's.
{
  const same = (a, b) => a.y === b.y && a.m === b.m && a.d === b.d;
  // 2026-10-01 15:30 UTC = Tokyo 10-02 00:30, Shanghai 10-01 23:30.
  const t1 = Date.UTC(2026, 9, 1, 15, 30);
  assert(same(T.todayInZone("Asia/Tokyo", t1), { y: 2026, m: 10, d: 2 }), "Tokyo must already be 10-02 at 15:30Z");
  assert(same(T.todayInZone("Asia/Shanghai", t1), { y: 2026, m: 10, d: 1 }), "Shanghai must still be 10-01 at 15:30Z");
  // 2026-12-31 15:10 UTC: Tokyo is in the new year, Shanghai is not.
  const t2 = Date.UTC(2026, 11, 31, 15, 10);
  assert(same(T.todayInZone("Asia/Tokyo", t2), { y: 2027, m: 1, d: 1 }), "Tokyo must be 2027-01-01 at 2026-12-31 15:10Z");
  assert(same(T.todayInZone("Asia/Shanghai", t2), { y: 2026, m: 12, d: 31 }), "Shanghai must be 2026-12-31 at 15:10Z");

  const d = { y: 2026, m: 10, d: 2 };
  const cfgFmt = ws.files[BRIEF].canonical.value.email.subject_format;
  assert(T.formatNetDate(cfgFmt, d) === "2026年10月02日 早间简报", "current subject format must preview as 2026年10月02日 早间简报, got " + T.formatNetDate(cfgFmt, d));
  assert(T.formatNetDate("M月d日 早间简报", d) === "10月2日 早间简报", "short style preview");
  assert(T.formatNetDate("'Daily Brief' yyyy-MM-dd", d) === "Daily Brief 2026-10-02", "quoted literal preview");
  const parsed = T.parseSubject(cfgFmt);
  assert(parsed && parsed.text === "早间简报" && parsed.style === "full" && parsed.pos === "before", "current subject format must parse into the builder model");
  assert(T.buildSubject(parsed) === cfgFmt, "unchanged builder model must reproduce the exact config string (no diff)");
  const latin = T.buildSubject({ text: "Morning Brief", style: "iso", pos: "after" });
  assert(latin === "'Morning Brief' yyyy-MM-dd", "letters in the title must be quoted so .NET does not treat them as format codes, got " + latin);
  assert(T.formatNetDate(latin, d) === "Morning Brief 2026-10-02", "quoted title must preview literally");
  pass("subject preview: profile timezone across midnight / new year, .NET format round trip");
}

// Save / switch gate: config/ consistency fails closed; machine-runtime
// visibility never blocks; the earlier guards still apply.
{
  const health = (cfg, core, sender) => ({ config: { status: cfg }, runtime: { core: { status: core }, sender: { status: sender } } });
  const base = { busy: false, staleExternal: false, loadError: "", runWindow: { inWindow: false }, health: health("ok", "ok", "ok") };
  const g = (patch) => settingsGate(Object.assign({}, base, patch));
  const expect = (patch, blocked, reason, label) => {
    const r = g(patch);
    assert(r.blocked === blocked && r.reason === reason, label + ": expected " + JSON.stringify({ blocked, reason }) + ", got " + JSON.stringify(r));
  };
  expect({}, false, "", "all ok");
  expect({ health: health("error", "ok", "ok") }, true, "config_error", "config error blocks");
  expect({ health: health("unknown", "ok", "ok") }, true, "config_unknown", "config unknown fails closed");
  expect({ health: { error: "network" } }, true, "config_unknown", "failed health request fails closed");
  expect({ health: null }, true, "config_checking", "config check still running blocks");
  expect({ health: health("ok", "unknown", "unknown") }, false, "", "runtime unknown does not block");
  expect({ health: health("ok", "attention", "attention") }, false, "", "runtime attention does not block");
  expect({ health: health("ok", "attention", "unknown") }, false, "", "mixed runtime states do not block");
  expect({ runWindow: { inWindow: true } }, true, "run_window", "run window still blocks");
  expect({ staleExternal: true }, true, "stale", "stale SHA still blocks");
  expect({ busy: true }, true, "busy", "busy still blocks");
  expect({ loadError: "x" }, true, "load_error", "load error still blocks");
  expect({ runWindow: { inWindow: true }, health: health("ok", "unknown", "unknown") }, true, "run_window", "runtime unknown cannot unblock the run window");
  pass("save / switch gate: config error + unknown fail closed, runtime unknown / attention never block, older guards kept (13 cases)");
}

// Rule parity fixtures: browser engine result + file for validate-config.ps1.
const cases = [
  { id: "type", file: BRIEF, mutate: v => { v.news.count_target = "4"; }, rule: "news-count-target" },
  { id: "budget", file: BRIEF, mutate: v => { v.news.query_limit = 6; }, rule: "news-query-budget-safety" },
  { id: "jma-codes", file: BRIEF, mutate: v => { v.weather.locations[0].warning_sources = [{ type: "jma_warning", area: "2721200" }]; }, rule: "weather-location-jma-warning-codes-required" },
  { id: "priority", file: BRIEF, mutate: v => { v.deep_reading.selection_priority.unshift("不存在的主题"); }, rule: "deep-selection-priority-in-topics" },
  { id: "region-empty", file: RUNTIME, mutate: v => { v.news.region_order = []; }, rule: "news-region-order" },
  { id: "region-dup", file: RUNTIME, mutate: v => { v.news.region_order.push("日本"); }, rule: "news-region-order-unique" },
  { id: "subject-blank", file: RUNTIME, mutate: v => { v.email.subject_format = "  "; }, rule: "email-subject" },
  { id: "nearby-blank", file: RUNTIME, mutate: v => { v.weather.locations[0].nearby_reference = [""]; }, rule: "weather-location-nearby-item" },
  { id: "schedule-order", file: BRIEF, mutate: v => { v.schedule.supervisor = "08:45"; }, rule: "schedule-order" },
  { id: "schedule-format", file: RUNTIME, mutate: v => { v.schedule.collector = "8:00"; }, rule: "schedule-collector" },
  { id: "deep-enabled-type", file: RUNTIME, mutate: v => { v.deep_reading.enabled = "yes"; }, rule: "deep-enabled" },
  { id: "air-station-removed", file: BRIEF, mutate: v => { v.weather.locations[0].air_station = { code: "27212010" }; }, rule: "weather-location-air-station-removed" },
  { id: "air-source-station", file: BRIEF, mutate: v => { v.weather.locations[0].air_sources = [{ type: "soramame", station: "2721" }]; }, rule: "weather-location-air-source-station" },
  { id: "dust-source-url", file: BRIEF, mutate: v => { v.weather.locations[0].dust_sources = [{ type: "tenki_yellow_sand", url: "https://example.com/" }]; }, rule: "weather-location-dust-source-url" }
];
const manifest = [];
for (const c of cases) {
  const v = draft(c.file);
  c.mutate(v);
  const ids = E.validateConfig(v, c.file).filter(i => i.severity === "error").map(i => i.rule);
  assert(ids.includes(c.rule), "browser engine must report " + c.rule + " for case " + c.id + ", got " + ids.join(","));
  const out = path.join(outDir, c.id + "." + c.file);
  fs.writeFileSync(out, JSON.stringify(v, null, 2) + "\n");
  manifest.push({ id: c.id, path: out, kind: c.file, rules: [...new Set(ids)].sort() });
}
fs.writeFileSync(path.join(outDir, "manifest.json"), JSON.stringify(manifest));
pass("browser rule cases (" + cases.length + ")");
