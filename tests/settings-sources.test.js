// Issue #62 — 当前环境与天气 editor (run by tests/test-settings-ui.ps1 through
// Node). Drives the real app.js code (settingDefs / writeSetting and the
// source editor) in a VM against a scratch copy of config/: add, reorder,
// change type, invalid parameters, remove; a new location; the environment
// name. Writes the planned files into the scratch copy so the PowerShell side
// runs validate-config.ps1 on what the window would save.
//
//   node settings-sources.test.js <workspace>
"use strict";
const fs = require("fs");
const path = require("path");
const vm = require("vm");

const repo = path.resolve(__dirname, "..");
const ws = process.argv[2];
const { createConfigEngine } = require(path.join(repo, "scripts/settings/engine.js"));
const rules = JSON.parse(fs.readFileSync(path.join(repo, "scripts/settings/config-rules.json"), "utf8"));
const E = createConfigEngine(rules);
const BRIEF = "daily-brief.config.json";
function assert(cond, msg) { if (!cond) { console.log("FAIL: " + msg); process.exit(1); } }
function pass(msg) { console.log("PASS: " + msg); }
function read(rel) { const text = fs.readFileSync(path.join(ws, rel), "utf8"); return { text, value: E.parseJsonStrict(text, rel) }; }

const wsModel = { files: { [BRIEF]: { canonical: read(BRIEF), snapshots: {} } } };
for (const d of fs.readdirSync(path.join(ws, "profiles"), { withFileTypes: true })) if (d.isDirectory() && !d.name.startsWith(".")) wsModel.files[BRIEF].snapshots[d.name] = read("profiles/" + d.name + "/" + BRIEF);
const orig = { [BRIEF]: wsModel.files[BRIEF].canonical.value };
const draft = { [BRIEF]: E.clone(orig[BRIEF]) };

const app = fs.readFileSync(path.join(repo, "scripts/settings/app.js"), "utf8");
const cut = (from, to) => { const a = app.indexOf(from), b = app.indexOf(to, a); assert(a > 0 && b > a, "app.js slice " + from + " .. " + to); return app.slice(a, b); };
const code = cut("function settingDefs()", "function rerenderEditors(") + cut("function isChanged(def)", "// ---------------------------------------------------------------\n// Controls")
  + cut("const TENKI_PREFIX", "async function testSource(");
const node = (tag, attrs, ...kids) => ({ tag, attrs: attrs || {}, kids: kids.flat(Infinity).filter(k => k != null && k !== false) });
const S = { engine: E, orig, draft, uiErrors: {}, editorText: {}, srcTest: {} };
let current = null;
const ctx = {
  S, BRIEF, el: node, ICON: {}, console,
  hoursLabel: String, formatNetDate: String, briefToday: () => null, PALETTE_TEXT: {}, COVER_TEXT: {}, triggerFmt: String,
  supplementLines: () => [], topicDiff: () => "", queryFmt: v => String(v), listDiff: () => "",
  domId: id => String(id).replace(/[^a-z0-9]+/gi, "-"),
  issuesAt: prefix => E.validateConfig(draft[BRIEF], BRIEF).filter(i => i.severity === "error" && prefix.every((x, n) => i.path[n] === x)).map(i => i.rule),
  textField: (attrs, onValue) => node("input", Object.assign({}, attrs, { onValue })),
  rerenderEditors: () => {}
};
vm.createContext(ctx);
vm.runInContext(code, ctx);

const defs = () => vm.runInContext("defMap()", ctx);
const loc0 = () => draft[BRIEF].weather.locations[0];
const render = (kind) => { current = vm.runInContext("sourceEditor(defMap()['loc:' + S.draft[BRIEF].weather.locations[0].id + ':" + kind + "_sources'], '" + kind + "', S.draft[BRIEF].weather.locations[0], 0)", ctx); return current; };
const all = n => { const out = []; const v = x => { if (Array.isArray(x)) x.forEach(v); else if (x && typeof x === "object") { out.push(x); (x.kids || []).forEach(v); } }; v(n); return out; };
const byId = id => { const n = all(current).find(x => x.attrs && x.attrs.id === id); assert(n, "rendered #" + id + " not found"); return n; };
const click = id => byId(id).attrs.onclick();
const id0 = () => "src-" + loc0().id.replace(/[^a-z0-9]+/gi, "-");

