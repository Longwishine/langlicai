import Foundation

struct MarketNewsService {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func fetchLatest(limit: Int = 100) async throws -> [MarketNewsItem] {
        let batches = await withTaskGroup(of: [MarketNewsItem].self) { group in
            group.addTask { (try? await MarketFeedActivity.news(.ths) { try await fetchTHSNews(limit: limit) }) ?? [] }
            group.addTask { (try? await MarketFeedActivity.news(.jin10) { try await fetchJin10News(limit: limit) }) ?? [] }
            group.addTask { (try? await MarketFeedActivity.news(.wallstreet) { try await fetchWallstreetCNNews(limit: limit) }) ?? [] }
            group.addTask { (try? await MarketFeedActivity.news(.cls) { try await fetchCLSNews(limit: limit) }) ?? [] }

            var result: [[MarketNewsItem]] = []
            for await batch in group {
                result.append(batch)
            }
            return result
        }
        let items = batches.flatMap { $0 }

        guard !items.isEmpty else {
            throw MarketNewsError.emptyResponse
        }

        return unique(items)
            .sorted { $0.publishedAt > $1.publishedAt }
            .prefix(limit)
            .map { $0 }
    }

    func fetchTencentHoldingNews(_ references: [EastmoneySecurityReference]) async -> [FinanceFeedItem] {
        let symbols = EastmoneyLiveContextPlanner.mergeReferencesPreservingOrder(references).prefix(8)
        return await withTaskGroup(of: [FinanceFeedItem].self) { group in
            for reference in symbols {
                group.addTask { await fetchTencentHoldingNews(for: reference) }
            }
            var items: [FinanceFeedItem] = []
            for await result in group { items.append(contentsOf: result) }
            return items
        }
    }

    private func fetchTencentHoldingNews(for reference: EastmoneySecurityReference) async -> [FinanceFeedItem] {
        let code = reference.code.lowercased()
        let venueCode: String
        switch reference.market {
        case .us:
            venueCode = "us" + code
        case .hongKong:
            venueCode = code
        case .chinaA:
            let prefix = code.first.map { ["5", "6", "9"].contains($0) ? "sh" : "sz" } ?? "sz"
            venueCode = prefix + code
        }
        var endpoint = URLComponents(string: "https://proxy.finance.qq.com/ifzqgtimg/appstock/news/info/search")!
        endpoint.queryItems = [
            URLQueryItem(name: "symbol", value: venueCode), URLQueryItem(name: "page", value: "1"),
            URLQueryItem(name: "n", value: "6"), URLQueryItem(name: "type", value: "3")
        ]
        guard let url = endpoint.url, let response = try? await data(from: url, referer: "https://gu.qq.com/"),
              let root = (try? JSONSerialization.jsonObject(with: response)) as? [String: Any],
              root["code"] as? Int == 0,
              let payload = root["data"] as? [String: Any],
              let records = payload["data"] as? [[String: Any]] else { return [] }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let now = Date()

        return records.compactMap { record in
            let title = clean(record["title"] as? String ?? "")
            guard title.count >= 6, let rawLink = record["url"] as? String,
                  var link = URLComponents(string: rawLink), link.host != nil,
                  let scheme = link.scheme?.lowercased(), ["http", "https"].contains(scheme),
                  let rawDate = record["time"] as? String, let date = formatter.date(from: rawDate),
                  date.timeIntervalSince1970 >= 946_684_800, date <= now.addingTimeInterval(300) else { return nil }
            link.scheme = "https"
            guard let destination = link.url else { return nil }
            let source = clean(record["source"] as? String ?? "")
            return FinanceFeedItem(
                id: "flash|tencent|\(destination.absoluteString)|\(title)", kind: .flash,
                title: title, summary: nil, outlet: source.isEmpty || source == "腾讯自选股" ? "腾讯自选股" : "自选股 · " + source,
                url: destination, publishedAt: date, symbol: reference.code
            )
        }
    }

    private func fetchTHSNews(limit: Int) async throws -> [MarketNewsItem] {
        let allURLs = [
            "http://stock.10jqka.com.cn/usstock/mggsxw_list/",
            "http://stock.10jqka.com.cn/usstock/mggsxw_list/index_2.shtml",
            "http://stock.10jqka.com.cn/usstock/mggsxw_list/index_3.shtml",
            "http://stock.10jqka.com.cn/usstock/mggsxw_list/index_4.shtml"
        ].compactMap(URL.init(string:))
        let urls = limit <= 10 ? Array(allURLs.prefix(1)) : allURLs

        var items: [MarketNewsItem] = []
        for url in urls {
            let data = try await data(from: url, referer: "http://stock.10jqka.com.cn/usstock/mggsxw_list/")
            let html = decodeGBK(data) ?? String(data: data, encoding: .utf8) ?? ""
            items.append(contentsOf: parseTHSList(html))
        }
        return Array(items.prefix(limit))
    }

