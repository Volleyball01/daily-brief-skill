"use strict";
const fs = require("fs"), path = require("path"), assert = require("assert/strict");
const repo = path.resolve(__dirname, ".."), scratch = process.argv[2];
const { createConfigEngine } = require("../scripts/settings/engine.js");
const H = require("../scripts/settings/handoff.js");
const rules = JSON.parse(fs.readFileSync(path.join(repo, "scripts/settings/config-rules.json"), "utf8"));
const E = createConfigEngine(rules), name = "daily-brief.config.json";
const read = rel => { const text = fs.readFileSync(path.join(repo, "examples/config", rel), "utf8"); return { text, value: JSON.parse(text) }; };
const profiles = fs.readdirSync(path.join(repo, "examples/config/profiles")).filter(x => !x.startsWith("."));
const ws = { files: { [name]: { canonical: read(name), snapshots: Object.fromEntries(profiles.map(id => [id, read("profiles/" + id + "/" + name)])) } } };
const original = ws.files[name].canonical.value;
const errors = c => E.validateConfig(c, name).filter(x => x.severity === "error");
assert.equal(Object.keys(rules.files).length, 1);
assert(!fs.existsSync(path.join(repo, "config/daily-runtime.config.json")));
for (const id of profiles) assert.deepEqual(fs.readdirSync(path.join(repo, "examples/config/profiles", id)), [name]);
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
  // Issue #45: a disabled archive derives no monthly deadline.
  ["archive-disabled-no-deadline", c => { c.recap.archive.enabled = false; c.recap.monthly.schedule.time = "02:00"; }, true],
  ["weekly-disabled", c => { c.recap.weekly.enabled = false; }, true],
  ["monthly-disabled", c => { c.recap.monthly.enabled = false; }, true],
  ["invalid-weekday", c => { c.recap.weekly.schedule.weekday = "Monday"; }, false, "recap.weekly-day"],
  // Issue #45: trigger. Absent = scheduled; unknown values fail closed.
  ["trigger-absent-default", c => { for (const k of ["weekly", "monthly", "archive"]) delete c.recap[k].trigger; }, true],
  ["trigger-explicit-scheduled", c => { for (const k of ["weekly", "monthly", "archive"]) c.recap[k].trigger = "scheduled"; }, true],
  ["trigger-all-reminder", c => { for (const k of ["weekly", "monthly", "archive"]) c.recap[k].trigger = "reminder"; }, true],
  ["trigger-unknown-weekly", c => { c.recap.weekly.trigger = "manual"; }, false, "recap.weekly-trigger"],
  ["trigger-null-monthly", c => { c.recap.monthly.trigger = null; }, false, "recap.monthly-trigger"],
  ["trigger-number-archive", c => { c.recap.archive.trigger = 1; }, false, "recap.archive-trigger"],
  ["trigger-case-sensitive", c => { c.recap.archive.trigger = "Reminder"; }, false, "recap.archive-trigger"],
  ["monthly-reminder-no-deadline", c => { c.recap.monthly.trigger = "reminder"; c.recap.monthly.schedule.time = "09:00"; }, true],
  ["monthly-reminder-equal-deadline", c => { c.recap.monthly.trigger = "reminder"; c.recap.monthly.schedule.time = "00:50"; }, true],
  ["monthly-reminder-archive-reminder", c => { c.recap.monthly.trigger = "reminder"; c.recap.archive.trigger = "reminder"; c.recap.monthly.schedule.time = "12:00"; }, true],
  ["monthly-scheduled-explicit-late", c => { c.recap.monthly.trigger = "scheduled"; c.recap.monthly.schedule.time = "01:05"; }, false, "monthly-before-archive"],
  ["archive-reminder-not-a-deadline", c => { c.recap.archive.trigger = "reminder"; c.recap.monthly.schedule.time = "02:00"; }, true],
  ["archive-reminder-equal-time", c => { c.recap.archive.trigger = "reminder"; c.recap.monthly.schedule.time = c.recap.archive.schedule.time; }, true],
  ["both-explicit-scheduled-late", c => { c.recap.monthly.trigger = "scheduled"; c.recap.archive.trigger = "scheduled"; c.recap.monthly.schedule.time = "00:55"; }, false, "monthly-before-archive"],
  ["archive-explicit-scheduled-late", c => { c.recap.archive.trigger = "scheduled"; c.recap.monthly.schedule.time = "01:05"; }, false, "monthly-before-archive"],
  ["archive-disabled-explicit-scheduled", c => { c.recap.archive.enabled = false; c.recap.archive.trigger = "scheduled"; c.recap.monthly.trigger = "scheduled"; c.recap.monthly.schedule.time = "23:00"; }, true],
  ["monthly-scheduled-archive-reminder-ok", c => { c.recap.archive.trigger = "reminder"; c.recap.archive.schedule.time = "09:00"; c.recap.monthly.schedule.time = "00:05"; }, true],
  ["monthly-reminder-archive-disabled", c => { c.recap.monthly.trigger = "reminder"; c.recap.archive.enabled = false; c.recap.monthly.schedule.time = "02:00"; }, true],
  ["monthly-disabled-scheduled-late", c => { c.recap.monthly.enabled = false; c.recap.monthly.trigger = "scheduled"; c.recap.monthly.schedule.time = "02:00"; }, true]
];
for (const [id, mutate, valid, rule] of cases) {
  const c = E.clone(original); mutate(c);
  const found = errors(c);
  assert.equal(found.length === 0, valid, id + JSON.stringify(found));
  if (rule) assert(found.some(x => x.rule === rule), id + " expected " + rule);
  fs.writeFileSync(path.join(scratch, id + ".json"), JSON.stringify(c));
}
// Actual minimal edit planning across grow/shrink/zero, and Profile weather isolation.
const grownSize = original.deep_reading.topic_queries.length + 1;
for (const size of [0, 1, grownSize]) {
  const c = E.clone(original);
  c.deep_reading.topic_queries = size === grownSize ? c.deep_reading.topic_queries.concat([{ topic: "新主题", queries: ["new query"] }]) : c.deep_reading.topic_queries.slice(0, size);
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
// Issue #45: the sync request covers reminder tasks and switching between modes.
{
  const after = E.clone(original.recap); after.weekly.trigger = "reminder"; after.monthly.trigger = "reminder";
  const t = H.scheduleSyncRequest(Object.assign({}, ctx, { recap: after }), { daily: original.schedule, recap: E.clone(original.recap) });
  assert(/每周回顾：启用 · 自动运行 \/ Sunday 21:00 — prompt\/weekly-runtime\.md → 每周回顾：启用 · 提醒我 \/ Sunday 21:00 提醒 — 平台任务执行 prompt\/recap-reminder\.md（weekly）/.test(t), t);
  assert(t.includes("每月归档：启用 · 自动运行") && t.includes("回顾由用户之后手动执行 prompt/monthly-recap.md"));
  assert(!/每月归档：[^\n]*→/.test(t), "an unchanged recap is listed without an arrow");
  assert(t.includes("不要两个都留") && t.includes("不写规则、时区、时刻、数据/工具路径或邮箱") && t.includes("-Stage reminder") && t.includes("只预览"));
  const bad = E.clone(original.recap); bad.archive.trigger = "manual";
  assert(H.scheduleSyncRequest(Object.assign({}, ctx, { recap: bad })).includes("触发方式无效"));
  assert(!/Claude|Codex|ChatGPT|HanaAgent/i.test(t), "sync request stays vendor-neutral");
}
console.log("PASS: config v2 array resizing, topic zero, Profile isolation, " + cases.length + " schema cases and desired/actual handoff");
fs.writeFileSync(path.join(scratch, "cases.json"), JSON.stringify(cases.map(([id, , valid]) => ({ id, valid }))));
