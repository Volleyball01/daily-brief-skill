# 测试耗时基线

Issue #57 的耗时记录，只记实测。
复测命令：

```powershell
pwsh -NoProfile -File ./tests/run-tests.ps1 -Mode Full -ReportPath ./test-reports/full.json
pwsh -NoProfile -File ./tests/run-tests.ps1 -Mode Full -Parallel -ReportPath ./test-reports/full-parallel.json
```

## Windows（参考机器）

同一台机器（Windows 10.0.22000，PowerShell 7.4.15）。改动前是 2026-10-30
逐个串行运行的结果；改动后是 2026-10-31 用 `run-tests.ps1` 跑出的报告，
26 个测试串行、并行都全部 PASS。

| 测试 | 改动前 s | 改动后串行 s | 改动后并行 s |
|---|---:|---:|---:|
| test-settings-server | 86 | 49.4 | 58.1 |
| test-config-panel | 70 | 39.2 | 61.5 |
| test-stage-context | 59 | 27.8 | 31.5 |
| test-weather-extras | 48 | 14.6 | 17.4 |
| test-doctor | 48 | 22.1 | 27.4 |
| test-knowledge-append | 44 | 2.6 | 2.9 |
| test-config-v2 | 41 | 9.8 | 14.8 |
| 其余（改动后多了 test-run-tests 约 12 s） | 166 | 90.4 | — |
| **全套** | **约 560** | **255.9** | **98.8** |

审阅修复（`02849ae`）之后在同一台机器上复跑 `-Parallel`：26 个全部 PASS，**93.4 s**。

并行时单个测试变慢（4 个同时跑，争用 CPU），但总耗时最短。
同一测试在两次运行之间会有 10–30% 的波动（例如 config-panel 串行 31.8 s / 39.2 s），
前后差值里有一部分来自机器状态，不全来自本次改动。

串行时 26 个测试全部 PASS。并行那次 `test-no-machine-paths` 失败与并行无关：
前一条命令把报告写到仓库根目录的 `./full.json`（未跟踪、未忽略），报告里的
`machine` 字段含本机名，被该测试当作机器路径命中。现在报告不再写机器名，
`test-reports/` 已加入 .gitignore，报告写在仓库内未忽略的位置时入口会给出提醒。
`-ReportPath` 还会保留失败测试的最后 30 行输出，这次正是靠它定位到原因。

## Linux 容器（仅作参考，不是基线）

Ubuntu 24.04，4 核，PowerShell 7.4.6，Node 22。同一台机器、同一测试范围，
改动前用 `git worktree` 取改动前的版本逐个串行运行。Linux 上 pwsh 启动约 0.3 s，
远快于 Windows，所以“少开进程”的收益在 Windows 上应更大。

| 测试 | 改动前 s | 改动后 s | 改动 |
|---|---:|---:|---|
| test-settings-server | 95.0 | 66.7 | 可配置宽限期、去掉写死的 9 s/8 s 等待、并发启动互不相关的服务 |
| test-config-panel | 68.1 | 24.3 | 校验器在同一进程内调用，保留 2 个子进程用例 |
| test-stage-context | 53.1 | 24.8 | 同上，保留 3 个子进程用例 |
| test-weather-extras | 62.4 | 18.0 | 同上，保留 1 个子进程用例 |
| test-config-v2 | 51.5 | 12.2 | 41 个对照用例的校验器同进程调用，保留 1 个子进程用例 |
| test-doctor | 41.8 | 32.4 | Doctor 同进程调用，保留 3 次子进程运行；用例 7、8 共用一次运行 |
| test-knowledge-append | 40.3 | 3.3 | 追加脚本同进程调用（stdout/stderr 分开），保留 2 个子进程用例；删去被 3b 覆盖的用例 3，用例 14 并入用例 9 |

改动前后这些测试的完整输出一致（knowledge-append 只少了删去的用例 3、14 的标题）。
把被测脚本人为改坏（追加摘要、Doctor 状态、校验器退出码）后，后三个测试都报出失败。

上面的“范围”数据是改造 config-v2、doctor、knowledge-append 之前测的。