    private func fetchJin10News(limit: Int) async throws -> [MarketNewsItem] {
        var components = URLComponents(string: "https://flash-api.ushknews.com/get_flash_list_with_channel")!
        components.queryItems = [
            URLQueryItem(name: "max_time", value: ""),
            URLQueryItem(name: "channel", value: "")
        ]
        let data = try await data(
            from: components.url!,
            referer: "https://www.ushknews.com/",
            headers: [
                "Origin": "https://www.ushknews.com",
                "x-version": "1.0.0",
                "x-app-id": "brCYec5s1ova317e"
            ]
        )
        let raw = String(data: data, encoding: .utf8) ?? ""
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        return Array(parseJin10Payload(raw).prefix(limit))
    }

    private func fetchWallstreetCNNews(limit: Int) async throws -> [MarketNewsItem] {
        var components = URLComponents(string: "https://api-one-wscn.awtmt.com/apiv1/content/lives")!
        components.queryItems = [
            URLQueryItem(name: "channel", value: "us-stock-channel"),
            URLQueryItem(name: "limit", value: "\(min(max(limit, 10), 100))")
        ]
        let data = try await data(from: components.url!, referer: "https://wallstreetcn.com/live/us-stock")
        let payload = try JSONDecoder().decode(WallstreetCNLiveResponse.self, from: data)
        return payload.data.items.compactMap { item in
            let title = clean(item.title.isEmpty ? item.contentText : item.title)
            guard !title.isEmpty, let url = URL(string: item.uri) else { return nil }
            return MarketNewsItem(
                title: title,
                publishedAt: Date(timeIntervalSince1970: TimeInterval(item.displayTime)),
                source: .wallstreetcn,
                url: url,
                summary: clean(item.contentText).nilIfEmpty
            )
        }
    }

    private func fetchCLSNews(limit: Int) async throws -> [MarketNewsItem] {
        let url = URL(string: "https://www.cls.cn/subject/1103")!
        let data = try await data(from: url, referer: "https://www.cls.cn/")
        let html = String(data: data, encoding: .utf8) ?? ""
        return Array(parseCLSSubject(html).prefix(limit))
    }

