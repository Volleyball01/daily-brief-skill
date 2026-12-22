# Evidence Repair（Writer/Sender，按需）

只在 stage context 的 `evidence.status=ANOMALY` 时读取（或写作时发现某一条目自身字段互相矛盾）。
目标：用**一轮**有界修复恢复被点名条目的可信度，不是重新采集，也不是复查其他条目。
核验标准见 `docs/daily-research-policy.md`（修复时一并读取）。

## 范围

- 只处理 `evidence.issues[]` 点名的条目。其他条目已经过 Stage 1 核验与确定性检查，保持不动；不因域名陌生、URL 形态或来源名写法而扩大检查。
- `evidence.notes[]` 只是说明（例如新闻少于 `news.count_target` 但不低于下限、Collector 降级运行），不是缺陷，不触发修复。
- `deep_reading.item=null` 是设计允许的正常结果，不是缺陷。

**局部缺陷（本阶段修）**：问题限于少数条目，其余 evidence 整体可信，一次有限、针对性的核验即可恢复。例如单条 URL 指向首页或搜索页、来源名缺失、字段缺失、`verified` 不是 `YES`、重复条目。

**系统性不可信（升级 Stage 3）**：大部分新闻都被点名；provenance 大面积混乱；需要重新执行完整新闻发现或重新研究大部分内容；修复后新闻低于 config 下限（重新运行 stage context 会得到 `UNUSABLE` / `NEWS_BELOW_MIN`）。此时停止扩大工作，按 Writer 失败路径设为 BLOCKED，交 Stage 3。

## 每个被点名条目，按顺序

1. 重新打开该条目已有的来源页面核实；
2. 仍不足 → 只针对该条目标题或事实做**一次**定位搜索，找到正确的最终页面、来源名与时间；
3. 修正该条目的 `url`、`source_name`、`published_at`、`supporting_fact` 等字段；
4. 两步之后仍无法核验 → 才删除该条，并在状态中记录删除理由。删除不是默认动作；
5. 重复条目：保留来源更好的一条。

## 边界与收尾

- 只修已有条目，不开始新的研究课题，不进行大规模或非针对性搜索；整体工作量应远小于一次完整采集。
- 修正后的文件按 Collector 的原子写入方式保存，并同步 `sources.json` 与 `news.json`。
- 修复完成后换新的 `<RunId>` 重新运行一次 stage context：`evidence.status` 必须为 `OK` 才进入写作；同一条目仍被点名则删除该条或升级 Stage 3，不进行第二轮修复。
- 不为了复用已有内容保留可疑事实，也不把小问题放大成重采集。
