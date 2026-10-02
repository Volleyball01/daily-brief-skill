# Model Core Upgrade Design

> **本文档是历史设计记录，不是当前运行链路 source of truth。**
> 当前运行链路以 `config/`、`SKILL.md` 和 `docs/deployment-modes.md` 为准；由哪个 Agent / 模型运行由用户 Agent 平台上的定时任务决定。文中的 HanaAgent / 具体 Agent 名属于当时的平台记录。
> 文档中出现的具体模型名用于历史说明，不代表 active workflow 仍硬编码模型。

本文件最初记录从 GLM-5.1 主控到 MiniMax M2.7 主控的升级设计（2026-06）。2026-07 切换为Agent A（agent-a）主控，writer 链路保持Agent A → Agent C两级不变。详细历史讨论见 `issues/011-daily-brief-model-core-upgrade.md`。

## 当前架构（2026-07）

```
Agent A controller（生产主控）
        │
        ├─ 读取 config / template / prompt / SKILL.md
        ├─ 确定 JST 日期、输出路径、邮件标题
        ├─ 采集天气 / 新闻 / Deep Reading
        ├─ 整理 compact verified source bundle
        │
        ├─ 调用 primary writer subagent（Agent A，仅一次，不重试）
        │   ├─ 成功 → 拿稿，跳过 fallback
        │   └─ 失败 → 立即进入 fallback
        │
        ├─ 调用 fallback writer subagent（Agent C，仅一次，不重试）
        │   ├─ 成功 → 拿稿
        │   └─ 失败 → 主控自写模式
        │
        ├─ writer output sanity check（10 项检查）
        ├─ 写盘
        ├─ validator（硬门禁）
        ├─ P0/P1 self-check
        └─ 发送
```

> 注：当前Agent A主控背后运行模型为 codex-gpt-5.4。不在此仓库中硬编码模型 ID 或 provider，由 agent 默认配置决定。

## 核心原则

- Agent A负责控制、工具、来源、文件、门禁和发送。当前生产主控，不通过 config/profile 更新、测试和 runtime 同步不得更换。
- Agent A同时作为 primary writer subagent，有机会就写，失败不纠缠。
- Agent C负责写作兜底，不掌握流程控制权。
- 每个 writer 仅调用一次，零重试。
- 主控自写模式是正式候选稿模式，不是低质量兜底。
- Validator 负责硬门，不交给模型自由判断。
- Recovery 只做机械恢复，不冒充内容审查。

## 角色分工

| 角色 | Agent | 职责 |
|------|-------|------|
| Production Controller | Agent A（agent-a） | 流程、工具、来源、文件、validator、自检、发送、故障报告 |
| Primary Writer | Agent A（agent-a） | 基于 verified source bundle 写最终中文 Markdown 正文 |
| Fallback Writer | Agent C（agent-c） | Primary 失败后接管写作，同样只基于 source bundle |
| Controller Self-Writing | Agent A（agent-a） | 外部 writer 全部失败时，controller 直接生成正式候选稿 |

## Writer 约束

- Writer 不搜索网页、不读本地文件、不写文件、不发送邮件、不更新 status。
- Writer 只能使用 controller 提供的 verified source bundle 中的事实。
- Writer 不得新增数字、时间、政策名称、机构名称、来源。
- Writer 不得输出 AI 过程文本。

## time_budget

- 手动 profile 切换。当前使用 `"fast_unstable"` profile。
- Writer subagent 调用不受 time_budget 约束。
- 不做自动模型检测。

## 验证

```powershell
pwsh -File .\tests\test-daily-brief-optimization.ps1
```
