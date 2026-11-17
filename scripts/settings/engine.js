// Daily Brief settings — config engine (Issue #18).
//
// Pure functions carried over from the Phase 1 panel: JSON value spans,
// minimal-diff text edits, the rule engine (mirrored by
// scripts/validate-config.ps1) and the write planner that keeps
// config/profiles/<id>/ snapshots in step with the canonicals.
// No DOM, no I/O: the browser UI (app.js) and tests/test-settings-engine.ps1
// (via Node) both load this file.
"use strict";
(function (root) {

function createConfigEngine(RULES) {
  const CANONICAL_FILES = Object.keys(RULES.files);
  function isObj(v) { return v !== null && typeof v === "object" && !Array.isArray(v); }
  function clone(v) { return v === undefined ? undefined : JSON.parse(JSON.stringify(v)); }
  function deepEqual(a, b) {
    if (a === b) return true;
    if (Array.isArray(a)) return Array.isArray(b) && a.length === b.length && a.every((x, i) => deepEqual(x, b[i]));
    if (isObj(a)) {
      if (!isObj(b)) return false;
      const ka = Object.keys(a), kb = Object.keys(b);
      return ka.length === kb.length && ka.every(k => Object.prototype.hasOwnProperty.call(b, k) && deepEqual(a[k], b[k]));
    }
    return false;
  }
  function pathKey(path) { return JSON.stringify(path); }
  function pathLabel(path) {
    let s = "";
    for (const p of path) s += typeof p === "number" ? "[" + p + "]" : (s ? "." : "") + p;
    return s || "(根)";
  }
  function hasPath(obj, path) {
    let cur = obj;
    for (const p of path) {
      if (typeof p === "number") { if (!Array.isArray(cur) || p >= cur.length) return false; cur = cur[p]; }
      else { if (!isObj(cur) || !Object.prototype.hasOwnProperty.call(cur, p)) return false; cur = cur[p]; }
    }
    return true;
  }
  function getPath(obj, path) { let cur = obj; for (const p of path) cur = cur == null ? undefined : cur[p]; return cur; }
  function setPath(obj, path, value) {
    if (!path.length) return value;
    let cur = obj;
    for (let i = 0; i < path.length - 1; i++) cur = cur[path[i]];
    cur[path[path.length - 1]] = value;
    return obj;
  }
  function isPrefix(prefix, path) { return prefix.length <= path.length && prefix.every((p, i) => p === path[i]); }

  // Recursive-descent JSON parser that records the [start, end) text span of
  // every value, keyed by pathKey(path). JSON.parse stays the authority for the
  // value itself; this parser only locates spans.
  function parseSpans(text) {
    const spans = new Map();
    let i = 0;
    const ws = () => { while (i < text.length && " \t\r\n".includes(text[i])) i++; };
    const fail = (msg) => {
      const before = text.slice(0, i);
      const line = before.split("\n").length, col = i - before.lastIndexOf("\n");
      throw new Error(msg + "（第 " + line + " 行第 " + col + " 列）");
    };
    function str() {
      const start = i; i++;
      while (i < text.length && text[i] !== '"') { if (text[i] === "\\") i++; i++; }
      if (i >= text.length) fail("字符串未闭合");
      i++;
      return JSON.parse(text.slice(start, i));
    }
    function value(path) {
      ws();
      const start = i, c = text[i];
      if (c === "{") {
        i++; ws();
        if (text[i] === "}") i++;
        else for (;;) {
          ws(); if (text[i] !== '"') fail("这里应为属性名");
          const key = str(); ws();
          if (text[i] !== ":") fail("这里应为冒号");
          i++; value(path.concat([key])); ws();
          if (text[i] === ",") { i++; continue; }
          if (text[i] === "}") { i++; break; }
          fail("这里应为逗号或 }");
        }
      } else if (c === "[") {
        i++; ws();
        if (text[i] === "]") i++;
        else for (let n = 0; ; n++) {
          value(path.concat([n])); ws();
          if (text[i] === ",") { i++; continue; }
          if (text[i] === "]") { i++; break; }
          fail("这里应为逗号或 ]");
        }
      } else if (c === '"') str();
      else {
        const m = /^(?:-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?|true|false|null)/.exec(text.slice(i, i + 64));
        if (!m) fail("无法识别的值");
        i += m[0].length;
      }
      spans.set(pathKey(path), { start, end: i });
    }
    value([]); ws();
    if (i !== text.length) fail("JSON 结束后还有多余内容");
    return spans;
  }

  // Parse with a precise, user-facing error message. Never returns a partial value.
  function parseJsonStrict(text, fileLabel) {
    let value;
    try { value = JSON.parse(text); }
    catch (e) {
      try { parseSpans(text); } catch (e2) { throw new Error(fileLabel + " 不是合法 JSON：" + e2.message); }
      throw new Error(fileLabel + " 不是合法 JSON：" + e.message);
    }
    return value;
  }

  function detectFormat(text) {
    const eol = text.includes("\r\n") ? "\r\n" : "\n";
    const m = /\n([ \t]+)\S/.exec(text);
    return { eol, indent: m ? m[1] : "  " };
  }
  function serializeInline(v) {
    if (Array.isArray(v)) return "[" + v.map(serializeInline).join(", ") + "]";
    if (isObj(v)) return "{" + Object.keys(v).map(k => JSON.stringify(k) + ": " + serializeInline(v[k])).join(", ") + "}";
    return JSON.stringify(v);
  }
  // Serialize a replacement value so it blends into the surrounding text: a
  // value that was on one line stays inline; a multi-line value is indented
  // relative to the line it starts on, with the file's indent unit and EOL.
  function serializeAt(text, span, value) {
    if (!isObj(value) && !Array.isArray(value)) return JSON.stringify(value);
    const original = text.slice(span.start, span.end);
    if (!/[\r\n]/.test(original)) return serializeInline(value);
    const fmt = detectFormat(text);
    const lineStart = text.lastIndexOf("\n", span.start - 1) + 1;
    const base = /^[ \t]*/.exec(text.slice(lineStart))[0];
    return JSON.stringify(value, null, fmt.indent).split("\n").join(fmt.eol + base);
  }
  function applyEdit(text, path, value) {
    const span = parseSpans(text).get(pathKey(path));
    if (!span) throw new Error("找不到字段 " + pathLabel(path));
    return text.slice(0, span.start) + serializeAt(text, span, value) + text.slice(span.end);
  }

  // Minimal set of edits turning `a` into `b`: recurse while the shape (object
  // key set / array length) is unchanged, otherwise replace the whole subtree.
  function diffValues(a, b, path, out) {
    path = path || []; out = out || [];
    if (isObj(a) && isObj(b)) {
      const ka = Object.keys(a), kb = Object.keys(b);
      if (ka.length === kb.length && ka.every(k => Object.prototype.hasOwnProperty.call(b, k))) {
        for (const k of ka) diffValues(a[k], b[k], path.concat([k]), out);
        return out;
      }
    } else if (Array.isArray(a) && Array.isArray(b) && a.length === b.length) {
      a.forEach((x, n) => diffValues(x, b[n], path.concat([n]), out));
      return out;
    }
    if (!deepEqual(a, b)) out.push({ path, value: clone(b), old: clone(a) });
    return out;
  }

  const PROFILE_PATHS = RULES.profile_paths.map(p => p.split("."));
  function isProfilePath(path) { return PROFILE_PATHS.some(p => isPrefix(p, path)); }
  function containsProfilePath(path) { return PROFILE_PATHS.some(p => isPrefix(path, p) && p.length > path.length); }

  // ===================================================================
  // 2. Rule engine (mirrored by scripts/validate-config.ps1)
  // ===================================================================

  function tokenize(pathStr) {
    const tokens = [];
    for (const part of pathStr.split(".")) {
      const m = /^([^\[]*)((?:\[\d*\])*)$/.exec(part);
      if (m[1]) tokens.push(m[1]);
      for (const b of m[2].match(/\[\d*\]/g) || []) tokens.push(b === "[]" ? "[]" : Number(b.slice(1, -1)));
    }
    return tokens;
  }
  // Resolve a rule path to concrete matches. A missing *named* member yields a
  // match with exists=false (so "required" can report it); wildcards over
  // missing containers yield nothing (the container's own rule reports it).
  function resolve(root, pathStr) {
    let cur = [{ path: [], value: root, exists: true }];
    for (const t of tokenize(pathStr)) {
      const next = [];
      for (const m of cur) {
        if (!m.exists) continue;
        if (t === "[]") { if (Array.isArray(m.value)) m.value.forEach((v, n) => next.push({ path: m.path.concat([n]), value: v, exists: true })); }
        else if (t === "*") { if (isObj(m.value)) for (const k of Object.keys(m.value)) next.push({ path: m.path.concat([k]), value: m.value[k], exists: true }); }
        else if (typeof t === "number") {
          if (Array.isArray(m.value)) next.push(t < m.value.length ? { path: m.path.concat([t]), value: m.value[t], exists: true } : { path: m.path.concat([t]), exists: false });
        } else if (isObj(m.value)) {
          next.push(Object.prototype.hasOwnProperty.call(m.value, t) ? { path: m.path.concat([t]), value: m.value[t], exists: true } : { path: m.path.concat([t]), exists: false });
        } else if (m.value === undefined || m.value === null) {
          next.push({ path: m.path.concat([t]), exists: false });
        }
      }
      cur = next;
    }
    return cur;
  }
  function typeName(v) {
    if (v === null) return "null";
    if (Array.isArray(v)) return "array";
    if (typeof v === "number") return Number.isInteger(v) ? "integer" : "number";
    return typeof v;
  }
  const TYPE_LABEL = { string: "字符串", integer: "整数", number: "数字", boolean: "布尔值 true/false", array: "数组", object: "对象", null: "null" };
  function typeOk(v, t) {
    const actual = typeName(v);
    return t.split("|").some(x => x === actual || (x === "number" && actual === "integer"));
  }
  function fmtVal(v) { const s = JSON.stringify(v); return s && s.length > 60 ? s.slice(0, 57) + "…" : s; }
  function isValidIanaZone(z) { try { new Intl.DateTimeFormat("en-US", { timeZone: z }); return true; } catch (e) { return false; } }

  function evalExpr(root, expr) {
    if (typeof expr === "number") return expr;
    if (typeof expr === "string") {
      const m = resolve(root, expr);
      return m.length === 1 && m[0].exists && typeof m[0].value === "number" ? m[0].value : undefined;
    }
    const op = expr.sum ? "sum" : "mul";
    const parts = expr[op].map(e => evalExpr(root, e));
    if (parts.some(p => p === undefined)) return undefined;
    return parts.reduce((acc, x) => op === "sum" ? acc + x : acc * x, op === "sum" ? 0 : 1);
  }
  function exprLabel(expr) {
    if (typeof expr !== "object") return String(expr);
    return expr.sum ? expr.sum.map(exprLabel).join(" + ") : expr.mul.map(exprLabel).join(" × ");
  }
  function exprPath(expr) {
    if (typeof expr === "string") return tokenize(expr).filter(t => t !== "[]" && t !== "*");
    if (typeof expr === "object") { for (const e of (expr.sum || expr.mul)) { const p = exprPath(e); if (p) return p; } }
    return null;
  }

  function regexFrom(spec) { return new RegExp(spec.pattern, spec.flags || ""); }

  function walkStrings(v, path, cb) {
    if (typeof v === "string") cb(path, v);
    else if (Array.isArray(v)) v.forEach((x, n) => walkStrings(x, path.concat([n]), cb));
    else if (isObj(v)) for (const k of Object.keys(v)) { cb(path.concat([k]), k, true); walkStrings(v[k], path.concat([k]), cb); }
  }

  function ruleSetsFor(fileName) {
    const f = RULES.files[fileName];
    return f ? f.rule_sets : null;
  }

  // Returns [{severity, rule, path:[...], message}]
  function validateConfig(root, fileName) {
    const issues = [];
    const add = (rule, path, message, severity) => issues.push({ severity: severity || rule.severity || "error", rule: rule.id, path, message });
    if (!isObj(root)) { issues.push({ severity: "error", rule: "root-object", path: [], message: "配置文件顶层必须是 JSON 对象。" }); return issues; }
    const sets = ruleSetsFor(fileName);
    if (!sets) { issues.push({ severity: "error", rule: "unknown-file", path: [], message: "未知的配置文件名：" + fileName }); return issues; }
    for (const setName of sets) for (const rule of RULES.rule_sets[setName]) {
      if (rule.kind === "type") {
        for (const m of resolve(root, rule.path)) {
          if (!m.exists) { if (!rule.optional) add(rule, m.path, "缺少必填字段 " + pathLabel(m.path) + "。"); continue; }
          const v = m.value, where = pathLabel(m.path);
          if (!typeOk(v, rule.type)) { add(rule, m.path, where + " 必须是" + rule.type.split("|").map(t => TYPE_LABEL[t]).join(" 或 ") + "（当前是" + TYPE_LABEL[typeName(v)] + " " + fmtVal(v) + "）。"); continue; }
          if (typeof v === "string") {
            if (rule.nonBlank && v.trim() === "") add(rule, m.path, where + " 不能为空或只含空白。");
            else if (rule.enum && !rule.enum.includes(v)) add(rule, m.path, where + " 只能是 " + rule.enum.join(" / ") + "（当前 " + fmtVal(v) + "）。");
            else if (rule.pattern && !new RegExp(rule.pattern).test(v)) add(rule, m.path, where + " 格式不正确（当前 " + fmtVal(v) + "，要求匹配 " + rule.pattern + "）。");
            else if (rule.timezone === "iana" && !isValidIanaZone(v)) add(rule, m.path, where + " 不是有效的 IANA 时区（如 Asia/Tokyo）：" + fmtVal(v) + "。");
          }
          if (typeof v === "number") {
            if (rule.min !== undefined && (rule.exclusiveMin ? v <= rule.min : v < rule.min)) add(rule, m.path, where + " 必须" + (rule.exclusiveMin ? "大于 " : "≥ ") + rule.min + "（当前 " + v + "）。");
            if (rule.max !== undefined && v > rule.max) add(rule, m.path, where + " 必须 ≤ " + rule.max + "（当前 " + v + "）。");
          }
          if (Array.isArray(v)) {
            if (rule.minItems !== undefined && v.length < rule.minItems) add(rule, m.path, where + " 至少需要 " + rule.minItems + " 项（当前 " + v.length + " 项）。");
            if (rule.maxItems !== undefined && v.length > rule.maxItems) add(rule, m.path, where + " 最多 " + rule.maxItems + " 项（当前 " + v.length + " 项）。");
          }
        }
      } else if (rule.kind === "compare") {
        const l = evalExpr(root, rule.left), r = evalExpr(root, rule.right);
        if (l === undefined || r === undefined) continue;
        const ok = { "<": l < r, "<=": l <= r, "==": l === r, ">=": l >= r, ">": l > r }[rule.op];
        if (!ok) add(rule, exprPath(rule.left) || [], (rule.message || (exprLabel(rule.left) + " " + rule.op + " " + exprLabel(rule.right) + " 不成立。")) + "（当前 " + l + " vs " + r + "）");
      } else if (rule.kind === "unique") {
        const seen = new Map();
        for (const m of resolve(root, rule.path)) {
          if (!m.exists || typeof m.value !== "string") continue;
          if (seen.has(m.value)) add(rule, m.path, pathLabel(m.path) + " 与 " + pathLabel(seen.get(m.value)) + " 重复：" + fmtVal(m.value) + "。");
          else seen.set(m.value, m.path);
        }
      } else if (rule.kind === "subsetOf") {
        const allowed = new Set(resolve(root, rule.of).filter(m => m.exists).map(m => m.value));
        for (const m of resolve(root, rule.path)) if (m.exists && !allowed.has(m.value)) add(rule, m.path, (rule.message || pathLabel(m.path) + " 不在允许的集合中。") + "（" + fmtVal(m.value) + "）");
      } else if (rule.kind === "keyOf") {
        const ms = resolve(root, rule.path), objs = resolve(root, rule.object);
        if (ms.length !== 1 || !ms[0].exists || typeof ms[0].value !== "string" || objs.length !== 1 || !isObj(objs[0].value)) continue;
        const target = objs[0].value[ms[0].value];
        if (!Object.prototype.hasOwnProperty.call(objs[0].value, ms[0].value) || (rule.requireTrue && !(isObj(target) && target[rule.requireTrue] === true)))
          add(rule, ms[0].path, (rule.message || pathLabel(ms[0].path) + " 必须是 " + rule.object + " 的键。") + "（当前 " + fmtVal(ms[0].value) + "，可选：" + Object.keys(objs[0].value).join(" / ") + "）");
      } else if (rule.kind === "requiredWhen") {
        // Objects whose when.key equals when.equals must carry every require field (nonblank).
        for (const m of resolve(root, rule.path)) {
          if (!m.exists || !isObj(m.value) || m.value[rule.when.key] !== rule.when.equals) continue;
          for (const req of rule.require) {
            const v = m.value[req];
            if (v === undefined || v === null || (typeof v === "string" && v.trim() === ""))
              add(rule, m.path.concat([req]), pathLabel(m.path) + " 的 " + rule.when.key + "=" + rule.when.equals + " 时必须填写 " + req + "。");
          }
        }
      } else if (rule.kind === "recapOrder") {
        const c = root.recap;
        const mins = s => /^([01][0-9]|2[0-3]):[0-5][0-9]$/.test(s) ? Number(s.slice(0,2))*60+Number(s.slice(3)) : undefined;
        // Issue #45: the derived deadline exists only when both tasks are
        // enabled and run automatically (trigger absent = "scheduled").
        const auto = t => t.enabled === true && (t.trigger === undefined || t.trigger === "scheduled");
        if (c && c.monthly && c.monthly.schedule && c.archive && c.archive.schedule && auto(c.monthly) && auto(c.archive)) {
          const m=mins(c.monthly.schedule.time), a=mins(c.archive.schedule.time);
          if(m!==undefined && a!==undefined && m>=a-10) add(rule, tokenize(rule.path), rule.message);
        }
      } else if (rule.kind === "ascendingTimes") {
        const mins = rule.paths.map(p => {
          const ms = resolve(root, p);
          const m = ms.length === 1 && ms[0].exists && typeof ms[0].value === "string" ? /^([01][0-9]|2[0-3]):([0-5][0-9])$/.exec(ms[0].value) : null;
          return m ? Number(m[1]) * 60 + Number(m[2]) : undefined;
        });
        if (mins.some(x => x === undefined)) continue;
        for (let n = 1; n < mins.length; n++) {
          if (mins[n] <= mins[n - 1]) { add(rule, tokenize(rule.paths[n]), rule.message + "（" + rule.paths[n - 1] + " 与 " + rule.paths[n] + "）"); break; }
        }
      } else if (rule.kind === "removed") {
        // A field that was replaced: still present = an error naming the replacement.
        for (const m of resolve(root, rule.path)) if (m.exists) add(rule, m.path, pathLabel(m.path) + " 已停用：" + rule.message);
      } else if (rule.kind === "noMachinePaths") {
        const pats = RULES.machine_path_patterns.map(p => ({ re: regexFrom(p), label: p.label }));
        walkStrings(root, [], (path, s, isKey) => {
          if (isKey) return;
          for (const p of pats) if (p.re.test(s)) { add(rule, path, pathLabel(path) + " 含有" + p.label + "（" + fmtVal(s) + "）。共享配置不得包含机器路径；机器路径只属于 runtime.local.json（scripts/init-runtime.ps1）。"); break; }
        });
      } else if (rule.kind === "noSecretKeys") {
        const re = regexFrom(RULES.forbidden_key_pattern);
        walkStrings(root, [], (path, s, isKey) => {
          if (isKey && re.test(s)) add(rule, path, "字段名 " + pathLabel(path) + " 看起来像密钥 / 凭据。配置文件不得保存 secret；请使用环境变量或凭据管理器。");
        });
      }
    }
    return issues;
  }

  // Workspace checks (canonical ↔ snapshot byte equality, shared-field drift,
  // cross-file agreement) run server-side in scripts/validate-config.ps1, which
  // settings-server.ps1 calls on load, before every write and after it.

  // Plan which files each canonical edit is written to.
  function planWrites(ws, edits) {
    // edits[name] = [{path, value, old}]
    const plan = [];
    for (const name of Object.keys(edits)) {
      const list = edits[name];
      if (!list.length) continue;
      const f = ws.files[name];
      const activeId = getPath(f.canonical.value, ["profile", "id"]);
      const targets = [{ rel: name, entry: f.canonical, edits: [] }];
      for (const id of Object.keys(f.snapshots).sort()) targets.push({ rel: "profiles/" + id + "/" + name, entry: f.snapshots[id], edits: [], profileId: id });
      for (const e of list) {
        if (containsProfilePath(e.path)) throw new Error("修改 " + pathLabel(e.path) + " 会同时涉及共享字段与 Profile 字段，无法安全写入。");
        const profileOnly = isProfilePath(e.path);
        for (const t of targets) {
          if (t.profileId && profileOnly && t.profileId !== activeId) continue;
          if (t.profileId && (!hasPath(t.entry.value, e.path) || !deepEqual(getPath(t.entry.value, e.path), e.old)))
            throw new Error("config/" + t.rel + " 中 " + pathLabel(e.path) + " 的当前值与 canonical 不同，为避免覆盖他人修改，已停止保存。");
          t.edits.push(e);
        }
      }
      for (const t of targets) {
        if (!t.edits.length) continue;
        let text = t.entry.text;
        for (const e of t.edits) text = applyEdit(text, e.path, e.value);
        const expected = clone(t.entry.value);
        for (const e of t.edits) setPath(expected, e.path, clone(e.value));
        const reparsed = parseJsonStrict(text, "config/" + t.rel + "（待写入）");
        if (!deepEqual(reparsed, expected)) throw new Error("内部校验失败：config/" + t.rel + " 的生成结果与预期不一致，已停止保存。");
        plan.push({ rel: t.rel, entry: t.entry, newText: text, edits: t.edits, scope: t.profileId ? "profile:" + t.profileId : "canonical" });
      }
    }
    return plan;
  }

  // Config authority (config-rules.json "preferences"): the canonical files a
  // registered preference lives in. A setting must be written to all of them
  // (validate-config rejects differing copies). Unregistered paths: null.
  function preferenceFiles(pathStr) {
    const reg = RULES.preferences;
    if (!reg) return null;
    const item = reg.items.find(i => i.id === pathStr);
    return item ? (item.files || reg.default_files).slice() : null;
  }

  // A preference the settings window may offer as a control: registered,
  // user_facing, and not marked window=false. Anything else is not a setting
  // (the window must never show a control the run does not follow).
  function windowPreference(pathStr) {
    const reg = RULES.preferences;
    const item = reg && reg.items.find(i => i.id === pathStr);
    if (!item || item.user_facing !== true || item.window === false) return null;
    return { id: item.id, label: item.label, files: (item.files || reg.default_files).slice(), linked: (item.linked || []).slice(), default: clone(item.default), insertAfter: item.insert_after };
  }
  function windowPreferenceIds() {
    const reg = RULES.preferences;
    return reg ? reg.items.filter(i => i.user_facing === true && i.window !== false).map(i => i.id) : [];
  }

  // Write a preference into a draft config: the value at its path and, if the
  // registry links other paths to it, the same value there. Paths missing from
  // this file are skipped (the registry says which files carry the key).
  // A key with a registry default may be absent; when it is added, it lands
  // right after its "insert_after" sibling so the file stays readable.
  function setPreference(draft, pathStr, value) {
    const p = windowPreference(pathStr);
    if (!p) throw new Error("不是设置窗口可修改的偏好：" + pathStr);
    for (const target of [pathStr].concat(p.linked)) {
      const path = target.split(".");
      const parent = getPath(draft, path.slice(0, -1));
      if (parent == null || typeof parent !== "object" || Array.isArray(parent)) continue;
      const key = path[path.length - 1];
      if (!Object.prototype.hasOwnProperty.call(parent, key) && p.insertAfter && Object.prototype.hasOwnProperty.call(parent, p.insertAfter)) {
        const entries = Object.entries(parent);
        for (const k of Object.keys(parent)) delete parent[k];
        for (const [k, v] of entries) { parent[k] = v; if (k === p.insertAfter) parent[key] = clone(value); }
      } else parent[key] = clone(value);
    }
    return draft;
  }

  return { RULES, CANONICAL_FILES, parseSpans, parseJsonStrict, applyEdit, diffValues, validateConfig, planWrites, preferenceFiles, windowPreference, windowPreferenceIds, setPreference, isProfilePath, containsProfilePath, getPath, setPath, hasPath, deepEqual, clone, pathLabel };
}

// ---------------------------------------------------------------------
// Email subject helpers (UI preview only; production formats the subject
// in send-if-ready.ps1 with .NET DateTime.ToString(email.subject_format)).
// Dates are plain {y, m, d} so the preview never depends on the browser's
// own timezone.
// ---------------------------------------------------------------------

// Calendar date "now" in an IANA timezone (the active profile's timezone),
// i.e. the date the Daily Brief run would use.
function todayInZone(tz, nowMs) {
  const parts = new Intl.DateTimeFormat("en-US", { timeZone: tz, year: "numeric", month: "2-digit", day: "2-digit" }).formatToParts(new Date(nowMs == null ? Date.now() : nowMs));
  const get = (t) => Number((parts.find(p => p.type === t) || {}).value);
  return { y: get("year"), m: get("month"), d: get("day") };
}

// .NET custom date format -> text, for the subset the subject uses
// (y / M / d, quoted literals, backslash escapes).
function formatNetDate(fmt, date) {
  const p2 = (n) => String(n).padStart(2, "0");
  let out = "";
  for (let i = 0; i < fmt.length;) {
    const rest = fmt.slice(i);
    if (rest[0] === "'" || rest[0] === '"') {
      const q = rest[0]; let j = 1, lit = "";
      while (j < rest.length && rest[j] !== q) { if (rest[j] === "\\" && j + 1 < rest.length) j++; lit += rest[j]; j++; }
      out += lit; i += j + 1; continue;
    }
    if (rest[0] === "\\" && rest.length > 1) { out += rest[1]; i += 2; continue; }
    let m;
    if ((m = /^y+/.exec(rest))) { out += m[0].length <= 2 ? p2(date.y % 100) : String(date.y).padStart(m[0].length, "0"); i += m[0].length; continue; }
    if ((m = /^M+/.exec(rest))) { out += m[0].length === 1 ? date.m : p2(date.m); i += m[0].length; continue; }
    if ((m = /^d+/.exec(rest)) && m[0].length <= 2) { out += m[0].length === 1 ? date.d : p2(date.d); i += m[0].length; continue; }
    out += rest[0]; i++;
  }
  return out;
}

// Email subject = title text + date, in either order.
const DATE_STYLES = [
  { id: "full", fmt: "yyyy年MM月dd日" },
  { id: "iso", fmt: "yyyy-MM-dd" },
  { id: "short", fmt: "M月d日" }
];
function quoteLiteral(s) { return /[A-Za-z\\'"%:/]/.test(s) ? "'" + s.replace(/\\/g, "\\\\").replace(/'/g, "\\'") + "'" : s; }
function unquoteLiteral(s) { const m = /^'((?:[^'\\]|\\.)*)'$/.exec(s); return m ? m[1].replace(/\\(.)/g, "$1") : s; }
function buildSubject(m) {
  const style = DATE_STYLES.find(s => s.id === m.style) || DATE_STYLES[0];
  const lit = quoteLiteral(m.text.trim());
  return m.pos === "before" ? style.fmt + " " + lit : lit + " " + style.fmt;
}
function parseSubject(fmt) {
  for (const s of DATE_STYLES) {
    for (const pos of ["before", "after"]) {
      let raw = null;
      if (pos === "before" && fmt.startsWith(s.fmt + " ")) raw = fmt.slice(s.fmt.length + 1);
      if (pos === "after" && fmt.endsWith(" " + s.fmt)) raw = fmt.slice(0, -s.fmt.length - 1);
      if (raw == null) continue;
      const m = { text: unquoteLiteral(raw), style: s.id, pos };
      if (m.text.trim() && buildSubject(m) === fmt) return m;
    }
  }
  return null;
}

const subjectTools = { todayInZone, formatNetDate, DATE_STYLES, buildSubject, parseSubject };

// ---------------------------------------------------------------------
// Whether the window may save or switch profiles right now (UI gate; the
// server re-validates on every write regardless).
//
// Fail closed on config/: the window manages config/, so writes wait until
// validate-config has confirmed it is consistent ("ok"); "error", "unknown",
// a failed health request and a check still in progress all block.
// Machine-runtime visibility (health.runtime.core / sender) is deliberately
// NOT part of the gate: it says what this settings process can see of
// runtime.local.json, not whether config/ is safe to edit.
// ---------------------------------------------------------------------
function settingsGate(s) {
  if (s.loadError) return { blocked: true, reason: "load_error" };
  if (s.busy) return { blocked: true, reason: "busy" };
  if (s.staleExternal) return { blocked: true, reason: "stale" };
  if (s.runWindow && s.runWindow.inWindow) return { blocked: true, reason: "run_window" };
  const h = s.health;
  if (!h) return { blocked: true, reason: "config_checking" };
  const cfg = h.error ? null : h.config;
  if (cfg && cfg.status === "ok") return { blocked: false, reason: "" };
  return { blocked: true, reason: cfg && cfg.status === "error" ? "config_error" : "config_unknown" };
}

if (typeof module !== "undefined" && module.exports) module.exports = { createConfigEngine, subjectTools, settingsGate };
else { root.createConfigEngine = createConfigEngine; root.subjectTools = subjectTools; root.settingsGate = settingsGate; }

})(typeof window !== "undefined" ? window : globalThis);
