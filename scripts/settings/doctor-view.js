// Daily Brief settings — Environment Doctor view model (Issue #37 Phase C).
//
// Turns a daily-brief/doctor@1 report (scripts/lib/doctor.ps1, served by the
// settings server at /api/doctor) into what the 工程状态 page shows. Pure
// functions, no DOM, no I/O: app.js renders the result, and
// tests/settings-ui.test.js runs it under Node.
//
// Status semantics are the Doctor's, unchanged:
//   ok 正常 · attention 需要注意 · unknown 无法确认 · error 异常
// overall is the worst *required* check (computed by the Doctor); optional
// capabilities are listed separately and never make the page say that Daily
// Brief is broken. Agent tools are facts, not a status.
"use strict";
(function (root) {

const DOCTOR_SCHEMA = "daily-brief/doctor@1";
// Doctor status -> the settings window's level classes (app.css).
const LEVEL = { ok: "ok", attention: "warn", unknown: "unknown", error: "err" };
const RANK = { ok: 0, warn: 1, unknown: 2, err: 3 };
const WORD = { ok: "正常", warn: "需要注意", unknown: "无法确认", err: "异常" };

function isObj(v) { return v !== null && typeof v === "object" && !Array.isArray(v); }

// facts -> readable "key: value" lines for the "技术细节" disclosure.
function factLines(facts, prefix, out) {
  out = out || [];
  if (!isObj(facts)) return out;
  for (const k of Object.keys(facts)) {
    const v = facts[k], key = prefix ? prefix + "." + k : k;
    if (v === null || v === undefined || v === "") continue;
    if (Array.isArray(v)) {
      if (!v.length) continue;
      if (v.every(x => !isObj(x) && !Array.isArray(x))) out.push(key + ": " + v.join(", "));
      else v.forEach((x, i) => { if (isObj(x)) factLines(x, key + "[" + i + "]", out); else out.push(key + "[" + i + "]: " + JSON.stringify(x)); });
    } else if (isObj(v)) factLines(v, key, out);
    else out.push(key + ": " + String(v));
  }
  return out;
}

function checkView(c) {
  const lv = LEVEL[c.status] || "unknown";
  return {
    id: String(c.id || ""),
    title: String(c.title || c.id || ""),
    category: String(c.category || ""),
    required: c.required === true,
    status: String(c.status || "unknown"),
    state: String(c.state || ""),
    lv,
    word: WORD[lv],
    summary: String(c.summary || ""),
    nextStep: c.next_step ? String(c.next_step) : "",
    facts: isObj(c.facts) ? c.facts : {},
    factLines: factLines(c.facts),
    // Something the user may want help with. Agent tools are facts only; an
    // "unknown" without a next step (e.g. web search, which only the running
    // Agent provides, or a check that follows from another one) has nothing
    // for an Agent to fix.
    actionable: lv !== "ok" && c.id !== "agent_tools" && !(lv === "unknown" && !c.next_step)
  };
}

function worst(list) { return list.reduce((acc, c) => (RANK[c.lv] > RANK[acc] ? c.lv : acc), "ok"); }
function countBy(list) {
  const n = { ok: 0, warn: 0, unknown: 0, err: 0 };
  for (const c of list) n[c.lv]++;
  return n;
}

// The page headline. Wording follows the four-level contract: "unknown"
// means this process cannot see something, never "Daily Brief is broken";
// optional findings never raise the headline.
function headline(overall, req, opt) {
  const optNote = opt.warn + opt.unknown + opt.err;
  const tail = optNote ? "另有 " + optNote + " 项可选能力需要留意，不影响运行。" : "";
  switch (overall) {
    case "ok": return { title: "这台电脑可以运行 Daily Brief", text: "运行必需的检查全部正常。" + tail };
    case "warn": return { title: "可以运行，有 " + req.warn + " 项需要注意", text: "Daily Brief 能运行，但下面标出的项目值得看一下。" + tail };
    case "unknown": return { title: "有 " + req.unknown + " 项无法确认" + (req.warn ? "，" + req.warn + " 项需要注意" : ""), text: "「无法确认」表示设置窗口这个进程看不到，不代表 Daily Brief 出了问题。需要确认时，可以让 Agent 在普通终端再检查一次。" + tail };
    default: return { title: "有 " + req.err + " 项运行必需的检查异常", text: "修好之前，Daily Brief 在这台电脑上可能无法正常运行。每项下面写了原因和下一步，也可以复制给 Agent 处理。" + tail };
  }
}

// report: the /api/doctor "report" object. Never throws: anything that is
// not a doctor@1 report becomes an "unknown" view with a reason.
function doctorView(report) {
  if (!isObj(report) || report.schema !== DOCTOR_SCHEMA || !Array.isArray(report.checks)) {
    const why = isObj(report) && report.schema ? "环境检查返回了不认识的格式（" + report.schema + "）。" : "环境检查没有返回可识别的结果。";
    return { valid: false, overall: "unknown", problem: why, required: [], optional: [], agentTools: [], headline: { title: "暂时无法完成环境检查", text: why + "这不代表 Daily Brief 出了问题；可以重新检查，仍不行请让 Agent 协助。" } };
  }
  const all = report.checks.map(checkView);
  const tools = all.find(c => c.id === "agent_tools");
  const required = all.filter(c => c.required);
  const optional = all.filter(c => !c.required && c.id !== "agent_tools");
  // The Doctor computes overall; fall back to our own reduction only if the
  // field is missing (both use required checks only).
  const overall = LEVEL[report.overall] || worst(required);
  const req = countBy(required), opt = countBy(optional);
  const ctx = isObj(report.context) ? report.context : {};
  return {
    valid: true,
    overall,
    overallWord: WORD[overall],
    generatedAt: String(report.generated_at || ""),
    skillRoot: String(report.skill_root || ""),
    context: {
      platform: String(ctx.platform || ""),
      packaged: String(ctx.packaged || ""),
      simulated: ctx.simulated_roots === true,
      runtimePath: String(ctx.runtime_path || ""),
      runtimeSource: String(ctx.runtime_source || "")
    },
    required, optional,
    requiredCounts: req, optionalCounts: opt,
    agentTools: tools && isObj(tools.facts) && Array.isArray(tools.facts.tools)
      ? tools.facts.tools.map(t => ({ label: String(t.label || t.id), state: String(t.state || "unknown") }))
      : [],
    check: (id) => all.find(c => c.id === id) || null,
    platformFacts: (function () { const p = all.find(c => c.id === "platform"); return p ? p.facts : {}; })(),
    shellFacts: (function () { const p = all.find(c => c.id === "shell"); return p ? p.facts : {}; })(),
    headline: headline(overall, req, opt)
  };
}

const doctorTools = { DOCTOR_SCHEMA, LEVEL, WORD, RANK, doctorView, factLines };

if (typeof module !== "undefined" && module.exports) module.exports = doctorTools;
else root.doctorTools = doctorTools;

})(typeof window !== "undefined" ? window : globalThis);
