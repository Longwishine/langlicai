# Mac 与 Lite 对齐验收

## 基线与范围

- Mac 最新公开版为 `mac-v3.0.17`，源码 `8c5c59e82fc0237d712e65ac28b190f405f50fec`，于 2026-12-26 14:41 UTC 发布。该版发布构建成功。[源码标签](https://github.com/Longwishine/langlicai/tree/mac-v3.0.17) · [公开发行版](https://github.com/Longwishine/langlicai/releases/tag/mac-v3.0.17) · [发布构建](https://github.com/Longwishine/langlicai/actions/runs/51960924274)
- Mac `3.0.18` 发布配置已在提交 `a9305ed2d671d8b1579f29ca814923856aec71f0` 暂存，目前没有公开发行版。
- Lite 最新源码为 `34a19c239e247b4fb674ecd8177a7dc93693222a`，Gradle 版本名 `1.3.10fix`，构建号 `131`，源码提交时间为 2026-12-26 19:12 UTC。最新公开发行版 `v1.3.10fix` 于 2026-12-26 19:17 UTC 发布。[源码提交](https://github.com/Longwishine/langlicai-lite-android/commit/34a19c239e247b4fb674ecd8177a7dc93693222a) · [版本配置](https://github.com/Longwishine/langlicai-lite-android/blob/34a19c239e247b4fb674ecd8177a7dc93693222a/app/build.gradle#L15-L16) · [公开发行版](https://github.com/Longwishine/langlicai-lite-releases/releases/tag/v1.3.10fix)
- Lite 从先前核对的 `840658e` 到最新 `34a19c2` 只有 `tools/release.py` 的版本排序改动。`ver_key` 现在会去掉尾随的数字零，并在数字部分相同时按清理后的版本文本排序，以匹配 Android 更新器的数字加文本排序。该变更影响增量包发布时的版本比较和升级路径构造，不改变 App 功能。[差异](https://github.com/Longwishine/langlicai-lite-android/compare/840658ea4d85fba266510b501876d7b1bfddbc6a...34a19c239e247b4fb674ecd8177a7dc93693222a)
- 当前候选源码头为 `0b88db2`。已包含 Lite 597 项美股 token pool 和每只美股自选的常规/所选时段报价切换，以及已实现收益十进制精度、OneDrive 同 ID 精确值冲突检测、行情兜底、多密度分时、股票/ETF 图标、Lite 风格交易时段 glyph、按 Lite 组合分享卡样式改版。紧凑分时显示同日常规昨收参考、淡色面积和末点标记，持仓成本线不参与走势缩放；宽松/详情图表始终用常规报价作昨收参考，暂停时保留点按加载。自选分享沿用每只 ticker 的 session 选择；已实现收益直接汇总到展示币种，同币种无需 FX、跨币种需有效汇率。手动估值不会被 per-symbol 常规时段选择隐藏或标为常规时段，手动报价不显示虚假的零涨跌；行情数据模式切换会清除 ticker 时段 override。完整原生编译、测试、窗口截图和打包尚未验证。
- `0b88db2` 将 A 股与港股可见 token 池精确对齐 Lite 四行各六项，并在进入 stage 或切换市场时洗牌；代币槽尺寸为 74×70、图标为 54、每项 5 秒移动 74 点；SPACEX 使用 Lite 圆形 token 版 orbital X 向量。组合卡补上 Lite 风格倾斜金属币缘/投影和等宽等待行情虚线槽。`git diff --check` 与 token JSON 静态一致性检查通过；Linux 环境没有 `swift` 或 `xcodebuild`，不能在此确认 Swift 编译或 macOS 原生渲染。[候选提交](https://github.com/Longwishine/langlicai/commit/0b88db2)
- Liquid Glass 不在本次对齐范围内。

## 代码与验收状态

下表的“已实现”仅表示在候选源码中找到对应代码，属于静态核对。测试和运行态结论单独列出。

| 范围 | 静态核对结果 | 后续验收 |
| --- | --- | --- |
| 标普热力图 | 源码包含 500 个成分标的、三级行业分类、钻取、搜索、自选高亮、徽标、分享和渐进加载；新增行业钻取、双指缩放、拖动平移及视口命中限制。`Views/Heatmap/MarketHeatmapView.swift`、`MarketHeatmapModels.swift`、`MarketHeatmapService.swift` | 手势与点击仅有静态代码证据，未做原生运行和实机截图核对。旧热力图阶段 CI 不验证本次候选的手势行为。 |
| 周末永续与延长时段 | 已实现 Trade.xyz、Binance TradFi、Polymarket 周末报价，以及百度夜盘、东方财富备用快照和腾讯延长时段补价。`WeekendPerpQuoteService.swift`、`BaiduExtendedQuote.swift`、`EastmoneyExtendedQuote.swift`、`TencentExtendedQuoteTests.swift` | 旧周末行情阶段仅 Swift 测试通过。实时源可用性、源切换、时效与节假日边界待运行态核对。 |
| 行情源优先级与回退 | 静态对照 Lite 与 Mac：常规行情均以腾讯批量报价为主；美股延长时段均含百度与东方财富路径，Mac 还在特定时段使用腾讯 `pandata`/收盘回退、BOATS 和同会话缓存；周末两端均支持 Trade.xyz、Binance TradFi、Polymarket，并按新鲜度和会话筛选；Mac 分钟图另有百度回退。当前没有发现 Mac 缺少 Lite 现有主要行情来源。 | 这是源码层面的路径比较，不能证明实时报价可用或网络失败时实际切换成功。每个来源的时效、市场日与错误边界仍需原生运行验收。 |
| 市场天气样本 | Mac 将天气样本选择从普通指数关注列表拆开并独立持久化，默认三大美股指数，排除 Lite 同样剔除的富时中国 A50。另从腾讯 rank 接口解析天气专用动态指数，动态项只进入天气选择/评分，不扩展普通指数列表；未知已选项在临时缺报价时保留，只有 `open` 且抓取不超过 120 秒的报价计入样本。Lite 的 `extraIndices` 所覆盖沪深/港股标的在 Mac 有对应的直接报价代码。 | 动态选项 UI 和腾讯分类/状态数据质量尚未原生核对；Lite 与 Mac 的额外指数缓存路径不同，实时故障回退还需运行态检查。 |
| 市场和组合图表 | 源码包含多周期个股与指数图表、分时/五日分钟坐标、交易时区显示、刷新、同日昨收和成本参考线；组合走势图按所选币种转换，支持小窗口、全日和五日区间坐标，并保留稀疏采样数据。`Views/MarketSecurityHistoryChart.swift`、`Services/ChartMinuteHistoryService.swift`、`Views/PortfolioWeightedTrendView.swift` | 这是代码静态核对，不证明实时数据完整、图表操作和布局已原生运行。跨日/午休映射和 FX 缺失状态仍需原生验证。 |
| 自选、持仓、指数与交易录入 | Lite 对应的紧凑/宽松两态已逐项复核：Mac 股票自选紧凑态保留迷你分时，宽松态内嵌现有完整多周期图表；两态均可逐美股切换常规/所选时段报价，并显示 session 图标与标题，状态按 ticker 存于当前界面内存，详情页继承同一选择；自选分享也沿用每只 ticker 的 session 选择。切换行情数据模式会清空 ticker 的常规时段 override，与 Lite 一致；手动估值不冒充 0.00% 涨跌。常规报价使用独立 regular quote 或扩展 quote 携带的 regular baseline；行内价格和涨跌使用所选报价，紧凑图昨收线及宽松/详情图昨收参考使用同日常规报价，紧凑图另保留持仓成本线且不让成本拉伸分时尺度。迷你分时补齐淡色面积填充和末点标记；宽松图在行情暂停时提供按需加载。指数卡宽松态和持仓卡两种密度均有分时预览，持仓详情图表入口保留。空态仍是中性虚线基线，失败刷新保留最近有效点；指数成功 series 缓存 TTL 对齐 Lite 为 90 秒。交易录入和融资显示另有实现。`Views/ContentView.swift`、`Views/MarketSecurityHistoryChart.swift`、`Views/WatchlistSparkline.swift`、`Views/WatchlistShare.swift`、`Services/IndexMinuteHistoryService.swift` | 这是静态路径核对；刷新/暂停、路由、布局高度、session label 与实际分时结果尚未原生交互验收。 |
| 交易时段与图标 | 五类 session 分别是 regular、pre-market、after-hours、overnight、weekend；状态胶囊、时钟弹层和分享卡复用同一图标/标题映射。按 Lite glyph 结构逐项核过，Mac 的 regular 屋檐闭合；周末/月亮矢量细节略有差别，但类别、状态与入口对应。Mac 每票常规时段开关入口比 Lite 更完整。周末/休市标题区分真实周末，并补入 Lite CNY/HKD 2027 假日与半日市表。`Support/MarketSessionPresentation.swift`、`Support/MarketTradingStatus.swift` | glyph 轮廓有路径断言、日历和映射有测试代码；无原生窗口像素对比，且 Lite 2027 内地日历自身仍属临时安排。 |
| 股票、ETF 与代币图标 | 导入 Lite 缺失的 344 个 ticker 图标及 25 个 issuer 标记，增加 476 条 ETF issuer 映射和 Lite 旧 ticker alias；股票分享、热力图与股票代币 artwork 共用 resolver。美股 token stage 使用 Lite 原始 597 项 pool；A 股/港股 stage 使用 Lite 各 24 个 token。上轮未提交候选把 stage 在进入和换市场时洗牌，改为 Lite 的 74×70 槽、54 点图标与每项 5 秒移动 74 点，并补 Lite 紧凑 orbital X 图形。BF.B 与 BRK.B 的点/连字符归一化及 BRK.B artwork 已补齐。没有 artwork 的标的使用 ticker fallback，不从列表中过滤。`Support/HoldingShareLogoLibrary.swift`、`Support/StockTokenCatalog.swift`、`Resources/token_pool_us.json`、`Resources/Logos`、`Resources/ShareLogos`、`Resources/HeatmapLogos` | pool 有 597 项唯一性/代表 ticker 测试代码；新增随机行池保真测试。JSON 与 Lite 静态比对通过；未执行 Swift 测试或逐个视觉检查资源。 |
| 分享卡片 UI | 组合分享改为 Lite 风格的单张长卡：品牌/日期、收益率与盈亏计数、按市值排序的轨道 medallion、仓位分布条、全量明细账；stage 金属币缘、倾斜、瓷面及投影已补到 Lite 的层次，分布条等待行情槽改成定宽虚线空槽。15 只以上列出前 8 只并合并显示长尾占比。分布条对盈利仓位按排名减淡、亏损保持实色，无有效市值时标明未计入数量。浅深色使用固定品牌配色，盈亏颜色不跟随交易所红绿偏好。盘中 summary 按逐项昨收成本加权，周末美股按 PERP→周末参考→常规报价取价；保留 Mac 展示币总金额、持仓原币单项金额、金额开关与缺数状态。`Views/PortfolioCompositionShareCard.swift`、`Views/HoldingsProfitCollage.swift` | 有布局容量、权重、周末口径和剪贴板测试代码；当前候选未运行原生渲染或测试，也没有 Lite/Mac 图片并排像素验收。 |
| 资讯与论坛 | 已实现关注、快讯、外媒、论坛和收藏入口，外媒 RSS/Atom、翻译、屏蔽、归档和分享。近期代码增加论坛公开网页搜索回退，并限制请求目标到已验证站点；移除了资讯状态卡中的重复频道开关。`FinanceNewsDesk.swift`、`InternationalNewsService.swift`、`FinanceFeedArchive.swift`、`EastmoneyLiveContextService.swift`、`EastmoneyLiveContextTests.swift`、`FinanceNewsShareTests.swift`、`ContentView.swift` | 归档、分享和部分论坛解析有测试代码。外部源可用性及翻译权限回退待运行态核对。 |
| 已实现收益 | 已实现按标的和逐笔统计、胜率、金额盈亏比例、排序和交割分享。两端卖出成本释放规则均为加权平均成本；Mac 交易现金、股数、成本释放、逐笔盈亏和汇总展示改用 `Decimal`，手工/语音录入的精确十进制值随 JSON 与现有 CSV/OneDrive schema 持久化；CSV 成交金额沿用 Lite 的账本字段及容差规则，旧 JSON 的买卖金额由股数和价格重建。卖出预检和重放统一严格按十进制持仓数校验，OneDrive merge 以 Decimal 数值检查同 ID 冲突并忽略仅文本小数位差异。已实现汇总直接结算到当前展示币种：同币种流水无需 FX，跨币种流水要求有效汇率，缺少换算或存在未核算流水时隐藏不完整金额汇总；隐藏分享金额时仍可分享胜率和数量。`RealizedReturnsCard.swift`、`RealizedReturnShareView.swift`、`PortfolioViewModel.swift`、`PortfolioLedgerCSV.swift`、`PortfolioRealizedPerformanceTests.swift`、`LedgerCSVTests.swift` | 规则与边界夹具有测试代码；本云端没有 Swift/Xcode 工具，尚未执行当前候选的原生编译、测试或账户数据迁移验证。`Decimal` 与 Lite 的 BigDecimal DECIMAL128 实现不同，仍需在原生测试中核对长流水和边界数值。 |
| OneDrive 与流水 | 已实现持仓快照上传、流水备份/恢复和失败重试；候选包含负现金流水持久化修正。`PortfolioAssetSnapshot.swift`、`OneDriveLedgerBackup.swift`、`OneDriveLedgerTests.swift`、`PortfolioLedgerStore.swift` | 静态及隔离测试代码覆盖文件格式和现金边界。授权、真实账号上传下载及跨设备恢复待验收。 |
| 外观与版本亮点 | 已实现系统、浅色、深色主题、Lite 风格行情卡和版本亮点。`DashboardAppearance.swift`、`MacVersionHighlights.swift`、`DashboardAppearanceTests.swift` | 主题模型有测试。真实窗口截图和布局待验收。候选另有可选合成预览夹具，不能替代真实窗口截图。 |

## 本轮新增的静态核对

- 应用入口位于 `Sources/MacPortfolioDashboard/App/MacPortfolioDashboardApp.swift`，`@main` 类型为 `MacPortfolioDashboardApp`。这是源码入口定位，不代表已验证安装包启动。
- 个股扩展图表 `Views/MarketSecurityHistoryChart.swift` 已实现 46 秒轮询、以交易所时区格式化、分时/五日按真实分钟间隔定位、A 股和港股午间压缩、五日会话分段、最近点选中、失败刷新保留兼容旧数据、重试入口。K 线使用独立顺序坐标。分时昨收仅在参考报价符合当日和报价基准校验时展示，成本线独立保留。
- Lite `StockChartPanel.kt` 的 `primary = periods.take(5)` 和 `more = periods.drop(5)` 对应 Mac 直接显示分时、五日、日K、周K、月K，并在“更多”中显示市场支持的其余周期。两端代码结构目前有静态对应；没有真实窗口截图来证明视觉等同。
- `Views/PortfolioWeightedTrendView.swift` 将组合数据转换到当前显示币种后直接格式化，不重复换汇；正基线才显示百分比；选点按最近时间保留，刷新失败保留原有兼容数据。该描述是代码证据，FX 实时可用性和图表正确性仍待运行验证。
- 行情来源静态对照没有发现 Mac 省略 Lite 已有主来源的情况。美股延长时段中 Mac 比 Lite 多出腾讯 `pandata`/常规收盘补位、BOATS 缺口填补与同会话历史缓存；Mac 分钟图在腾讯无数据或数据异常时有百度补位。它们是额外 fallback，不代表来源实时可用性已验收。
- 收益口径对照确认，两端账户未实现收益方向均为持仓现值减成本，卖出实现收益均按加权平均成本释放；区间收益都以窗口起始持仓、窗口内买卖净额与窗口末市值结算，并排除报价时间之后的未定价交易。Mac 已将 USDCNY 与 USDHKD 更新改为成对接收和单调时间校验；单边、无效、未来过远或旧时间报价不会覆盖上次完整汇率对。只有带有成对来源时间的保存汇率才作为已确认缓存使用。已实现汇总在流水币种等于展示币种时直接使用原币，跨币种才依赖成对 FX；缺 FX 时跨币种汇总不展示部分金额。非美元组合的资产走势采样和补线同样要求有不超过 7 天的成对汇率。Mac session 未实现收益现已将股数、成交额、现金调整、窗口起始资产与 FX 聚合改为 `Decimal`，报价与外汇输入仍来自 Double；Lite 使用 DECIMAL128 BigDecimal，原生长流水测试尚未运行。
- 已实现收益的金额汇总还需保持 Lite 的完整性门槛：存在待核算卖出或跨币种 FX 缺失时显示占位符，不将已知项目子集伪装成完整总额；盈利比例条仅在完整且净盈为正时显示。单笔流水和待核算计数仍可查看。
- 天气选项已补入腾讯 rank 动态指数，按代码去重并单独缓存；失败刷新沿用缓存选项，动态样本超过 120 秒或非 `open` 状态时不参与评分。Lite 从 `extraIndices` 缓存补入的已知沪深/港股指数，在 Mac 有相应直接报价路径；两端缓存/补价实现不同，网络故障时的运行态行为仍待核对。
- 最终加权趋势代码用市场交易时段作为全日和五日 x 轴，设置交易时段内位置，避免休市时段拉宽图表；小窗口也按交易时间定位并保留稀疏点。成本线仅在当前图表价格范围内绘制，图表周期/组合输入变化时不会短暂显示不兼容旧数据。持仓详情路由 `ContentView.swift` 已将参考报价传给图表，以便校验同日昨收。上述均为源码检查，不是 native UI 运行证据。
- 指数详情路由可从配置指数行和资讯指数入口打开；新闻详情含交易、加入自选和指数详情等入口。`Views/FinanceNewsDesk.swift`、`Views/ContentView.swift` 中可见具体路由。自选详情与热力图检查器也调用共享个股图表。上述为静态入口核对，不代表每条路由已实机点击验收。
- `Views/HoldingsProfitCollage.swift` 连接组合分享生成器和按钮，`ContentView.swift` 有面板入口。图像布局在 `Views/PortfolioCompositionShareCard.swift`，但没有当前候选的原生截图或实物图像验收。
- 分时刷新调度仍需单独对齐：Lite 由可见行共享约 1.2 秒调度，底层行情数据新鲜度约 45 秒；Mac `WatchlistSparkline` 的视图任务约每 45 秒轮询。需要证明两者在可见行更新延迟、后台请求和视图离屏取消上等价，或做最小修正。当前没有将这项差异判为已完成。
- 当前候选另包含热力图行业钻取和视口交互提交 `85b95da`、`ff37ff9`、`8c16892`；其中 pinch zoom 有界，平移和点选命中受当前可见视口约束。此为源码行为，不等同于触控板、鼠标和截图的原生验收。
- 组合趋势的模型投影只在可确认 USD 汇率时构造：`Stores/PortfolioViewModel.swift` 的 `weightedTrendProjection` 依赖 `confirmedUSDRate`，将持仓、现金及成本投影到显示币种；历史数据服务由 `Services/PortfolioWeightedHistory.swift` 负责。FX 缺失时 UI 显示等待/重试状态。尚未证明任何给定实时汇率源在本机运行时始终可用。
- 负现金流水支持及备份写入位于 `PortfolioLedgerStore.swift`、`OneDriveLedgerBackup.swift`，`1ab79d3` 调整保存及备份校验以支持 Lite 兼容的负现金流水；`5fc3167` 按 JSON 实际时间精度核对存储时间戳，同时保留对备注和日期修改的保护。Linux 本地存储 smoke 已覆盖写入、重载、恢复、超卖拒绝和编辑检测，但不代表 macOS 应用或真实 OneDrive 账号通过。

## 近期候选改动

- `44b1c75` 让自选分享沿用逐 ticker session 选择；已实现汇总改为当前展示币直接聚合，同币种无需 FX、跨币种仍要求有效换算。
- `e123c9d` 补齐紧凑迷你分时面积与末点，宽松图暂停时可点按加载；分享分布条补缺数空槽与 Lite 盈利排名透明度。
- `c06fa25` 按 Lite 组合分享卡改版，补盘中逐项昨收成本加权、周末美股取价优先级、长列表尾部汇总；缺 FX 时保留单票原币收益、抑制不完整汇总。并修复手动估值假 0% 及行情模式切换后时段 override 残留。
- `9b7508c` 将 session 起始资产保留为 Decimal 直至完成 FX 换算；`19a1787` 将 session P&L 的股数、成交额、现金调整与估值聚合改用 Decimal。
- `bae928a` 补 BF.B/BRK.B ticker artwork 映射与 BRK.B 资源；`54d8794` 补齐 regular session glyph 屋檐闭合。
- `d7c8f42` 记录 watchlist 昨收参考、成本线缩放及分时密度核对；`0c934e0` 对齐紧凑分时基准线和 y 轴尺度，`9a7a469` 对齐宽松/详情昨收参考与手动报价规则。
- `869512de561a10850e655f2a516df9a54f19fd2f` 区分暂停自动刷新与手动行情请求，并增加偏好持久化及一致性测试。`728413a` 已将数据状态页手动刷新按钮接到手动行情和指数刷新入口。
- `c6caf38` 增加论坛公开网页检索回退，`7701c38` 将请求限制到验证过的公开站点。
- `2ca7853` 增加可选的合成数据原生预览夹具，覆盖主题选择器、行情模式卡片和资讯分享图。
- `5fc3167` 修复流水恢复前的保存校验，比较 JSON 时间戳实际保存精度，同时继续检测日期和备注编辑。

## 打包尝试

- 本地执行 `./script/package_release.sh`，脚本在 `script/build_and_run.sh` 第 30 行因 Linux 云端找不到 `swift` 而退出，状态码 127；环境同时没有 `xcodebuild`。`dist` 未创建，工作树无构建产物。此尝试没有推送代码或启动 GitHub workflow。
- 这台机器是 Linux，无法通过下载 Swift 编译器补上 macOS SDK、AppKit/SwiftUI、codesign、`ditto`、`lipo` 与 `hdiutil` 等打包依赖；原生打包需 macOS runner。
- `a0103cc` 增加 Graph PUT 协议 mock 覆盖，验证持仓快照文件上传请求。
- `eb0e0fc` 删除资讯状态卡中重复的频道开关，筛选保留在主资讯工具栏。

## CI 记录

- 已实现收益阶段 `51923471938` 通过。[运行记录](https://github.com/Longwishine/langlicai/actions/runs/51923471938)
- 热力图阶段 `51924108464` 通过。[运行记录](https://github.com/Longwishine/langlicai/actions/runs/51924108464)
- 周末行情阶段 `51924816258` 仅 Swift 测试通过，签名校验失败。[运行记录](https://github.com/Longwishine/langlicai/actions/runs/51924816258)
- 较早 ARM 运行 `51963113883` 基于 `654e86b`，运行 364 项测试时因旧流水保存校验拒绝负现金测试夹具而失败。后续 `1ab79d3` 修正了相关保存和备份校验。[运行记录](https://github.com/Longwishine/langlicai/actions/runs/51963113883) · [修正提交](https://github.com/Longwishine/langlicai/commit/1ab79d3e9c13d6ff5aebe7313d785f39a1261d51)
- `1ab79d3` 的 ARM 运行 `51994388428` 已取消，后续候选运行取代它。[取消的旧运行](https://github.com/Longwishine/langlicai/actions/runs/51994388428)
- ARM 运行 `51995524773` 指向旧候选 `2ca7853`，不是当前候选；旧 ARM 队列记录 `51995524773`、`51996886727` 和替代候选分支 `52048628076` 均不能当作当前完整验证。`52048628076` 的 macOS 26 hosted runner 申请未进入步骤；`51997188830` 等较早运行也不是当前头。当前候选 `44f1b3c` 尚无对应的完整原生 CI 或 package 验证结果。不得以排队、零步骤 runner 失败、旧头测试或语法解析替代当前完整验证。
- Mac `3.0.17` 发布构建成功，但验证的是基线提交 `8c5c59e`，不能代替候选分支验证。

## 隔离检查

- Linux 本地流水 smoke 检查已覆盖负现金写入、重载与恢复、超卖拒绝，以及流水保护对备注和日期编辑的识别。这是隔离的本地存储检查，不是 macOS 原生 CI 或真实账号检查。[保护修复](https://github.com/Longwishine/langlicai/commit/5fc3167df1b45829e36dd845cb3f9846280b63b8)
- `a0103cc` 的 Graph 协议测试用 URLProtocol stub 断言 `portfolio-holdings-v1.json` 的 PUT 和 JSON Content-Type。该 mock 覆盖请求契约，不证明真实 OneDrive 授权或上传成功。[测试提交](https://github.com/Longwishine/langlicai/commit/a0103cc9ef66b87de4d23ab0250afd0b92c34f02)
- 2026-12-26 19:24 UTC 的公开 AAPL 探测中，Trade.xyz 经 Hyperliquid 返回 HTTP 200 和标记价 `344.14`（时间取本地观测时刻）；Binance TradFi 返回 `344.61`（来源时间 `19:24:13.824Z`）；Polymarket 返回 `344.16`（来源时间 `19:24:14.119Z`）。三个样例均在预期新鲜度窗口内。这只验证了一次公开样例响应，未验证 Mac 端集成或非活跃夜盘备用路径。
- 另一次只读公开探测确认腾讯 AAPL 报价解析到 `AAPL.OQ`，合格的腾讯日 K 请求返回 120 根，数据截至 2026-12-24。公开腾讯五日分钟 payload 经 Mac 项目真实 `TencentMinuteHistory` parse 代码及 Linux 上最小适配的 `USMarketHours`/交易日历处理后，保留了 12 月 18、21、22、23、24 日，并保留 12 月 24 日截至美东 13:00 的 211 分钟间隔；源 payload 有到 16:00 的行。这是服务端响应和解析/会话过滤的隔离探测，不是 macOS App 运行测试、GUI 检查或对其他标的/日期的保证。

## 最近一次候选验证状态

- Intel compile-only 运行 `52099127760` 成功，但检查的是旧提交 `ddc4faf76c061a98661a52c5c3f7be9c8f81a90d`，没有执行 Swift 测试或生成安装包。
- 完整 Swift 测试运行 `52100803363` 检查 `ff61adb2e30136ae8ea11be6794b9f8a349ec834`，383 项测试报告 29 条断言问题。后续修正了分享卡原币显示和汇率夹具。
- 运行 `52134432561` 和 `52136860869` 分别在 `HoldingsProfitCollage.swift` 的汇率换算方法访问级别和转换元组的 nil 类型推断处编译失败。`073df26` 与 `4600700` 修正了两处源码问题；`4600700` 未重新通过原生编译或测试。
- `52137274348` 在等待 runner 时按用户要求取消。之后只完成本地 Swift 语法解析、差异检查和源码更新 `23e2bfc`，没有再触发 GitHub 构建。候选完整原生测试、截图、签名通用包均待验收。
- 公开腾讯 `us.INX` 响应经生产指数分钟解析代码验证，保留了 2026-12-18、21、22、23、24 日五个交易日；12 月 24 日只保留到美东 13:00 的常规交易分钟。此为公开载荷的隔离解析检查，不证明 App 图表显示或安装包运行。
- `718b087` 的生产组合数据合并隔离检查覆盖混合美股/港股周线、月线和日线分组。修正前组合数值为 `35, 35, 115, 155`，修正后为 `35, 155`，以避免同一市场日按不一致时区重复分组。该检查是数据合并路径验证，不是 UI 运行测试。
- `4172cf3` 修正美国独立日前一交易日规则。基于生产日历核对交易所公布的 2025–2027 假日与提前收市表：2026-07-02 正常交易至 16:00 ET，07-03 休市；2025-07-03 提前至 13:00 ET 收市。`b92208a` 另修正指数分时昨收被放入“成本”标签的问题。此为生产日历/解析检查和源码修正记录，不代表 macOS UI 测试。[NYSE 2025–2027 假日与提前收市表](https://ir.theice.com/press/news-details/2024/NYSE-Group-Announces-2025-2026-and-2027-Holiday-and-Early-Closings-Calendar/default.aspx)
- `273ac7d` 让组合趋势分享图复用屏幕图表的时间坐标、分段和金额显示状态。此为源码变更，当前没有对应的原生截图或分享图片验收。

## 最新运行状态

- 最近的 GitHub run [52137274348](https://github.com/Longwishine/langlicai/actions/runs/52137274348) 已取消；只读检查 `gh run list` 未显示排队或执行中的 run。用户要求在源码差距完成且能预判不会失败前不打包，因此没有启动新 workflow。
- 最近一次成功的 compile-only run [52099127760](https://github.com/Longwishine/langlicai/actions/runs/52099127760) pinned 到旧提交 `ddc4faf76c061a98661a52c5c3f7be9c8f81a90d`，没有执行测试或生成安装包，不能代表当前候选。
- `52136860869` 和 `52134432561` 失败在旧候选的编译问题，相关源码已修正；这些旧结果不代表本地代码候选 `2d99593`。当前 GitHub 上的旧 `codex/mac-lite-parity` 头仍为 `d00606f`，最新本地候选尚未推送；`gh run list` 只显示已结束的旧 SHA run，没有新候选 run。Linux 云端没有 `swift` 或 `xcodebuild`，故无法在本机做 macOS 预检。为避免给用户制造新的失败构建通知，没有推送或启动 workflow。
- `macos.yml` 的人工 workflow dispatch 可以选择只跑原生测试且不打包，但它只能 checkout GitHub 上的 branch/tag；本地未推送的候选 SHA 没有可精确选择的 dispatch ref。普通 push 会执行完整 package workflow，当前未推送是为了不在候选尚无原生预检时触发该构建。

## 待完成

当前待办包括针对候选完整代码头的原生 CI、真实窗口交互与截图核对、分享拼图实物检查、真实 OneDrive 账号流程验证，以及实时行情源和交易时段边界检查。合成预览夹具、Swift 语法解析、隔离 smoke 和静态路由证据不代表运行态完成，也不足以确认端到端视觉一致或线上服务行为。
