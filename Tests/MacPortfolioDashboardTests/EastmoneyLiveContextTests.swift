import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("东方财富联网检索上下文", .serialized)
struct EastmoneyLiveContextTests {
    @Test("自然语言规划能识别股票目标和股吧意图")
    func plannerFindsMentionedSecurityAndMarketIntent() {
        let reference = EastmoneySecurityReference(
            code: "300308",
            name: "中际旭创",
            market: .chinaA,
            isHolding: true
        )
        let plan = EastmoneyLiveContextPlanner.makePlan(
            question: "最近中际旭创的股吧讨论氛围如何",
            conversationContext: "",
            references: [reference]
        )

        #expect(plan.shouldFetch)
        #expect(plan.references.map(\.code) == ["300308"])
        #expect(plan.candidateKeywords.contains("中际旭创"))
    }

    @Test("自选目录会作为联网检索的可识别目标")
    func plannerIncludesTrackedSecurityScope() {
        let reference = EastmoneySecurityReference(
            code: "688111",
            name: "金山办公",
            market: .chinaA,
            isTracked: true,
            isFavorite: true
        )
        let plan = EastmoneyLiveContextPlanner.makePlan(
            question: "帮我看看我的自选股最近有什么消息",
            conversationContext: "",
            references: [reference]
        )

        #expect(plan.shouldFetch)
        #expect(plan.references.contains { $0.code == "688111" && $0.isTracked && $0.isFavorite })
    }

    @Test("组合级问题把东财识别为来源并补齐直接持仓关键词")
    func portfolioScopeExpandsHoldingQueries() {
        let plan = LiveSearchPlan(
            queries: [
                LiveSearchQuery(
                    query: "东方财富 股吧 相关资讯",
                    channels: [.guba, .eastmoneyNews]
                )
            ],
            shouldSearch: true,
            includeQuotes: false
        )
        let references = [
            EastmoneySecurityReference(code: "MSFT", name: "微软", market: .us, isHolding: true),
            EastmoneySecurityReference(code: "NVDA", name: "英伟达", market: .us, isHolding: true),
            EastmoneySecurityReference(code: "NIO", name: "蔚来", market: .us, isHolding: true),
            EastmoneySecurityReference(code: "300059", name: "东方财富", market: .chinaA, isTracked: true)
        ]

        let expanded = EastmoneyLiveContextPlanner.ensurePortfolioCoverage(
            plan,
            question: "你能不能看到我的持仓，去东财和股吧看看相关资讯，做一份简报给我",
            references: references,
            maximumTargets: 3
        )

        #expect(expanded.shouldSearch)
        #expect(expanded.includeQuotes)
        #expect(expanded.queries.count == 3)
        #expect(expanded.queries.contains { $0.query.contains("微软") && $0.query.contains("MSFT") })
        #expect(expanded.queries.contains { $0.query.contains("英伟达") && $0.query.contains("NVDA") })
        #expect(expanded.queries.contains { $0.query.contains("蔚来") && $0.query.contains("NIO") })
        #expect(!expanded.queries.contains { $0.query.contains("300059") })
    }

    @Test("组合范围中的东财是检索来源而不是自动选中的东方财富股票")
    func providerMentionDoesNotBecomeSecurityTarget() {
        let plan = EastmoneyLiveContextPlanner.makePlan(
            question: "能不能看到我的持仓，去东财和股吧看看相关资讯",
            conversationContext: "",
            references: [
                EastmoneySecurityReference(code: "MSFT", name: "微软", market: .us, isHolding: true),
                EastmoneySecurityReference(code: "300059", name: "东方财富", market: .chinaA, isTracked: true)
            ]
        )

        #expect(plan.shouldFetch)
        #expect(plan.references.contains { $0.code == "MSFT" })
        #expect(!plan.references.contains { $0.code == "300059" })
    }

    @Test("非金融问题不会生成东财兜底检索")
    func fallbackPlanSkipsNonFinancialQuestion() {
        let plan = EastmoneyLiveContextPlanner.fallbackPlan(
            question: "帮我写一封给客户的感谢邮件",
            conversationContext: "",
            references: []
        )

        #expect(plan.queries.isEmpty)
        #expect(plan.origin == "local_no_search")
    }

