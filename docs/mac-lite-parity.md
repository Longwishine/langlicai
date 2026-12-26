# Mac 与 Lite 对齐验收

## 基线与范围

- Mac 最新公开版为 `mac-v3.0.17`，源码 `8c5c59e82fc0237d712e65ac28b190f405f50fec`，于 2026-12-26 14:41 UTC 发布。该版发布构建成功。[源码标签](https://github.com/Longwishine/langlicai/tree/mac-v3.0.17) · [公开发行版](https://github.com/Longwishine/langlicai/releases/tag/mac-v3.0.17) · [发布构建](https://github.com/Longwishine/langlicai/actions/runs/51960924274)
- Mac `3.0.18` 发布配置已在提交 `a9305ed2d671d8b1579f29ca814923856aec71f0` 暂存，目前没有公开发行版。
- Lite 最新源码为 `34a19c239e247b4fb674ecd8177a7dc93693222a`，Gradle 版本名 `1.3.10fix`，构建号 `131`，源码提交时间为 2026-12-26 19:12 UTC。最新公开发行版 `v1.3.10fix` 于 2026-12-26 19:17 UTC 发布。[源码提交](https://github.com/Longwishine/langlicai-lite-android/commit/34a19c239e247b4fb674ecd8177a7dc93693222a) · [版本配置](https://github.com/Longwishine/langlicai-lite-android/blob/34a19c239e247b4fb674ecd8177a7dc93693222a/app/build.gradle#L15-L16) · [公开发行版](https://github.com/Longwishine/langlicai-lite-releases/releases/tag/v1.3.10fix)
- Lite 从先前核对的 `840658e` 到最新 `34a19c2` 只有 `tools/release.py` 的版本排序改动。`ver_key` 现在会去掉尾随的数字零，并在数字部分相同时按清理后的版本文本排序，以匹配 Android 更新器的数字加文本排序。该变更影响增量包发布时的版本比较和升级路径构造，不改变 App 功能。[差异](https://github.com/Longwishine/langlicai-lite-android/compare/840658ea4d85fba266510b501876d7b1bfddbc6a...34a19c239e247b4fb674ecd8177a7dc93693222a)
- Mac 当前候选为 `eb0e0fc661e3e2b663a117b9dd58d0032c9b0646`，提交时间为 2026-12-26 19:23 UTC。它包含 `2ca7853` 预览夹具、OneDrive 时间精度修复、持仓快照上传协议样例，以及移除重复新闻频道开关。[当前提交](https://github.com/Longwishine/langlicai/commit/eb0e0fc661e3e2b663a117b9dd58d0032c9b0646)
- Liquid Glass 不在本次对齐范围内。

## 代码与验收状态

下表的“已实现”仅表示在候选源码中找到对应代码，属于静态核对。测试和运行态结论单独列出。

| 范围 | 静态核对结果 | 后续验收 |
| --- | --- | --- |
| 标普热力图 | 已实现 500 个成分标的、三级行业分类、钻取、搜索、自选高亮、徽标、分享和渐进加载。`MarketHeatmapModels.swift`、`MarketHeatmapService.swift`、`MarketHeatmapTests.swift` | 旧热力图阶段 CI 通过。候选分支完整 CI 与当前界面、搜索和分享产物仍待核对。 |
| 周末永续与延长时段 | 已实现 Trade.xyz、Binance TradFi、Polymarket 周末报价，以及百度夜盘、东方财富备用快照和腾讯延长时段补价。`WeekendPerpQuoteService.swift`、`BaiduExtendedQuote.swift`、`EastmoneyExtendedQuote.swift`、`TencentExtendedQuoteTests.swift` | 旧周末行情阶段仅 Swift 测试通过。实时源可用性、源切换、时效与节假日边界待运行态核对。 |
| 市场和组合图表 | 已实现个股与指数多周期图表，以及全时段、五日、ISO 周和加权组合走势。`MarketCandleHistoryService.swift`、`IndexMinuteHistoryService.swift`、`PortfolioWeightedHistory.swift`、`PortfolioWeightedTrendView.swift` | 存在样例测试代码。当前候选完整 CI、实时完整度、跨日表现和图像待验收。 |
| 自选、持仓、指数与交易录入 | 已实现自选排序和加入时基准、筛选、迷你分时、紧凑/详细视图、融资显示、交易录入及多类分享。`PortfolioViewModel.swift`、`MarketSecurityHistoryChart.swift`、`WatchlistShare.swift`、`WatchlistTests.swift` | 模型测试覆盖部分路径。窗口交互、错误提示及分享图实物待验收。 |
| 资讯与论坛 | 已实现关注、快讯、外媒、论坛和收藏入口，外媒 RSS/Atom、翻译、屏蔽、归档和分享。近期代码增加论坛公开网页搜索回退，并限制请求目标到已验证站点；移除了资讯状态卡中的重复频道开关。`FinanceNewsDesk.swift`、`InternationalNewsService.swift`、`FinanceFeedArchive.swift`、`EastmoneyLiveContextService.swift`、`EastmoneyLiveContextTests.swift`、`FinanceNewsShareTests.swift`、`ContentView.swift` | 归档、分享和部分论坛解析有测试代码。外部源可用性及翻译权限回退待运行态核对。 |
| 已实现收益 | 已实现按标的和逐笔统计、胜率、金额盈亏比例、排序和交割分享。`RealizedReturnsCard.swift`、`RealizedReturnShareView.swift`、`PortfolioRealizedPerformanceTests.swift` | 阶段测试有通过记录。分享图实物和候选分支完整 CI 待验收。 |
| OneDrive 与流水 | 已实现持仓快照上传、流水备份/恢复和失败重试；候选包含负现金流水持久化修正。`PortfolioAssetSnapshot.swift`、`OneDriveLedgerBackup.swift`、`OneDriveLedgerTests.swift`、`PortfolioLedgerStore.swift` | 静态及隔离测试代码覆盖文件格式和现金边界。授权、真实账号上传下载及跨设备恢复待验收。 |
| 外观、图标与版本亮点 | 已实现系统、浅色、深色主题，Lite 风格图标、行情卡和版本亮点。`DashboardAppearance.swift`、`MacVersionHighlights.swift`、`DashboardAppearanceTests.swift` | 主题模型有测试。真实窗口截图和布局待验收。候选另有可选合成预览夹具，不能替代真实窗口截图。 |

## 近期候选改动

- `869512de561a10850e655f2a516df9a54f19fd2f` 区分暂停自动刷新与手动行情请求，并增加偏好持久化及一致性测试。`728413a` 已将数据状态页手动刷新按钮接到手动行情和指数刷新入口。
- `c6caf38` 增加论坛公开网页检索回退，`7701c38` 将请求限制到验证过的公开站点。
- `2ca7853` 增加可选的合成数据原生预览夹具，覆盖主题选择器、行情模式卡片和资讯分享图。
- `5fc3167` 修复流水恢复前的保存校验，比较 JSON 时间戳实际保存精度，同时继续检测日期和备注编辑。
- `a0103cc` 增加 Graph PUT 协议 mock 覆盖，验证持仓快照文件上传请求。
- `eb0e0fc` 删除资讯状态卡中重复的频道开关，筛选保留在主资讯工具栏。

## CI 记录

- 已实现收益阶段 `51923471938` 通过。[运行记录](https://github.com/Longwishine/langlicai/actions/runs/51923471938)
- 热力图阶段 `51924108464` 通过。[运行记录](https://github.com/Longwishine/langlicai/actions/runs/51924108464)
- 周末行情阶段 `51924816258` 仅 Swift 测试通过，签名校验失败。[运行记录](https://github.com/Longwishine/langlicai/actions/runs/51924816258)
- 较早 ARM 运行 `51963113883` 基于 `654e86b`，运行 364 项测试时因旧流水保存校验拒绝负现金测试夹具而失败。后续 `1ab79d3` 修正了相关保存和备份校验。[运行记录](https://github.com/Longwishine/langlicai/actions/runs/51963113883) · [修正提交](https://github.com/Longwishine/langlicai/commit/1ab79d3e9c13d6ff5aebe7313d785f39a1261d51)
- `1ab79d3` 的 ARM 运行 `51994388428` 已取消，后续候选运行取代它。[取消的旧运行](https://github.com/Longwishine/langlicai/actions/runs/51994388428)
- ARM 运行 `51995524773` 指向旧候选 `2ca7853`，最近一次查询仍为 queued。它不包含后续的 `5fc3167`、`a0103cc` 和 `eb0e0fc`，因此没有覆盖当前候选。[旧候选运行](https://github.com/Longwishine/langlicai/actions/runs/51995524773)
- Mac `3.0.17` 发布构建成功，但验证的是基线提交 `8c5c59e`，不能代替候选分支验证。

## 隔离检查

- Linux 本地流水 smoke 检查已覆盖负现金写入、重载与恢复、超卖拒绝，以及流水保护对备注和日期编辑的识别。这是隔离的本地存储检查，不是 macOS 原生 CI 或真实账号检查。[保护修复](https://github.com/Longwishine/langlicai/commit/5fc3167df1b45829e36dd845cb3f9846280b63b8)
- `a0103cc` 的 Graph 协议测试用 URLProtocol stub 断言 `portfolio-holdings-v1.json` 的 PUT 和 JSON Content-Type。该 mock 覆盖请求契约，不证明真实 OneDrive 授权或上传成功。[测试提交](https://github.com/Longwishine/langlicai/commit/a0103cc9ef66b87de4d23ab0250afd0b92c34f02)
- 2026-12-26 19:24 UTC 的公开 AAPL 探测中，Trade.xyz 经 Hyperliquid 返回 HTTP 200 和标记价 `344.14`（时间取本地观测时刻）；Binance TradFi 返回 `344.61`（来源时间 `19:24:13.824Z`）；Polymarket 返回 `344.16`（来源时间 `19:24:14.119Z`）。三个样例均在预期新鲜度窗口内。这只验证了一次公开样例响应，未验证 Mac 端集成或非活跃夜盘备用路径。

## 待完成

当前待办包括针对 `eb0e0fc` 的原生 CI、实机界面与分享输出核对、真实 OneDrive 账号流程验证，以及实时行情源和时段边界检查。功能缺口结论待功能审计补充。现有静态证据、隔离 smoke 和合成预览夹具不足以确认端到端视觉一致或线上服务行为。
