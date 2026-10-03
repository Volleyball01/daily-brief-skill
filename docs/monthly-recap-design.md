# Monthly Recap Design

## 概述

月度回顾（Monthly Recap）是 Issue #6 的 Phase 2 设计。本 PR 只提供 prompt 和设计文档，不包含 PowerShell 脚本实现。

## 时间安排

> 现行规则以 `prompt/monthly-recap.md` 和 config `recap.*` 为准（Issue #42 / #45）：时刻与时区来自 config；派生截止时间只在月回顾与归档都启用且都自动运行（`trigger=scheduled`）时存在；任一方为提醒模式或归档关闭时没有截止时间；上月已归档时读写 `archive/YYYY-MM`。下表是最初设计时的默认值。

| 项目 | 值 |
|------|-----|
| 执行时间 | 每月 1 日 00:05 JST |
| deadline | 00:50 JST，超时失败通知 |
| 归档 | 01:00 JST 由 `studio_job_58` 自动归档 |

## 超时与失败策略

- 显式超时：00:50 JST 仍未写盘 → 失败，触发桌面通知
  - 标题：`⚠️ 月报超时未完成`
  - 正文：`YYYY-MM 月报在 00:50 JST 前未完成，已放弃当天生成`
- **无自动重试**：失败后不重试，放弃当天，留到次月
- 若未来实现脚本，应避免与 01:00 归档任务竞态；若需要锁机制，另开 issue 设计。

## 命名与路径

| 文件 | 路径 |
|------|------|
| `YYYY-MM-月度回顾.md` | `<runtime.output.root>/YYYY-MM/` |

## 通知

月报生成完成后发送通知。优先级：
1. Bridge owner → WeChat
2. WeChat Bridge 失败 → desktop fallback（`notify-desktop.ps1`）
3. 默认不发邮件
4. 微信成功 → 不重复 desktop

## 归档兼容

- 月报与日报在同一 `YYYY-MM/` 目录，01:00 被 `studio_job_58` 整个目录归档
- 归档后月报暂被归为"其他文件"（live INDEX.md 分类规则：正式/测试/其他/零字节）
- 如需正确分类，参考 `sync-checklist-monthly-archive.md` 在 live runtime prompt 追加规则
