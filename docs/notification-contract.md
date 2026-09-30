# Notification Contract — Bridge Owner WeChat

## 概述

周报/月报生成后的通知通道定义。本文件仅定义消息格式和通道优先级（contract），不硬编码 Bridge API URL、token 或调用方式。

## Contract 版本

v1 (2026-06-26)

## 消息格式

```json
{
  "title": "📋 本周简报回顾已生成",
  "body": "2026-W26 本周回顾.md 已保存至 <runtime.output.root>/2026-06/",
  "audience": "owner",
  "channels": ["bridge-owner-wechat", "desktop", "console"]
}
```

| 字段 | 类型 | 说明 |
|------|------|------|
| `title` | string | 标题，约 5-15 字 |
| `body` | string | 正文，约 20-50 字 |
| `audience` | string | 通知对象，固定 `"owner"` |
| `channels` | array of string | 通道优先级列表，降序 |

## 通道优先级

1. **bridge-owner-wechat** — Bridge owner → 微信（runtime 层接入，不在本仓库实现）
2. **desktop** — `notify-desktop.ps1`（Windows Toast → .NET NotifyIcon → console fallback）
3. **console** — PowerShell `Write-Host`（最后 fallback）

## 行为规则

- 默认不发邮件
- 一个通道成功 → 不继续尝试后续通道
- 通知失败不影响已生成的 Markdown 文件

## Bridge 通道说明

`bridge-owner-wechat` 通道为 **runtime 层接入**。本仓库不包含：
- Bridge API URL 或端口
- 认证 token 或密钥
- 调用方式（HTTP / WebSocket / 其他）

如需接入 bridge 通道，在 runtime 层实现以下接口：

```
输入：notification Contract（JSON 格式）
输出：成功/失败状态
约束：失败时抛出可捕获异常，以便 fallback 到 desktop 通道
```