// Forecast: add a tenki row, fill its path, move it up, switch the other to Open-Meteo.
const before = E.clone(loc0().forecast_sources || []);
render("forecast");
click(id0() + "-forecast-add");
assert(loc0().forecast_sources.length === before.length + 1, "添加 appends a row");
const n = loc0().forecast_sources.length - 1;
assert(loc0().forecast_sources[n].type === "tenki_forecast" && loc0().forecast_sources[n].url === "", "a new forecast row starts as an empty tenki page");
assert(ctx.issuesAt(["weather", "locations", 0, "forecast_sources", n]).includes("weather-location-tenki-forecast-url-required"), "an empty tenki address is an error");
render("forecast");
byId(id0() + "-forecast-" + n + "-url").attrs.onValue("https://tenki.jp/forecast/6/29/6110/26100");
assert(loc0().forecast_sources[n].url === "https://tenki.jp/forecast/6/29/6110/26100/", "a pasted full address is normalized to the fixed prefix + path with a trailing slash: " + loc0().forecast_sources[n].url);
assert(ctx.issuesAt(["weather", "locations", 0, "forecast_sources"]).length === 0, "a valid tenki path has no issues");
render("forecast");
byId(id0() + "-forecast-" + n + "-url").attrs.onValue("6/29/abc");
assert(ctx.issuesAt(["weather", "locations", 0, "forecast_sources", n]).includes("weather-location-forecast-source-url"), "a non-numeric tenki path is an error");
render("forecast");
byId(id0() + "-forecast-" + n + "-url").attrs.onValue("6/29/6110/26100/");
render("forecast");
click(id0() + "-forecast-" + n + "-up");
assert(loc0().forecast_sources[n - 1].url === "https://tenki.jp/forecast/6/29/6110/26100/", "上移 moves the row up");
render("forecast");
const sel = byId(id0() + "-forecast-" + (n - 1) + "-type");
sel.value = "open_meteo"; sel.attrs.onchange();
assert(JSON.stringify(loc0().forecast_sources[n - 1]) === JSON.stringify({ type: "open_meteo" }), "changing the type replaces the parameters");
render("forecast");
click(id0() + "-forecast-" + (n - 1) + "-remove");
assert(JSON.stringify(loc0().forecast_sources) === JSON.stringify(before), "删除 removes the row; the list is back to the original");
pass("forecast sources: add, normalize address, invalid path, reorder, change type, remove");

// Warning: JMA codes must be 6 / 7 digits.
render("warning");
click(id0() + "-warning-add");
const w = loc0().warning_sources.length - 1;
assert(loc0().warning_sources[w].type === "jma_warning", "a new warning row starts as JMA");
render("warning");
byId(id0() + "-warning-" + w + "-office").attrs.onValue("27");
byId(id0() + "-warning-" + w + "-area").attrs.onValue("123");
const bad = ctx.issuesAt(["weather", "locations", 0, "warning_sources", w]);
assert(bad.includes("weather-location-warning-source-office") && bad.includes("weather-location-warning-source-area"), "short JMA codes are errors: " + bad.join(","));
render("warning");
byId(id0() + "-warning-" + w + "-office").attrs.onValue("260000");
render("warning");
byId(id0() + "-warning-" + w + "-area").attrs.onValue("2610000");
assert(ctx.issuesAt(["weather", "locations", 0, "warning_sources"]).length === 0, "valid JMA codes have no issues");
pass("warning sources: JMA code validation");

// Issue #66: air-quality stations and yellow-sand pages in the same editor.
const airBefore = E.clone(loc0().air_sources || []), dustBefore = E.clone(loc0().dust_sources || []);
render("air");
click(id0() + "-air-add");
const a = loc0().air_sources.length - 1;
assert(JSON.stringify(loc0().air_sources[a]) === JSON.stringify({ type: "soramame", station: "", name: "" }), "a new station row starts empty: " + JSON.stringify(loc0().air_sources[a]));
assert(ctx.issuesAt(["weather", "locations", 0, "air_sources", a]).includes("weather-location-air-source-station"), "an empty station code is an error");
render("air");
byId(id0() + "-air-" + a + "-station").attrs.onValue("27203010");
render("air");
byId(id0() + "-air-" + a + "-name").attrs.onValue("豊中站");
assert(loc0().air_sources[a].station === "27203010" && loc0().air_sources[a].name === "豊中站" && ctx.issuesAt(["weather", "locations", 0, "air_sources"]).length === 0, "an 8-digit code and a name have no issues");
render("air");
byId(id0() + "-air-" + a + "-name").attrs.onValue("  ");
assert(!("name" in loc0().air_sources[a]) && ctx.issuesAt(["weather", "locations", 0, "air_sources"]).length === 0, "a cleared name is dropped, not saved blank");
render("air");
click(id0() + "-air-0-remove"); render("air"); click(id0() + "-air-0-remove");
assert(Array.isArray(loc0().air_sources) && loc0().air_sources.length === 0 && ctx.issuesAt(["weather", "locations", 0, "air_sources"]).length === 0, "every station can be removed (cleared list)");
render("dust");
const area = byId(id0() + "-dust-0-area");
assert(area.tag === "select" && area.value === "6/30", "the yellow-sand row shows its prefecture: " + area.value);
area.value = "3/16"; area.attrs.onchange();
assert(loc0().dust_sources[0].url === "https://tenki.jp/yellow-sand/3/16/" && ctx.issuesAt(["weather", "locations", 0, "dust_sources"]).length === 0, "choosing 东京都 writes the tenki.jp page: " + loc0().dust_sources[0].url);
assert(vm.runInContext("sourceLabel", ctx)(loc0().dust_sources[0]) === "tenki.jp 黄砂 东京都", "the label names the prefecture");
render("dust");
click(id0() + "-dust-add");
assert(JSON.stringify(loc0().dust_sources[1]) === JSON.stringify({ type: "tenki_yellow_sand", url: "" }) && ctx.issuesAt(["weather", "locations", 0, "dust_sources", 1]).includes("weather-location-dust-source-url"), "a new page row without an area is an error");
vm.runInContext("writeSetting", ctx)(defs()["loc:" + loc0().id + ":air_sources"], airBefore);
vm.runInContext("writeSetting", ctx)(defs()["loc:" + loc0().id + ":dust_sources"], dustBefore);
assert(JSON.stringify(loc0().air_sources) === JSON.stringify(airBefore) && JSON.stringify(loc0().dust_sources) === JSON.stringify(dustBefore), "restored");
pass("air / dust sources: add, station code validation, clear name, clear list, prefecture select");

