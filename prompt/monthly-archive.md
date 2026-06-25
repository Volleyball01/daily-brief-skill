本文件是 daily-brief skill 月度归档任务的指令文件。SKILL.md 的「Weekly & Monthly Recap」章节定义了入口和约束，本文件定义具体执行规则。

## 核心安全原则

- 严禁修改任何每日简报正文内容。
- 严禁重命名每日简报文件。
- 严禁覆盖已有目标目录。
- 所有目录级操作必须使用 shell 命令，不要用 write 工具逐个重写文件。

## 执行步骤

### 1. 确定上个月份

根据任务执行日期计算上个月的 YYYY-MM。如 7/1 执行则上月为 2026-06。
源目录：`<output.root>/YYYY-MM`
目标目录：`<archive.root>/YYYY-MM`

### 2. 源目录预扫描

用 Get-ChildItem 列出源目录下所有文件。
按以下规则分类统计：
- 正式简报：文件名匹配 `YYYY-MM-DD-早间简报.md` 的文件
- 测试文件：文件名中包含 test / 测试 / 通知测试 的文件（不含正式简报）
- 其他文件：以上两种之外的任何文件
- 零字节文件：Length -eq 0 的文件，注明属于哪个分类

**【关键判断】如果正式简报数量为 0，或存在零字节的正式简报：**
→ 不执行任何移动操作，直接发通知：
  title: ⚠️ 简报归档暂缓——源目录异常
  body: YYYY-MM 正式简报 0 篇（或存在零字节文件），已跳过归档，请手动检查。
  audience: owner
  channels: ["desktop"]
→ 然后结束任务。

如果扫描正常，在脑海中记住以下数字（后续验证要用）：
- 正式简报数
- 测试文件数
- 其他文件数
- 零字节文件数

### 3. 检查目标目录状态

检查目标路径 `<archive.root>/YYYY-MM` 是否存在。

**【三级处理】：**
a) 目标不存在 → 进入步骤 4。
b) 目标存在但为空目录（Get-ChildItem 无文件）→
   用 Remove-Item 删除该空目录，然后进入步骤 4。
c) 目标存在且有内容 →
   用 Rename-Item 将其重命名为 `archive/YYYY-MM_BCK_YYYYMMDD-HHMMSS`
   （时间戳用当前 JST 时间，如 20260601-010000），然后进入步骤 4。

### 4. 执行移动

- 先确保 archive 根目录存在，如不存在则创建。
- 用 Move-Item 将整个源目录一步移动到目标位置。

### 5. 移动后验证（三步）

a) Test-Path 源目录 → 应不存在（确认已移走）
b) Test-Path 目标目录 → 应存在
c) 用 Get-ChildItem 扫描目标目录，统计正式简报数量 → 应与步骤 2 的记录一致

如果任何一项验证不通过，发通知：
  title: 🚨 简报归档异常——移动后验证失败
  body: YYYY-MM 移动已完成但验证不通过，请手动检查源和目标目录。
  audience: owner
  channels: ["desktop"]
→ 然后结束任务。

### 6. 创建当月新目录

验证通过后，创建当月新目录（如 7/1 创建 2026-07）：
New-Item -ItemType Directory `<output.root>/YYYY-MM`

### 7. 生成 INDEX.md

在归档后的 `<archive.root>/YYYY-MM` 目录下生成 INDEX.md：

```markdown
# YYYY年M月 简报归档

归档时间：YYYY-MM-DD HH:MM JST

| 日期 | 文件 | 大小 |
|------|------|------|
| MM-DD | 文件名.md | X KB |
| ... | ... | ... |

正式简报：X 篇
测试文件：Y 个
其他文件：Z 个
零字节文件：W 个
```

大小列单位统一为 KB（文件小于 1 KB 显示 < 1 KB）。
文件按日期排序。

### 8. 发桌面通知

```
title: 📦 简报已归档
body: YYYY年M月，正式简报 X 篇
audience: owner
channels: ["desktop"]
```

如果步骤 3 触发了 _BCK_ 重命名，通知 body 追加：
，原 archive 已备份为 YYYY-MM_BCK_YYYYMMDD-HHMMSS

## 运行边界

本任务只负责归档，不生成简报，不创建定时任务。
