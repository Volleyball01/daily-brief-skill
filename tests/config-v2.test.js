"use strict";
const fs = require("fs"), path = require("path"), assert = require("assert/strict");
const repo = path.resolve(__dirname, ".."), scratch = process.argv[2];
const { createConfigEngine } = require("../scripts/settings/engine.js");
const H = require("../scripts/settings/handoff.js");
const rules = JSON.parse(fs.readFileSync(path.join(repo, "scripts/settings/config-rules.json"), "utf8"));
const E = createConfigEngine(rules), name = "daily-brief.config.json";
const read = rel => { const text = fs.readFileSync(path.join(repo, "config", rel), "utf8"); return { text, value: JSON.parse(text) }; };
const profiles = fs.readdirSync(path.join(repo, "config/profiles")).filter(x => !x.startsWith("."));
const ws = { files: { [name]: { canonical: read(name), snapshots: Object.fromEntries(profiles.map(id => [id, read("profiles/" + id + "/" + name)])) } } };
const original = ws.files[name].canonical.value;
const errors = c => E.validateConfig(c, name).filter(x => x.severity === "error");
assert.equal(Object.keys(rules.files).length, 1);
assert(!fs.existsSync(path.join(repo, "config/daily-runtime.config.json")));
for (const id of profiles) assert.deepEqual(fs.readdirSync(path.join(repo, "config/profiles", id)), [name]);
assert.equal(original.deep_reading.topic_queries.length, 6);
const cases = [
  ["missing-recap", c => { delete c.recap; }, false, "recap-object"],
  ["missing-monthly", c => { delete c.recap.monthly; }, false, "recap.monthly-object"],
  ["missing-archive-schedule", c => { delete c.recap.archive.schedule; }, false, "recap.archive-schedule"],
  ["empty-topics", c => { c.deep_reading.topic_queries = []; c.deep_reading.selection_priority = []; }, true],
  ["empty-all-deep", c => { c.deep_reading.topic_queries = []; c.deep_reading.selection_priority = []; c.deep_reading.discovery_queries = []; }, true],
  ["dangling-priority", c => { c.deep_reading.topic_queries = []; }, false, "deep-selection-priority-in-topics"],
  ["duplicate-topic", c => { c.deep_reading.topic_queries.push(c.deep_reading.topic_queries[0]); }, false, "deep-topic-unique"],
  ["blank-topic-query", c => { c.deep_reading.topic_queries[0].queries = []; }, false, "deep-topic-query-list"],
  ["blank-news-language", c => { c.news.discovery_queries.ja = []; }, false, "news-discovery-ja"],
  ["blank-news-zh", c => { c.news.discovery_queries.zh = []; }, false, "news-discovery-zh"],
  ["blank-news-en", c => { c.news.discovery_queries.en = []; }, false, "news-discovery-en"],
  ["empty-supplement", c => { c.news.supplement_queries.queries = []; }, true],
  ["bad-supplement-language", c => { c.news.supplement_queries.queries[0].lang = "xx"; }, false, "news-supplement-query-lang"],
  ["empty-weather", c => { c.weather.locations[0].search_queries = []; }, false, "weather-location-queries"],
  ["monthly-deadline-equal", c => { c.recap.monthly.schedule.time = "00:50"; }, false, "monthly-before-archive"],
  ["monthly-after-archive", c => { c.recap.monthly.schedule.time = "01:05"; }, false, "monthly-before-archive"],
  ["derived-deadline-moves", c => { c.recap.archive.schedule.time = "02:00"; c.recap.monthly.schedule.time = "01:30"; }, true],
  ["archive-disabled", c => { c.recap.archive.enabled = false; }, true],
  ["deadline-anchor-disabled", c => { c.recap.archive.enabled = false; c.recap.monthly.schedule.time = "02:00"; }, false, "monthly-before-archive"],
  ["weekly-disabled", c => { c.recap.weekly.enabled = false; }, true],
  ["monthly-disabled", c => { c.recap.monthly.enabled = false; }, true],
  ["invalid-weekday", c => { c.recap.weekly.schedule.weekday = "Monday"; }, false, "recap.weekly-day"]
];
for (const [id, mutate, valid, rule] of cases) {
  const c = E.clone(original); mutate(c);
  const found = errors(c);
  assert.equal(found.length === 0, valid, id + JSON.stringify(found));
  if (rule) assert(found.some(x => x.rule === rule), id + " expected " + rule);
  fs.writeFileSync(path.join(scratch, id + ".json"), JSON.stringify(c));
}
// Actual minimal edit planning across grow/shrink/zero, and Profile weather isolation.
for (const size of [0, 1, 7]) {
  const c = E.clone(original);
  c.deep_reading.topic_queries = size === 7 ? c.deep_reading.topic_queries.concat([{ topic: "新主题", queries: ["new query"] }]) : c.deep_reading.topic_queries.slice(0, size);
  c.deep_reading.selection_priority = c.deep_reading.topic_queries.map(x => x.topic);
  const plan = E.planWrites(ws, { [name]: E.diffValues(original, c) });
  assert.equal(plan.length, profiles.length + 1);
  for (const w of plan) { const v = JSON.parse(w.newText); assert.equal(v.deep_reading.topic_queries.length, size); assert.equal(errors(v).length, 0); }
}
{
  const c = E.clone(original); c.weather.locations[0].search_queries.push("scratch weather");
  const plan = E.planWrites(ws, { [name]: E.diffValues(original, c) });
  assert.equal(plan.length, 2);
  assert(plan.every(w => w.rel === name || w.rel === "profiles/" + original.profile.id + "/" + name));
}
const ctx = { schedule: original.schedule, profile: { timezone: original.timezone }, recap: original.recap };
const before = { daily: original.schedule, recap: E.clone(original.recap) }; before.recap.monthly.enabled = false;
const text = H.scheduleSyncRequest(ctx, before);
assert(text.includes("关闭") && text.includes("启用") && text.includes("→") && text.includes("只是声明") && text.includes("先列出"));
assert(text.includes("10 分钟") && text.includes("可选兜底"));
console.log("PASS: config v2 array resizing, topic zero, Profile isolation, " + cases.length + " schema cases and desired/actual handoff");
fs.writeFileSync(path.join(scratch, "cases.json"), JSON.stringify(cases.map(([id, , valid]) => ({ id, valid }))));