    @Test("论坛搜索备用仅接受对应标的的规范公开链接和来源时间")
    func publicForumFallbackRequiresCanonicalLinkAndSourceTime() {
        let reference = EastmoneySecurityReference(
            code: "300308", name: "中际旭创", market: .chinaA, isHolding: true
        )
        let html = """
        <h3 class="c-title"><a href="https://guba.eastmoney.com/news,300308,10001.html">中际旭创投资者讨论</a></h3>
        <h3 class="c-title"><a href="https://guba.eastmoney.com.evil.example/news,300308,10002.html">中际旭创假链接</a></h3>
        <h3 class="c-title"><a href="https://guba.eastmoney.com/news,300750,10003.html">其他公司讨论</a></h3>
        <h3 class="c-title"><a href="https://xueqiu.com/123456/10004">中际旭创雪球讨论</a></h3>
        <h3 class="c-title"><a href="http://xueqiu.com/123456/10005">中际旭创非安全链接</a></h3>
        """

        let candidates = EastmoneyLiveContextService.publicForumSearchCandidates(
            in: html, reference: reference, acceptedCodes: ["300308"]
        )

        #expect(candidates.map(\.url.absoluteString) == [
            "https://guba.eastmoney.com/news,300308,10001.html",
            "https://xueqiu.com/123456/10004"
        ])
        #expect(EastmoneyLiveContextService.publicForumPublicationDate(
            in: #"<time datetime="2026-09-01T09:30:00+08:00">"#
        ) == shanghaiDate(year: 2026, month: 9, day: 1, hour: 9, minute: 30))
        #expect(EastmoneyLiveContextService.publicForumPublicationDate(in: "<article>无发布时间</article>") == nil)
    }

    @Test("股吧清洗保留有效内容并过滤标签、表情、文章类和其他股吧", .timeLimit(.minutes(1)))
    func serviceCleansAndMatchesGubaRecords() async throws {
        let session = makeStubSession { request in
            guard let url = request.url else { return Data(#"{}"#.utf8) }
            if url.host == "gbapi.eastmoney.com" {
                return Data(
                    """
                    {
                      "time":"2026-09-01T10:00:00+08:00",
                      "count":2,
                      "bar_info":{"QCode":"300308","ShortName":"中际旭创"},
                      "re":[
                        {
                          "post_id":1001,
                          "post_type":0,
                          "post_state":0,
                          "post_content":"$中际旭创(SZ300308)$ #讨论# 关注回购公告[赞] 👍🚀",
                          "post_publish_time":"2026-09-01 09:00:00",
                          "post_last_time":"2026-09-01 09:30:00",
                          "post_like_count":3,
                          "post_comment_count":1,
                          "post_from":"网页版",
                          "post_guba":{"stockbar_code":"300308"},
                          "reply_list":[
                            {
                              "reply_id":2001,
                              "reply_time":"2026-09-01 09:40:00",
                              "reply_text":"明天继续观察[思考]",
                              "reply_ar":"测试区"
                            }
                          ]
                        },
                        {
                          "post_id":1002,
                          "post_type":20,
                          "post_state":0,
                          "post_content":"文章类内容不应进入股吧语料",
                          "post_publish_time":"2026-09-01 09:10:00",
                          "post_last_time":"2026-09-01 09:10:00",
                          "post_guba":{"stockbar_code":"300308"},
                          "reply_list":[]
                        },
                        {
                          "post_id":1003,
                          "post_type":0,
                          "post_state":0,
                          "post_content":"其他股吧内容不应进入",
                          "post_publish_time":"2026-09-01 09:20:00",
                          "post_last_time":"2026-09-01 09:20:00",
                          "post_guba":{"stockbar_code":"300750"},
                          "reply_list":[]
                        }
                      ]
                    }
                    """.data(using: .utf8)!
                )
            }
            if url.host == "push2.eastmoney.com" {
                return Data(
                    """
                    {
                      "rc":0,
                      "data":{
                        "f43":6.52,
                        "f44":6.55,
                        "f45":6.40,
                        "f46":6.46,
                        "f57":"300308",
                        "f58":"中际旭创",
                        "f60":6.53,
                        "f116":58784529754.92,
                        "f169":-0.01,
                        "f170":-0.15
                      }
                    }
                    """.data(using: .utf8)!
                )
            }
            return Data(
                """
                {
                  "code":0,
                  "result":{
                    "cmsArticleWebOld":[
                      {
                        "code":"N1",
                        "innerCode":"300308",
                        "title":"<em>中际旭创</em> 最新公告",
                        "content":"站内资讯正文",
                        "date":"2026-09-01 09:50:00",
                        "url":"https://finance.eastmoney.com/a/N1.html"
                      },
                      {
                        "code":"N2",
                        "innerCode":"",
                        "title":"行业政策与市场风险提示",
                        "content":"泛行业资讯，不应混入目标股票上下文",
                        "date":"2026-09-01 09:49:00",
                        "url":"https://finance.eastmoney.com/a/N2.html"
                      }
                    ]
                  }
                }
                """.data(using: .utf8)!
            )
        }
        let service = EastmoneyLiveContextService(session: session)
        let reference = EastmoneySecurityReference(
            code: "300308",
            name: "中际旭创",
            market: .chinaA,
            isHolding: true
        )
        let plan = LiveSearchPlan(queries: [
            LiveSearchQuery(query: "中际旭创 股吧 最新讨论", channels: [.guba]),
            LiveSearchQuery(query: "中际旭创 最新公告", channels: [.eastmoneyNews])
        ])

        let result = await service.fetch(
            plan: plan,
            question: "最近中际旭创的股吧讨论氛围如何",
            holdings: [reference],
            trackedSecurities: [],
            now: shanghaiDate(year: 2026, month: 9, day: 1, hour: 10, minute: 1)
        )

        #expect(result.didAttempt)
        #expect(result.matchedCodes == ["300308"])
        #expect(result.context.contains("关注回购公告"))
        #expect(result.context.contains("明天继续观察"))
        #expect(result.context.contains("现价 6.52"))
        #expect(result.context.contains("涨跌 -0.01（-0.15%）"))
        #expect(!result.context.contains("👍"))
        #expect(!result.context.contains("🚀"))
        #expect(result.context.contains("中际旭创 最新公告"))
        #expect(!result.context.contains("行业政策与市场风险提示"))
        #expect(!result.context.contains("$中际旭创"))
        #expect(!result.context.contains("文章类内容"))
        #expect(!result.context.contains("其他股吧内容"))
        #expect(result.sources.contains { $0.source == "东方财富股吧" })
        #expect(result.sources.contains { $0.source == "东方财富资讯" })
        #expect(result.sources.contains { $0.source == "东方财富行情" })
    }

    @Test("站内资讯的完整正文和返回条数不会被应用侧截断", .timeLimit(.minutes(1)))
    func serviceKeepsCompleteArticleCorpus() async {
        let longTail = "站内资讯正文末尾完整标记-ARTICLE-END"
        let rows: [[String: Any]] = (0..<20).map { index in
            let content = index == 19
                ? String(repeating: "完整资讯正文片段", count: 3_500) + longTail
                : "资讯正文 \(index)"
            return [
                "code": "LONG-\(index)",
                "innerCode": "300308",
                "title": "中际旭创站内资讯\(index)",
                "content": content,
                "date": "2026-09-01 09:50:00",
                "url": "https://finance.eastmoney.com/a/LONG-\(index).html"
            ]
        }
        let session = makeStubSession { request in
            if request.url?.host == "search-api-web.eastmoney.com" {
                let payload: [String: Any] = [
                    "code": 0,
                    "result": ["cmsArticleWebOld": rows]
                ]
                return try! JSONSerialization.data(withJSONObject: payload)
            }
            return Data(#"{}"#.utf8)
        }
        let reference = EastmoneySecurityReference(
            code: "300308",
            name: "中际旭创",
            market: .chinaA,
            isHolding: true
        )

        let result = await EastmoneyLiveContextService(session: session).fetch(
            plan: LiveSearchPlan(
                queries: [
                    LiveSearchQuery(
                        query: "中际旭创 最新公告",
                        channels: [.eastmoneyNews],
                        targetCode: "300308",
                        targetName: "中际旭创"
                    )
                ],
                includeQuotes: false
            ),
            question: "查看中际旭创最新公告",
            holdings: [reference],
            trackedSecurities: [],
            now: shanghaiDate(year: 2026, month: 9, day: 1, hour: 10, minute: 1)
        )

        #expect(result.cleanedRecordCount == 20)
        #expect(result.context.contains("中际旭创站内资讯19"))
        #expect(result.context.contains(longTail))
        #expect(result.context.count > 24_000)
        #expect(result.sources.contains { $0.snippet.contains(longTail) })
    }

    @Test("股吧主帖和回复不会因为固定条数被截断", .timeLimit(.minutes(1)))
    func serviceKeepsAllValidGubaRecords() async {
        let posts: [[String: Any]] = (0..<30).map { index in
            var row: [String: Any] = [
                "post_id": 10_000 + index,
                "post_type": 0,
                "post_state": 0,
                "post_content": "有效主帖\(index)-POST-END",
                "post_publish_time": "2026-09-01 09:00:00",
                "post_last_time": "2026-09-01 09:00:00",
                "post_like_count": 1,
                "post_comment_count": 1,
                "post_guba": ["stockbar_code": "300308"]
            ]
            if index == 29 {
                row["reply_list"] = (0..<60).map { replyIndex in
                    [
                        "reply_id": 20_000 + replyIndex,
                        "reply_time": "2026-09-01 09:01:00",
                        "reply_text": "有效回复\(replyIndex)-REPLY-END"
                    ] as [String: Any]
                }
            } else {
                row["reply_list"] = [] as [[String: Any]]
            }
            return row
        }
        let session = makeStubSession { request in
            if request.url?.host == "gbapi.eastmoney.com" {
                let payload: [String: Any] = [
                    "time": "2026-09-01 10:00:00",
                    "bar_info": ["QCode": "300308", "ShortName": "中际旭创"],
                    "re": posts
                ]
                return try! JSONSerialization.data(withJSONObject: payload)
            }
            return Data(#"{"code":0,"result":{"gubaArticleWeb":[]}}"#.utf8)
        }
        let reference = EastmoneySecurityReference(
            code: "300308",
            name: "中际旭创",
            market: .chinaA,
            isHolding: true
        )

        let result = await EastmoneyLiveContextService(session: session).fetch(
            plan: LiveSearchPlan(
                queries: [LiveSearchQuery(query: "中际旭创 股吧", channels: [.guba])],
                includeQuotes: false
            ),
            question: "查看中际旭创股吧",
            holdings: [reference],
            trackedSecurities: [],
            now: shanghaiDate(year: 2026, month: 9, day: 1, hour: 10, minute: 1)
        )

        #expect(result.cleanedRecordCount == 90)
        #expect(result.context.contains("有效主帖29-POST-END"))
        #expect(result.context.contains("有效回复59-REPLY-END"))
    }

    @Test("接口兜底到股市实战时返回警告而不混入错误帖子", .timeLimit(.minutes(1)))
    func serviceRejectsFallbackBar() async {
        let session = makeStubSession { request in
            if request.url?.host == "gbapi.eastmoney.com" {
                return Data(
                    """
                    {
                      "time":"2026-09-01T10:00:00+08:00",
                      "count":1,
                      "bar_info":{"QCode":"","ShowCode":"gssz","ShortName":"股市实战"},
                      "re":[
                        {
                          "post_id":9001,
                          "post_type":0,
                          "post_state":0,
                          "post_content":"这是全市场帖子，不能冒充目标股票",
                          "post_publish_time":"2026-09-01 09:00:00",
                          "post_last_time":"2026-09-01 09:00:00",
                          "post_guba":{"stockbar_code":"gssz"},
                          "reply_list":[]
                        }
                      ]
                    }
                    """.data(using: .utf8)!
                )
            }
            return Data(#"{"code":0,"result":{"cmsArticleWebOld":[]}}"#.utf8)
        }
        let service = EastmoneyLiveContextService(session: session)
        let result = await service.fetch(
            plan: LiveSearchPlan(
                queries: [
                    LiveSearchQuery(query: "688888 股吧讨论", channels: [.guba])
                ]
            ),
            question: "688888 最近股吧怎么样",
            holdings: [],
            trackedSecurities: [],
            now: shanghaiDate(year: 2026, month: 9, day: 1, hour: 10, minute: 1)
        )

        #expect(result.didAttempt)
        #expect(result.matchedCodes.isEmpty)
        #expect(result.context.contains("688888 未返回对应股吧"))
        #expect(!result.context.contains("这是全市场帖子"))
    }

    @Test("美股股吧使用 us 前缀并保留正常资讯帖", .timeLimit(.minutes(1)))
    func serviceRoutesUSGubaAndKeepsNormalPosts() async {
        let session = makeStubSession { request in
            guard let url = request.url else { return Data(#"{}"#.utf8) }
            if url.host == "gbapi.eastmoney.com" {
                let code = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?
                    .first(where: { $0.name == "code" })?
                    .value
                guard code == "usmsft" else {
                    return Data(
                        #"{"bar_info":{"QCode":"","ShowCode":"gssz","ShortName":"股市实战"},"re":[]}"#.utf8
                    )
                }
                return Data(
                    """
                    {
                      "time":"2026-09-01 10:00:00",
                      "bar_info":{"OuterCode":"usmsft","InnerCode":"msft_3","QCode":"MSFT","ShowCode":"MSFT","ShortName":"微软"},
                      "re":[
                        {
                          "post_id":3001,
                          "post_type":1,
                          "post_state":0,
                          "post_title":"微软财报值得留意",
                          "post_content":"【微软财报】股友正在讨论云业务和指引。",
                          "post_publish_time":"2026-09-01 09:50:00",
                          "post_last_time":"2026-09-01 09:58:00",
                          "post_like_count":4,
                          "post_comment_count":2,
                          "post_from":"股吧网页版",
                          "post_guba":{"stockbar_code":"usmsft"},
                          "reply_list":[{"reply_id":4001,"reply_time":"2026-09-01 09:59:00","reply_text":"先观察云业务。"}]
                        },
                        {
                          "post_id":3002,
                          "post_type":0,
                          "post_state":0,
                          "post_title":"",
                          "post_content":"散户观点：今晚先观察，不追高。",
                          "post_publish_time":"2026-09-01 09:40:00",
                          "post_last_time":"2026-09-01 09:41:00",
                          "post_like_count":1,
                          "post_comment_count":0,
                          "post_from":"股吧网页版",
                          "post_guba":{"stockbar_code":"usmsft"},
                          "reply_list":[]
                        },
                        {
                          "post_id":3003,
                          "post_type":20,
                          "post_state":0,
                          "post_title":"文章类内容不应进入",
                          "post_content":"文章类内容不应进入",
                          "post_publish_time":"2026-09-01 09:45:00",
                          "post_last_time":"2026-09-01 09:45:00",
                          "post_guba":{"stockbar_code":"usmsft"},
                          "reply_list":[]
                        }
                      ]
                    }
                    """.data(using: .utf8)!
                )
            }
            if url.host == "push2.eastmoney.com" {
                return Data(
                    """
                    {"rc":0,"data":{"f43":507.29,"f44":512.19,"f45":506.39,"f46":510.38,"f57":"MSFT","f58":"微软","f60":513.53,"f116":3766904972129.39,"f169":-6.24,"f170":-1.22}}
                    """.data(using: .utf8)!
                )
            }
            return Data(#"{"code":0,"result":{"gubaArticleWeb":[]}}"#.utf8)
        }

        let result = await EastmoneyLiveContextService(session: session).fetch(
            plan: LiveSearchPlan(
                queries: [LiveSearchQuery(query: "微软 MSFT 股吧 最新讨论", channels: [.guba])]
            ),
            question: "最近微软的股吧讨论氛围如何",
            holdings: [EastmoneySecurityReference(code: "MSFT", name: "微软", market: .us, isHolding: true)],
            trackedSecurities: [],
            now: shanghaiDate(year: 2026, month: 9, day: 1, hour: 10, minute: 1)
        )

        #expect(result.didAttempt)
        #expect(result.matchedCodes == ["MSFT"])
        #expect(result.context.contains("微软财报"))
        #expect(result.context.contains("散户观点"))
        #expect(result.context.contains("现价 507.29"))
        #expect(!result.context.contains("文章类内容不应进入"))
        #expect(result.sources.contains { $0.url == "https://guba.eastmoney.com/list,usmsft,f.html" })
    }

    @Test("中文名称可从东方财富代码表解析宇树科技股吧", .timeLimit(.minutes(1)))
    func serviceResolvesUnitreeFromEastmoneyCodeTable() async {
        let session = makeStubSession { request in
            guard let url = request.url else { return Data(#"{}"#.utf8) }
            if url.host == "search-api-web.eastmoney.com" {
                let parameter = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?
                    .first(where: { $0.name == "param" })?
                    .value ?? ""
                if parameter.contains("codetable") {
                    return Data(
                        #"{"code":0,"result":{"codetable":[{"code":"688836","shortName":"宇树科技-W","securityType":"KCB","securityTypeName":"科创板"}]}}"#.utf8
                    )
                }
                return Data(#"{"code":0,"result":{"gubaArticleWeb":[]}}"#.utf8)
            }
            if url.host == "gbapi.eastmoney.com" {
                return Data(
                    """
                    {
                      "time":"2026-09-01 10:00:00",
                      "bar_info":{"OuterCode":"688836","InnerCode":"gs81600246","QCode":"688836","ShowCode":"688836","ShortName":"宇树科技-W"},
                      "re":[
                        {
                          "post_id":5001,
                          "post_type":1,
                          "post_state":0,
                          "post_title":"宇树回应传闻",
                          "post_content":"宇树回应相关传闻，称很多内容不实。",
                          "post_publish_time":"2026-09-01 09:50:00",
                          "post_last_time":"2026-09-01 09:55:00",
                          "post_like_count":2,
                          "post_comment_count":1,
                          "post_from":"股吧网页版",
                          "post_guba":{"stockbar_code":"688836"},
                          "reply_list":[]
                        }
                      ]
                    }
                    """.data(using: .utf8)!
                )
            }
            if url.host == "push2.eastmoney.com" {
                return Data(
                    #"{"rc":0,"data":{"f43":845,"f44":850,"f45":800,"f46":820,"f57":"688836","f58":"宇树科技-W","f60":700,"f169":145,"f170":20.71}}"#.utf8
                )
            }
            return Data(#"{"code":0,"result":{"cmsArticleWebOld":[]}}"#.utf8)
        }

        let result = await EastmoneyLiveContextService(session: session).fetch(
            plan: LiveSearchPlan(
                queries: [LiveSearchQuery(query: "宇树科技 股吧 最新讨论", channels: [.guba])]
            ),
            question: "宇树科技最近的股吧讨论如何",
            holdings: [],
            trackedSecurities: [],
            now: shanghaiDate(year: 2026, month: 9, day: 1, hour: 10, minute: 1)
        )

        #expect(result.didAttempt)
        #expect(result.matchedCodes.contains("688836"))
        #expect(result.context.contains("宇树回应"))
        #expect(result.sources.contains { $0.url == "https://guba.eastmoney.com/list,688836,f.html" })
        #expect(!result.context.contains("股市实战"))
    }

    @Test("检索规划保留 DeepSeek 返回的中文名称和代码")
    func searchQueryKeepsDeepSeekTargetNormalization() throws {
        let query = LiveSearchQuery(
            query: "微软 MSFT 股吧 最新讨论",
            channels: [.guba],
            targetCode: "MSFT",
            targetName: "微软"
        )
        let data = try JSONEncoder().encode(query)
        let decoded = try JSONDecoder().decode(LiveSearchQuery.self, from: data)

        #expect(decoded.targetCode == "MSFT")
        #expect(decoded.targetName == "微软")
    }

    @Test("真实 DeepSeek 规划将美股代码归一化为中文名称", .timeLimit(.minutes(2)))
    func liveDeepSeekNormalizesUSSecurityName() async {
        guard ProcessInfo.processInfo.environment["DEEPSEEK_LIVE_INTEGRATION"] == "1" else { return }
        let model = AnalysisAIModel.deepSeekFlash
        guard !model.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

        let plan = try? await DeepSeekAnalysisService().planLiveSearchQueries(
            question: "请查看我持仓里的 MSFT 最近股吧讨论",
            securityHints: "D|直接持仓|代码=MSFT|名称=MSFT|市场=美股|组合占比=50%",
            model: model
        )
        #expect(plan != nil)
        guard let plan else { return }
        let matchingQueries = plan.queries.filter {
            $0.targetCode?.uppercased() == "MSFT" || $0.query.localizedCaseInsensitiveContains("MSFT")
        }
        #expect(!matchingQueries.isEmpty)
        #expect(matchingQueries.contains { $0.targetName == "微软" || $0.query.contains("微软") })
        #expect(matchingQueries.contains { $0.channels.contains(.guba) })
    }

    @Test("真实东方财富接口可获取微软与宇树股吧", .timeLimit(.minutes(2)))
    func liveEastmoneyUSAndUnitreeGubaIntegration() async {
        guard ProcessInfo.processInfo.environment["EASTMONEY_LIVE_INTEGRATION"] == "1" else { return }

        let result = await EastmoneyLiveContextService().fetch(
            plan: LiveSearchPlan(
                queries: [
                    LiveSearchQuery(query: "微软 MSFT 股吧 最新讨论", channels: [.guba], targetCode: "MSFT", targetName: "微软"),
                    LiveSearchQuery(query: "宇树科技 688836 股吧 最新讨论", channels: [.guba], targetCode: "688836", targetName: "宇树科技-W")
                ]
            ),
            question: "最近微软和宇树科技的股吧讨论如何",
            holdings: [
                EastmoneySecurityReference(code: "MSFT", name: "微软", market: .us),
                EastmoneySecurityReference(code: "688836", name: "宇树科技-W", market: .chinaA)
            ],
            trackedSecurities: []
        )

        #expect(result.didAttempt)
        #expect(result.matchedCodes.contains("MSFT"))
        #expect(result.matchedCodes.contains("688836"))
        #expect(result.sources.contains { $0.url == "https://guba.eastmoney.com/list,usmsft,f.html" })
        #expect(result.sources.contains { $0.url == "https://guba.eastmoney.com/list,688836,f.html" })
        #expect(result.context.contains("微软"))
        #expect(result.context.contains("宇树科技"))
    }

    private func makeStubSession(
        handler: @escaping (URLRequest) -> Data
    ) -> URLSession {
        EastmoneyStubURLProtocol.handler = handler
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [EastmoneyStubURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    private func shanghaiDate(
        year: Int,
        month: Int,
        day: Int,
        hour: Int,
        minute: Int
    ) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar.date(
            from: DateComponents(
                timeZone: calendar.timeZone,
                year: year,
                month: month,
                day: day,
                hour: hour,
                minute: minute
            )
        )!
    }
}

private final class EastmoneyStubURLProtocol: URLProtocol {
    static var handler: ((URLRequest) -> Data)?

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url,
              let handler = Self.handler,
              let response = HTTPURLResponse(
                  url: url,
                  statusCode: 200,
                  httpVersion: nil,
                  headerFields: ["Content-Type": "application/json"]
              ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        let data = handler(request)
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
