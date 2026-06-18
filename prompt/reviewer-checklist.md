# Reviewer Checklist — Daily Brief

轻量审查指南。输出必须为 `PASS` / `FIX` / `FAIL`。

## 检查项

### 1. 日期与地点
- 标题日期 = 今天 JST？标题星期正确？
- 天气地点 = 大阪府八尾市？
- **P0**: 日期/地点错误。**P1**: 星期错误。

### 2. Claim-Source Alignment
- 每条新闻和深度阅读的正文是否有对应的来源链接支持？
- 来源打开的最终页面是否确实支持简报中的 claim？
- **P0**: 核心 claim 无来源支持 / 来源页面不支持 claim。**P1**: 部分 claim 来源薄弱。

### 3. Source Freshness
- 新闻是否为今天或允许的窗口内？
- 深度阅读是否在 `freshness_days` 内（或标明 evergreen）？
- **P0**: 新闻已过期且未注明。**P1**: 深度阅读过时且未说明。

### 4. Source Credibility
- 来源是否为配置的 `preferred_sources` 或同等可信来源？
- 是否使用了聚合站、内容农场、不明转载站？
- **P0**: 来源于 `avoid_sources`。**P1**: 来源可信度存疑。

### 5. Link Preservation
- 每条新闻和深度阅读都有可访问的 URL？
- 链接格式为 `[text](url)`？
- **P0**: 缺少核心链接。**P1**: 链接格式错误。

### 6. Hallucination Risk
- 所有数据、数字、事实是否可从来源验证？
- 是否存在夸大、推测或来源范围外的结论？
- **P0**: 存在事实幻觉 / 编造数据。**P1**: 推测性表述无来源支撑。

### 7. Structure & Readability
- 是否包含全部规定栏目（天气/要闻/值得读/今日寄语/自检）？
- 有无残留占位符、HTML注释、AI过程文字？
- **P0**: 缺少整段栏目。**P1**: 残留占位符或 AI 文字。

## 输出格式

```text
PASS
```

```text
FIX
- P1: <问题>
- 修改建议: <how to fix>
```

```text
FAIL
- P0: <问题>
- 原因: <why delivery is blocked>
```

## 规则
- 只有 **P0/P1** 问题才允许 `FAIL` 阻断。
- P2/P3 问题应在注释中提及，但不改变结论。
- FIX 仅针对可修复的 P1/P2，主控修正一次即可。
- 不确定时不猜测。标记为不确定，由主控自检决定。