    private func data(from url: URL, referer: String, headers: [String: String] = [:]) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X) AppleWebKit/605.1.15 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        request.setValue(referer, forHTTPHeaderField: "Referer")
        request.setValue("zh-CN,zh;q=0.9,en;q=0.7", forHTTPHeaderField: "Accept-Language")
        for (field, value) in headers {
            request.setValue(value, forHTTPHeaderField: field)
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw MarketNewsError.requestFailed(url.absoluteString)
        }
        return data
    }

    private func parseTHSList(_ html: String) -> [MarketNewsItem] {
        let pattern = #"<span\s+class="arc-title">\s*<a[^>]*title="([^"]+)"\s+href="([^"]+)"[^>]*>.*?</a>\s*<span>([^<]+)</span>"#
        return matches(pattern, in: html).compactMap { groups in
            guard groups.count == 3,
                  let url = URL(string: groups[1]),
                  let date = Self.parseTHSPublishedAt(groups[2]) else { return nil }
            return MarketNewsItem(
                title: htmlDecoded(groups[0]).nilIfEmpty ?? clean(groups[0]),
                publishedAt: date,
                source: .ths,
                url: url,
                summary: nil
            )
        }
    }

    private func parseJin10Payload(_ raw: String) -> [MarketNewsItem] {
        let json = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .removingJSONPWrapper()
        guard let data = json.data(using: .utf8) else { return [] }

        if let response = try? JSONDecoder.jin10.decode(Jin10FlashResponse.self, from: data) {
            return response.data.compactMap(jin10Item)
        }
        if let items = try? JSONDecoder.jin10.decode([Jin10FlashItem].self, from: data) {
            return items.compactMap(jin10Item)
        }
        return []
    }

    private func parseCLSSubject(_ html: String) -> [MarketNewsItem] {
        let pattern = #""article_id":(\d+).*?"article_title":"((?:\\.|[^"\\])*)".*?"article_time":(\d+)"#
        return matches(pattern, in: html).compactMap { groups in
            guard groups.count == 3,
                  let articleID = Int(groups[0]),
                  let timestamp = TimeInterval(groups[2]),
                  let url = URL(string: "https://www.cls.cn/detail/\(articleID)") else { return nil }
            let fullText = clean(jsonDecodedString(groups[1]))
            guard !fullText.isEmpty else { return nil }
            let title = clsTitle(from: fullText)
            let summary = fullText == title ? nil : fullText
            return MarketNewsItem(
                title: title,
                publishedAt: Date(timeIntervalSince1970: timestamp),
                source: .cls,
                url: url,
                summary: summary
            )
        }
    }

    private func jin10Item(_ item: Jin10FlashItem) -> MarketNewsItem? {
        guard item.type == 0 || item.type == nil else { return nil }
        let title = clean(item.data.content ?? item.title ?? item.content ?? "")
        guard !title.isEmpty else { return nil }
        guard let date = Self.parseJin10PublishedAt(item.time) else { return nil }
        let fallbackURL = URL(string: "https://www.ushknews.com/#\(item.id ?? title.stableNewsFragment)")!
        let url = item.data.sourceLink.flatMap(URL.init(string:)) ?? item.data.link.flatMap(URL.init(string:)) ?? fallbackURL
        return MarketNewsItem(title: title, publishedAt: date, source: .jin10, url: url, summary: nil)
    }

    static func parseTHSPublishedAt(_ raw: String, now: Date = Date()) -> Date? {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let year = calendar.component(.year, from: now)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy MM月dd日 HH:mm"
        formatter.isLenient = false
        guard var date = formatter.date(from: "\(year) \(cleaned)") else { return nil }

        if date > now.addingTimeInterval(24 * 60 * 60) {
            var components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            components.year = year - 1
            guard let priorYearDate = calendar.date(from: components) else { return nil }
            date = priorYearDate
        }
        return date
    }

    static func parseJin10PublishedAt(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        formatter.isLenient = false
        return formatter.date(from: cleaned)
    }

    private func decodeGBK(_ data: Data) -> String? {
        let encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        return String(data: data, encoding: encoding)
    }

    private func unique(_ items: [MarketNewsItem]) -> [MarketNewsItem] {
        var seen: Set<String> = []
        return items.filter { item in
            let key = item.source.rawValue + "|" + item.url.absoluteString + "|" + item.title
            return seen.insert(key).inserted
        }
    }

    private func matches(_ pattern: String, in text: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return [] }
        let nsText = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: nsText.length)).map { match in
            (1..<match.numberOfRanges).compactMap { index in
                let range = match.range(at: index)
                guard range.location != NSNotFound else { return nil }
                return nsText.substring(with: range)
            }
        }
    }

    private func clean(_ value: String) -> String {
        htmlDecoded(value)
            .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func htmlDecoded(_ value: String) -> String {
        var decoded = value
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")

        let entityPattern = #"&#(\d+);"#
        for groups in matches(entityPattern, in: decoded).reversed() where groups.count == 1 {
            guard let scalarValue = UInt32(groups[0]), let scalar = UnicodeScalar(scalarValue) else { continue }
            decoded = decoded.replacingOccurrences(of: "&#\(groups[0]);", with: String(Character(scalar)))
        }
        return decoded
    }

    private func jsonDecodedString(_ value: String) -> String {
        let wrapped = "\"\(value)\""
        guard let data = wrapped.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(String.self, from: data) else {
            return value
                .replacingOccurrences(of: #"\/"#, with: "/")
                .replacingOccurrences(of: #"\""#, with: "\"")
        }
        return decoded
    }

    private func clsTitle(from text: String) -> String {
        guard text.hasPrefix("【"), let end = text.firstIndex(of: "】") else {
            return text.limited(to: 140)
        }
        return String(text[...end])
    }
}

enum MarketNewsError: LocalizedError {
    case emptyResponse
    case requestFailed(String)

    var errorDescription: String? {
        switch self {
        case .emptyResponse:
            return "新闻源都没有返回可解析的新闻"
        case .requestFailed(let url):
            return "新闻源请求失败：\(url)"
        }
    }
}

private struct WallstreetCNLiveResponse: Decodable {
    let data: DataNode

    struct DataNode: Decodable {
        let items: [Item]
    }

    struct Item: Decodable {
        let channels: [String]
        let contentText: String
        let displayTime: Int
        let title: String
        let uri: String

        enum CodingKeys: String, CodingKey {
            case channels
            case contentText = "content_text"
            case displayTime = "display_time"
            case title
            case uri
        }
    }
}

private struct Jin10FlashResponse: Decodable {
    let data: [Jin10FlashItem]
}

private struct Jin10FlashItem: Decodable {
    let id: String?
    let type: Int?
    let time: String?
    let title: String?
    let content: String?
    let data: Jin10FlashData

    enum CodingKeys: String, CodingKey {
        case id
        case type
        case time
        case title
        case content
        case data
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(String.self, forKey: .id)
        self.type = try container.decodeIfPresent(Int.self, forKey: .type)
        self.time = try container.decodeIfPresent(String.self, forKey: .time)
        self.title = try container.decodeIfPresent(String.self, forKey: .title)
        self.content = try container.decodeIfPresent(String.self, forKey: .content)
        self.data = (try? container.decode(Jin10FlashData.self, forKey: .data)) ?? Jin10FlashData(content: nil, link: nil, sourceLink: nil)
    }
}

private struct Jin10FlashData: Decodable {
    let content: String?
    let link: String?
    let sourceLink: String?

    enum CodingKeys: String, CodingKey {
        case content
        case link
        case sourceLink = "source_link"
    }
}

private extension JSONDecoder {
    static var jin10: JSONDecoder {
        let decoder = JSONDecoder()
        return decoder
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }

    var stableNewsFragment: String {
        unicodeScalars
            .map { String(format: "%02X", $0.value) }
            .joined()
            .prefix(48)
            .description
    }

    func removingJSONPWrapper() -> String {
        guard let firstBrace = firstIndex(of: "{"), let lastBrace = lastIndex(of: "}") else {
            return self
        }
        return String(self[firstBrace...lastBrace])
    }
}
