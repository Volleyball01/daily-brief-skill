# Monthly Recap Design

## 概述

月度回顾（Monthly Recap）是 Issue #6 的 Phase 2 设计。本 PR 只提供 prompt 和设计文档，不包含 PowerShell 脚本实现。

## 时间安排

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
- 锁保护：`.monthly-recap.lock`（文件锁，防止与 01:00 归档竞态）

## 文件锁机制

`build-monthly-recap` 脚本（后续实现）写入时创建 `.monthly-recap.lock`：
- 使用 `New-Item` 原子创建，`-ErrorAction Stop`
- 锁冲突时暂停重试，最多 3 次
- `studio_job_58`（01:00 归档）可读锁文件但不主动 unlink

## 命名与路径

| 文件 | 路径 |
|------|------|
| `YYYY-MM-月度回顾.md` | `<output.root>/YYYY-MM/` |
| `.monthly-recap.lock` | `<output.root>/.monthly-recap.lock`（repo-layer 锁） |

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
