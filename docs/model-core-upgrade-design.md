# Model Core Upgrade Design

本文件记录 daily-brief-skill 从 GLM-5.1 主控到 MiniMax M2.7 主控的模型内核升级设计。详细讨论见 `issues/011-daily-brief-model-core-upgrade.md`。

## 最终架构

```
MiniMax M2.7 controller（current production controller）
        │
        ├─ 读取 config / template / prompt / SKILL.md
        ├─ 确定 JST 日期、输出路径、邮件标题
        ├─ 采集天气 / 新闻 / Deep Reading（不限时，7-12 分钟）
        ├─ 整理 compact verified source bundle
        │
        ├─ 调用 GLM-5.1 primary writer subagent（仅一次，不重试）
        │   ├─ 成功 → 拿稿，跳过 Qwen
        │   └─ 失败 → 立即进入 Qwen
        │
        ├─ 调用 Qwen 3.6 Plus fallback writer subagent（仅一次，不重试）
        │   ├─ 成功 → 拿稿
        │   └─ 失败 → M2.7 controller self-writing mode
        │
        ├─ writer output sanity check（10 项检查）
        ├─ 写盘
        ├─ validator（硬门禁）
        ├─ P0/P1 self-check
        └─ 发送
```

## 核心原则

- M2.7 负责控制、工具、来源、文件、门禁和发送。当前生产主控，不通过 config/profile 更新、测试和 runtime 同步不得更换。
- GLM-5.1 作为 writer subagent，有机会就写，失败不纠缠。
- Qwen 3.6 Plus 负责写作兜底，不掌握流程控制权。
- 每个 writer 仅调用一次，零重试。
- M2.7 自写模式是正式候选稿模式，不是低质量兜底。
- Validator 负责硬门，不交给模型自由判断。
- Recovery 只做机械恢复，不冒充内容审查。

## 模型角色

| 模型 | 角色 | 职责 |
|------|------|------|
| MiniMax M2.7 | Current Production Controller | 流程、工具、来源、文件、validator、自检、发送、故障报告 |
| GLM-5.1 | Primary Writer | 基于 verified source bundle 写最终中文 Markdown 正文 |
| Qwen 3.6 Plus | Fallback Writer | GLM 失败后接管写作，同样只基于 source bundle |
| M2.7 Self-Writing | Controller Writing | 外部 writer 全部失败时，controller 直接生成正式候选稿 |
| GPT-5.x | Non-Blocking Audit | 仅高价值抽检：重大新闻日、改版验证、人工触发 |

## Writer 约束

- Writer 不搜索网页、不读本地文件、不写文件、不发送邮件、不更新 status。
- Writer 只能使用 controller 提供的 verified source bundle 中的事实。
- Writer 不得新增数字、时间、政策名称、机构名称、来源。
- Writer 不得输出 AI 过程文本。

## time_budget

- 手动 profile 切换。当前 M2.7 主控使用 `"none"` profile（禁用时间限制）。
- Writer subagent 调用不受 time_budget 约束。
- 不做自动模型检测。

## 高价值抽检

- Non-blocking audit，不属于每日发送门禁。
- 只在重大新闻日、改版后、人工触发时运行。
- 只输出审查意见，不自动改稿、不自动发送。

## 验证

```powershell
pwsh -File .\tests\test-daily-brief-optimization.ps1
```