// Moving a location's coordinates more than 2 km lists its place-bound sources.
const moved = vm.runInContext("movedLocations", ctx);
const base = E.clone(loc0());
const far = Object.assign(E.clone(base), { latitude: base.latitude + 0.15 });
const near = Object.assign(E.clone(base), { latitude: base.latitude + 0.01 });
const m1 = moved([base], [far]);
assert(m1.length === 1 && m1[0].km > 15 && m1[0].km < 18, "~16.7 km is reported: " + JSON.stringify(m1));
const want = [].concat(base.forecast_sources || [], base.warning_sources || [], base.air_sources || [], base.dust_sources || []).filter(s => s.type !== "open_meteo").length;
assert(m1[0].sources.length === want && want > 0 && !m1[0].sources.some(s => /Open-Meteo/.test(s)), "every place-bound source is listed, Open-Meteo is not: " + m1[0].sources.join(" | "));
assert(moved([base], [near]).length === 0, "~1.1 km is below the threshold");
assert(moved([], [far]).length === 0, "a new location has no old coordinates: no reminder");
assert(moved([base], [Object.assign(E.clone(far), { forecast_sources: [{ type: "open_meteo" }], warning_sources: [], air_sources: [], dust_sources: [] })]).length === 0, "no place-bound sources: no reminder");
assert(Math.abs(vm.runInContext("distanceKm", ctx)({ latitude: 34.63, longitude: 135.61 }, { latitude: 34.69, longitude: 135.50 }) - 12.1) < 0.5, "八尾 → 大阪市 ≈ 12 km");
pass("coordinate move reminder: > 2 km with place-bound sources only");

// A second location (what 添加天气地点 creates) and the environment name.
draft[BRIEF].weather.locations.push({ id: "place-9", role: "other", location: "京都府京都市", display_area: "京都", nearby_reference: [], latitude: 35.01, longitude: 135.77, forecast_sources: [{ type: "open_meteo" }], search_queries: ["京都市 天気"] });
vm.runInContext("writeSetting(defMap().envName, '环境测试名')", ctx);
const changed = Object.values(defs()).filter(d => vm.runInContext("isChanged", ctx)(d)).map(d => d.id).sort();
assert(JSON.stringify(changed) === JSON.stringify(["envName", "loc:" + loc0().id + ":warning_sources", "weatherLocations"].sort()), "changes are counted per setting, not per location field: " + changed.join(", "));
const errors = E.validateConfig(draft[BRIEF], BRIEF).filter(i => i.severity === "error");
assert(errors.length === 0, "the draft is valid: " + errors.map(i => i.rule).join(", "));

const plan = E.planWrites(wsModel, { [BRIEF]: E.diffValues(orig[BRIEF], draft[BRIEF]) });
const active = orig[BRIEF].profile.id;
assert(plan.map(p => p.rel).sort().join("|") === [BRIEF, "profiles/" + active + "/" + BRIEF].sort().join("|"), "profile fields go to the canonical config and the active snapshot only: " + plan.map(p => p.rel).join(", "));
for (const p of plan) fs.writeFileSync(path.join(ws, p.rel), p.newText, "utf8");
pass("new location + environment name planned to canonical and active snapshot only; written to the workspace");