| 范围 | 测试数 | 耗时 s |
|---|---:|---:|
| 全套，改动前（逐个串行求和） | 25 | 521.9 |
| `-Mode Full`（串行） | 26 | 372.0 |
| `-Mode Full -Parallel`（4 路） | 26 | 169.8 |
| `-Mode Integration` | 18 | 101.6 |
| `-Mode Fast` | 8 | 6.9 |
| `-For scripts/add-weather-extras.ps1` | 5 | 约 45 |

Linux 上有 3 个测试本来就无法通过，与本次改动无关：`test-weekly-paths`
需要 `pwsh.exe`，`test-daily-brief-optimization` 使用 Windows 路径，
`test-documentation` 在补上本文件之前因为断链失败。

## Issue #58：配置校验器与设置服务（2026-11-01，Windows 参考机器）

#57 之后剩下的热点是 `scripts/validate-config.ps1` 本身。剖析结论：耗时主要来自
PowerShell 逐节点的函数调用（一次完整校验约 3 万次，每次约 7–8 µs），
`JsonDocument.Parse` 只占约 2 ms。改动分两部分：

- 校验器内部：热点路径内联标量，规则路径只解析一次，无通配路径直接取值，
  字符串转义走快速路径，快照比较用跳过路径的前缀树，两条字符串规则共用一次遍历，
  与 canonical 逐字节相同的快照复用其结论（换成自己的文件标签）。
  37 个差分用例（真实 config、11 组历史备份、各类变异）与改动前逐行一致。
- `scripts/lib/config-validation.ps1`：设置服务和 Doctor 在自己的进程里运行校验器；
  校验器读到的内容（config 目录、规则、校验器本身）的 SHA-256 指纹不变时复用上次的
  PASS / FAIL。设置服务的运行配置检查和 Doctor 也改为同进程，打开窗口时顺带预热校验器。
  写入安全链（暂存校验、备份、写后校验、回滚）不变。

同一台机器、同一时段，改动前（`main` @ `2b1b153`）与改动后，取中位数：

| 场景 | 改动前 | 改动后 |
|---|---:|---:|
| `validate-config.ps1`（`pwsh -File`，7 次） | 1617 ms | 980 ms |
| `doctor.ps1 -Json`（7 次） | 2527 ms | 1428 ms |
| 设置窗口：健康检查（打开窗口时） | 2685 ms | 843 ms¹ |
| 设置窗口：环境检查 Doctor（打开窗口时） | 2920 ms | 611 ms |
| 设置窗口：保存 | 3661 ms | 1030 ms |
| 设置窗口：保存后的健康检查 / Doctor | 2694 / 2847 ms | 104 / 232 ms |
| 设置窗口：切换 Profile | 3918 ms | 967 ms |
| 设置窗口：切换后的健康检查 | 2606 ms | 71 ms |

¹ 测试用 `-NoBrowser` 启动、没有预热时的冷启动值；正常打开窗口时校验器在浏览器启动期间
已经跑过一次，第一次健康检查直接命中缓存。设置窗口数据来自用 `-NoBrowser` 启动服务、
按窗口的调用顺序请求 API，每项 3 轮。

| 测试 | 改动前 s | 改动后 s |
|---|---:|---:|
| test-settings-server | 51.8 | 27.7 |
| test-config-panel | 30.5 | 25.2（新增 3 个用例） |
| test-doctor | 22.1 | 9.9 |
| test-config-v2 | 10.7 | 6.4 |
| test-config-validation（新增） | — | 6.7 |
| **全套串行** | **253.0**（26 个） | **212.9**（27 个） |
| **全套并行（4 路）** | **98.5** | **78.9** |

## 剩余瓶颈（实测观察）

- 保存和切换仍各约 1 s：保存要跑两次真实校验（暂存副本、写入后的 config/），
  切换要启动 `switch-profile.ps1` 子进程再校验一次；这是写入安全链本身，没有动。
- 命令行单独运行 `validate-config.ps1` 约 1 s，其中约 0.4 s 是 pwsh 启动和读入脚本、规则。
