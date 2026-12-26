# Mac 与 Lite 对齐验收

## 基线与范围

- Mac 发布基线为 `mac-v3.0.17`，源码 `8c5c59e82fc0237d712e65ac28b190f405f50fec`。该版本已公开发布，发布构建成功。[源码标签](https://github.com/Longwishine/langlicai/tree/mac-v3.0.17) · [公开发行版](https://github.com/Longwishine/langlicai/releases/tag/mac-v3.0.17) · [发布构建](https://github.com/Longwishine/langlicai/actions/runs/51960924274)
- Mac `3.0.18` 已在提交 `a9305ed2d671d8b1579f29ca814923856aec71f0` 暂存发布配置，目前没有公开发行版。
- Lite 当前源码为 `840658ea4d85fba266510b501876d7b1bfddbc6a`，Gradle 版本名 `1.3.10fix`，构建号 `131`。最新公开发行版标签为 `v1.3.10`。[源码](https://github.com/Longwishine/langlicai-lite-android/tree/840658ea4d85fba266510b501876d7b1bfddbc6a) · [版本配置](https://github.com/Longwishine/langlicai-lite-android/blob/840658ea4d85fba266510b501876d7b1bfddbc6a/app/build.gradle#L15-L16) · [公开发行版](https://github.com/Longwishine/langlicai-lite-releases/releases/tag/v1.3.10)
- 本次候选代码基线为 Mac 提交 `1ab79d3e9c13d6ff5aebe7313d785f39a1261d51`。提交修正 Lite 相容负现金流水的本地保存和备份逻辑。
- Liquid Glass 不在本次对齐范围内。

## 代码与验收状态

下表的“已实现”仅表示在候选源码中找到对应代码，属于静态核对。测试或运行态结论单独列出。

| 范围 | 静态核对结果 | 后续验收 |
| --- | --- | --- |
| 标普热力图 | 已实现 500 个成分标的、三级行业分类、钻取、搜索、自选高亮、徽标、分享和渐进加载。`MarketHeatmapModels.swift`、`MarketHeatmapService.swift`、`MarketHeatmapTests.swift` | 旧热力图阶段 CI 通过。候选分支完整 CI 与当前界面、搜索和分享产物仍待核对。 |
| 周末永续与延长时段 | 已实现 Trade.xyz、Binance TradFi、Polymarket 周末报价，以及百度夜盘、东方财富备用快照和腾讯延长时段补价。`WeekendPerpQuoteService.swift`、`BaiduExtendedQuote.swift`、`EastmoneyExtendedQuote.swift`、`TencentExtendedQuoteTests.swift` | 旧周末行情阶段仅 Swift 测试通过。实时源可用性、源切换、时效与节假日边界待运行态核对。 |
| 市场和组合图表 | 已实现个股与指数多周期图表，以及全时段、五日、ISO 周和加权组合走势。`MarketCandleHistoryService.swift`、`IndexMinuteHistoryService.swift`、`PortfolioWeightedHistory.swift`、`PortfolioWeightedTrendView.swift` | 存在样例测试代码；当前候选完整 CI、实时完整度、跨日表现和图像待验收。 |
| 自选、持仓、指数与交易录入 | 已实现自选排序和加入时基准、筛选、迷你分时、紧凑/详细视图、融资显示、交易录入及多类分享。`PortfolioViewModel.swift`、`MarketSecurityHistoryChart.swift`、`WatchlistShare.swift`、`WatchlistTests.swift` | 模型测试覆盖部分路径。窗口交互、错误提示及分享图实物待验收。 |
| 资讯与论坛 | 已实现关注、快讯、外媒、论坛和收藏入口，外媒 RSS/Atom、翻译、屏蔽、归档和分享。`FinanceNewsDesk.swift`、`InternationalNewsService.swift`、`FinanceFeedArchive.swift`、`FinanceNewsShareTests.swift` | 归档及分享有测试代码。外部源可用性、翻译权限回退及论坛多源回退待运行态核对。 |
| 已实现收益 | 已实现按标的和逐笔统计、胜率、金额盈亏比例、排序和交割分享。`RealizedReturnsCard.swift`、`RealizedReturnShareView.swift`、`PortfolioRealizedPerformanceTests.swift` | 阶段测试有通过记录。分享图实物和候选分支完整 CI 待验收。 |
| OneDrive 与流水 | 已实现持仓快照上传、流水备份/恢复和失败重试；候选提交修正负现金流水持久化。`PortfolioAssetSnapshot.swift`、`OneDriveLedgerBackup.swift`、`OneDriveLedgerTests.swift`、`PortfolioLedgerStore.swift` | 静态及隔离测试代码覆盖文件格式和现金边界。授权、真实账号上传下载及跨设备恢复待验收。 |
| 外观、图标与版本亮点 | 已实现系统、浅色、深色主题，Lite 风格图标、行情卡和版本亮点。`DashboardAppearance.swift`、`MacVersionHighlights.swift`、`DashboardAppearanceTests.swift` | 主题模型有测试。真实窗口截图和布局待验收。 |

## CI 记录

- 已实现收益阶段 CI `51923471938` 通过。[运行记录](https://github.com/Longwishine/langlicai/actions/runs/51923471938)
- 热力图阶段 CI `51924108464` 通过。[运行记录](https://github.com/Longwishine/langlicai/actions/runs/51924108464)
- 周末行情阶段 CI `51924816258` 仅 Swift 测试通过；签名校验失败，不能记作整轮通过。[运行记录](https://github.com/Longwishine/langlicai/actions/runs/51924816258)
- 前一轮 ARM 运行 `51963113883` 基于较早提交 `654e86b`，运行 364 项测试时因旧流水保存校验拒绝负现金测试夹具而失败。`1ab79d3` 修正了相关保存和备份校验。[前一轮记录](https://github.com/Longwishine/langlicai/actions/runs/51963113883) · [修正提交](https://github.com/Longwishine/langlicai/commit/1ab79d3e9c13d6ff5aebe7313d785f39a1261d51)
- 候选提交 `1ab79d3` 的 ARM 构建与完整测试运行 `51994388428` 最近一次查询仍为 queued，当前结论待定。[运行记录](https://github.com/Longwishine/langlicai/actions/runs/51994388428)
- Mac `3.0.17` 发布构建成功，但验证的是基线提交 `8c5c59e`，不能代替候选分支验证。

## 后续变更

提交 `869512de561a10850e655f2a516df9a54f19fd2f` 将暂停自动刷新与手动行情请求区分，并增加偏好持久化和一致性测试。当前仍待界面接入手动刷新参数，且该提交不包含在 `1ab79d3` 候选 CI 中。

当前已知待办是候选 CI 完成、实机界面和分享输出核对、真实 OneDrive 账号流程验证，以及实时行情源和时段边界检查。功能缺口结论待功能审计补充。现有静态证据不足以确认端到端视觉一致或线上服务行为。
