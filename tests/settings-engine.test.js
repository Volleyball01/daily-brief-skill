// Issue #18 — engine checks for scripts/settings/engine.js (run by
// tests/test-settings-engine.ps1 through Node). Prints PASS lines; exits 1 on
// the first failure. Writes rule-parity fixtures into argv[2] for the
// PowerShell side to cross-check against scripts/validate-config.ps1.
"use strict";
const fs = require("fs");
const path = require("path");

const repo = path.resolve(__dirname, "..");
const outDir = process.argv[2];
const { createConfigEngine } = require(path.join(repo, "scripts/settings/engine.js"));
const rules = JSON.parse(fs.readFileSync(path.join(repo, "scripts/settings/config-rules.json"), "utf8"));
const E = createConfigEngine(rules);

const BRIEF = "daily-brief.config.json", RUNTIME = "daily-runtime.config.json";
function assert(cond, msg) { if (!cond) { console.log("FAIL: " + msg); process.exit(1); } }
function pass(msg) { console.log("PASS: " + msg); }
function read(rel) { const text = fs.readFileSync(path.join(repo, "config", rel), "utf8"); return { text, value: E.parseJsonStrict(text, rel) }; }
function changedLines(a, b) {
  const x = a.split("\n"), y = b.split("\n");
  let n = 0;
  for (let i = 0; i < Math.max(x.length, y.length); i++) if (x[i] !== y[i]) n++;
  return n;
}

// Workspace as the settings window builds it.
const ws = { files: {} };
const profiles = fs.readdirSync(path.join(repo, "config/profiles"), { withFileTypes: true }).filter(d => d.isDirectory() && !d.name.startsWith(".")).map(d => d.name).sort();
for (const name of [BRIEF, RUNTIME]) {
  ws.files[name] = { canonical: read(name), snapshots: {} };
  for (const id of profiles) ws.files[name].snapshots[id] = read("profiles/" + id + "/" + name);
}
const active = ws.files[BRIEF].canonical.value.profile.id;
const draft = (name) => E.clone(ws.files[name].canonical.value);
const plan = (edited) => E.planWrites(ws, Object.fromEntries(Object.entries(edited).map(([n, v]) => [n, E.diffValues(ws.files[n].canonical.value, v)])));

// Real config passes the browser rules.
for (const name of [BRIEF, RUNTIME]) {
  const errs = E.validateConfig(ws.files[name].canonical.value, name).filter(i => i.severity === "error");
  assert(errs.length === 0, name + " must pass browser rules: " + JSON.stringify(errs));
}
pass("repository config passes browser rules");

// Shared edit (reorder) fans out to canonical + every snapshot, minimal diff.
{
  const b = draft(BRIEF), r = draft(RUNTIME);
  for (const v of [b, r]) { const o = v.news.region_order; [o[0], o[1]] = [o[1], o[0]]; }
  const p = plan({ [BRIEF]: b, [RUNTIME]: r });
  assert(p.length === 2 * (1 + profiles.length), "shared edit must touch 2 canonicals + all snapshots, got " + p.length);
  for (const w of p) {
    const n = changedLines(w.entry.text, w.newText);
    assert(n >= 1 && n <= 2, "region swap must change only the region lines (1 inline / 2 multi-line) in " + w.rel + ", changed " + n);
  }
  const rt = p.find(w => w.rel === RUNTIME);
  assert(/"region_order": \["中国", "日本",/.test(rt.newText), "inline array must stay inline in " + RUNTIME);
  pass("shared edit: all snapshots, minimal diff, formatting kept");
}

// Profile-only edit goes to canonical + active snapshot only.
{
  const b = draft(BRIEF), r = draft(RUNTIME);
  for (const v of [b, r]) v.weather.locations[0].nearby_reference = (v.weather.locations[0].nearby_reference || []).concat(["测试地名"]);
  const p = plan({ [BRIEF]: b, [RUNTIME]: r });
  const rels = p.map(w => w.rel).sort();
  const expected = [BRIEF, RUNTIME, "profiles/" + active + "/" + BRIEF, "profiles/" + active + "/" + RUNTIME].sort();
  assert(JSON.stringify(rels) === JSON.stringify(expected), "profile edit must touch canonicals + active snapshot only, got " + rels.join(", "));
  pass("profile-only edit: canonical + active snapshot");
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

// Rule parity fixtures: browser engine result + file for validate-config.ps1.
const cases = [
  { id: "type", file: BRIEF, mutate: v => { v.news.count_target = "4"; }, rule: "news-count-target" },
  { id: "budget", file: BRIEF, mutate: v => { v.news.query_limit = 6; }, rule: "news-query-budget-safety" },
  { id: "priority", file: BRIEF, mutate: v => { v.deep_reading.selection_priority.unshift("不存在的主题"); }, rule: "deep-selection-priority-in-topics" },
  { id: "region-empty", file: RUNTIME, mutate: v => { v.news.region_order = []; }, rule: "news-region-order" },
  { id: "region-dup", file: RUNTIME, mutate: v => { v.news.region_order.push("日本"); }, rule: "news-region-order-unique" },
  { id: "subject-blank", file: RUNTIME, mutate: v => { v.email.subject_format = "  "; }, rule: "email-subject" },
  { id: "nearby-blank", file: RUNTIME, mutate: v => { v.weather.locations[0].nearby_reference = [""]; }, rule: "weather-location-nearby-item" }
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
