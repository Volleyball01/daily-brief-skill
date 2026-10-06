# 2026-10-06 Daily Brief 质量回退专项

> 状态：第一阶段（PR 1：恢复产品目标 + 缩减 Stage 1 / Stage 2 normal-path runtime context）已实施，见 [pr1-change-map.md](pr1-change-map.md)。其余文档记录问题、审计、外部研究和候选方案。

## 为什么建立这个专项

2026-10-06 的日报再次暴露了一个长期累积的问题：项目的工程可靠性、配置化和契约化持续增强，但最终简报的编辑质量、信息密度与稳定性没有同步提升，最近甚至出现“运行更久、成品更短、内容更薄”的回退。

本专项不把问题归因于单一模型。历史运行中，GLM、DeepSeek、MiniMax 等不同模型都曾在较简单的 pipeline 下产出更好的日报；当前更值得调查的是 **prompt / pipeline regression、runtime context 膨胀以及目标函数漂移**。

## 最高原则

> **Daily Brief 的主线永远是：为用户产出一份高质量、可靠、值得每天阅读的个人早间简报，并稳定送达。**

优先级应当是：

1. **Product / Editorial Quality**：今天真正值得知道的事情是否被选出来、解释清楚，并适合这个具体读者。
2. **Research Integrity**：事实、来源、时间、数字与判断可靠，可追溯，不误导。
3. **Engineering Reliability**：文件、schema、状态、门禁、发送、恢复稳定可靠。

工程机制的作用是保护高质量结果，而不是取代结果本身。`validator PASS`、`SENDABLE`、`email_sent=true` 只能证明 operational success，不能单独证明 product success。

## 已确认的两个架构决策

1. **Stage 2 正常路径取消主动 LLM Evidence Health Check。** 已通过 Collector 契约和确定性 evidence validation 的 evidence 默认受信任；只有 validator/明确 degradation 信号触发按需 repair。Writer 不应每天重新充当半个 Collector。
2. **Collector runtime 是 Stage 1 执行算法的唯一 production authority。** Research policy 不再和 Collector prompt 双写第二套执行流程；跨任务研究原则可保留为维护/按需参考，正常 runtime 只消费最小高信号内容。

## 本专项文件

- [`issue.md`](issue.md)：问题定义、历史质量证据、2026-10-06 触发事件、成功标准。
- [`runtime-context-audit.md`](runtime-context-audit.md)：Stage 1 / Stage 2 实际必读链、上下文膨胀数据、必须/按需/脚本化/维护分类。
- [`editorial-and-agent-research.md`](editorial-and-agent-research.md)：Agent context engineering、新闻晨报、天气沟通、个性化与 eval 的外部成熟实践。
- [`proposed-remediation.md`](proposed-remediation.md)：候选目标架构与分阶段改造方案；目前仅为设计提案。
- [`quality-benchmark.md`](quality-benchmark.md)：基于历史优秀日报建立的离线质量回归 benchmark 草案。
- [`pr1-change-map.md`](pr1-change-map.md)：第一阶段的设计原则、十项判断核验、change map、实测与后续拆分。

## 当前结论（一句话）

过去的优化逐渐把 **context reduction** 变成了 **file modularization**：authority 被拆开，但 consumption boundary 没有真正拆开，导致 production Agent 需要完整读取更多规则；与此同时，“怎样写好一份日报”的编辑信号在总上下文中的权重反而下降。

因此本次优化方向不是继续增加 reviewer / gate / policy，而是：

> **保留已经建立的工程能力，把不属于核心任务的工程知识移出每日 LLM 注意力；让 Stage 1 专心做研究与编辑选择，让 Stage 2 专心把可信 evidence 写成一份真正好的晨报。**
