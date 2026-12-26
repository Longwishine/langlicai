# Mac 与 Lite 对齐验收

## 源码基线

- Lite `1.3.9-r6`，构建号 `129`，源码 `052979db445f881a11b67a8b53ef8e9646630d30`。[源码](https://github.com/Longwishine/langlicai-lite-android/tree/052979db445f881a11b67a8b53ef8e9646630d30) · [公开安装包](https://github.com/Longwishine/langlicai-lite-releases/releases/tag/v1.3.9-r6)
- Mac 主线 `mac-v3.0.17`，源码 `8c5c59e`。核对时公开安装包最新为 `3.0.14`，`3.0.17` 的发布流水线仍在运行。[主线标签](https://github.com/Longwishine/langlicai/tree/mac-v3.0.17) · [发布流水线](https://github.com/Longwishine/langlicai/actions/runs/51960924274)
- 功能分支 `codex/mac-lite-parity`，工作期间保持草稿状态。[对齐 PR](https://github.com/Longwishine/langlicai/pull/1)

## 对照记录

| 范围 | Mac 缺口与已补实现 | 当前验收 |
| --- | --- | --- |
| 热力图 | 用 Lite 的 500 只成分股、三级 GICS 和徽标替换原有约 140 只标普成分股目录。补了分批优先加载、行业钻取、自选高亮、成分股搜索和热力图分享。 | 目录、层级、图像资源与前一阶段原生测试通过。搜索与分享需验收当前分支。 |
| 周末行情 | 接入 Trade.xyz、Binance TradFi、Polymarket 并按顺序校验时间、代码与价格区间。补充现货参考、图块和持仓来源标签。 | 隔离行情样例和前一阶段原生测试通过。 |
| 美股盘前、盘后与夜盘 | Mac 原先优先百度分时行情并由腾讯补价。补入 Lite 使用的百度夜盘合并源、东方财富备用快照和 BOATS 夜盘补价。东方财富未提供成交时间的快照不会写入已确认成交归档。 | 需验证各时段的来源、交易日、缓存与估值。 |
| 已实现收益 | 增加按标的汇总、逐笔切换、胜率、金额盈亏比例、排名及 1080 × 1920 分享图。胜率排除持平和未核算记录。 | 财务口径隔离测试和前一阶段原生测试通过。 |
| 自选、持仓与指数 | 增加 Smartbox 搜索、持仓筛选、自选持久排序、加入时价及持仓开仓基准、迷你分时、紧凑/详细视图、完整自选分享清单。 | 分时转换、报价与本地排序已作源码和隔离复核。仍需在原生界面逐项验收。 |
| 资讯 | 对齐关注、快讯、外媒、论坛、收藏入口。新增 31 家外媒、腾讯持仓快讯、股吧、关键词和来源屏蔽、翻译、SQLite 永久归档与原文二维码分享图。 | RSS、Atom、外部实体、失效链接、去重及重启后的收藏、点赞、已读、翻译、删除通过隔离验证。论坛多源回退和翻译覆盖仍需核对。 |
| 界面与分享 | 增加系统、浅色和深色主题。同步 Lite r6 无晕影海浪图标、115 枚 A 股徽标、Watchlist 系列分享标题规范、无边框趋势统计、高级行情点阵卡片和冷启动双版本亮点。 | Swift 语法检查通过。原生图像测试、窗口尺寸和主题还需实机验收。 |
| 网络与数据状态 | 增加冷启动网络检测、国内网络下切换只看盘中、分数据源状态、周末采用计数和时间。 | 已核对触发条件和来源记录。仍需补齐个股 K 线、组合回填等状态的覆盖。 |
| OneDrive | Mac 已有与 Lite 兼容的流水备份与恢复。本次增加仅同步持仓、备份流水并同步持仓，以及失败后单独重试，使用双方共同的应用文件夹与快照格式。 | 空仓、空估值、现金负值、小数和人民币分四舍五入通过隔离验证。真实账号未参与验证。 |
| 其余项目 | 已确认还需复核资产走势图全天、5 日、周 K，个股和指数图表的长周期，论坛与翻译回退，交易录入和融资显示，Android 同设备的持仓读取语义及两端界面效果。 | 待完成。 |

## 云端验收进度

- 已实现收益阶段通过原生测试。[CI](https://github.com/Longwishine/langlicai/actions/runs/51923471938)
- 热力图阶段通过原生测试。[CI](https://github.com/Longwishine/langlicai/actions/runs/51924108464)
- 周末行情阶段的原生测试通过。同轮安装包签名校验失败，后续主线更换校验公钥。[CI](https://github.com/Longwishine/langlicai/actions/runs/51924816258)
- Intel 主线 Swift 编译完成后，原生图像测试遇到 Metal 驱动断言。使用 Intel 编译检查代码，并用 ARM 运行完整测试与签名打包。[Intel 主线构建](https://github.com/Longwishine/langlicai/actions/runs/51959502007) · [Intel 编译检查](https://github.com/Longwishine/langlicai/actions/runs/51961351868)
- Linux 隔离样例使用虚构持仓和公开格式，不依赖账本、账号或设备。当前分支仍需完整测试、通用打包及应用内流程验收。
