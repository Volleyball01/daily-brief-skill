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

## 剩余瓶颈（实测观察）

- `scripts/validate-config.ps1` 即使在同一进程内调用，每次也要 1.3–3 s，
  它本身就是热点；settings-server 每次保存都会开一个子进程跑它。要提速需要改生产脚本，
  另开 issue。
- settings-server 的健康检查会跑 Doctor，这部分耗时在服务端。
- `test-doctor` 改造后仍要 22 s（Windows）：Doctor 每次运行都会开子进程，用完整配置跑一遍
  `validate-config.ps1`，13 次运行里这部分占大头。测试侧已无可省之处。
