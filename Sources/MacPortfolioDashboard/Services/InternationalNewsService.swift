import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(FoundationXML)
import FoundationXML
#endif

struct InternationalNewsService: Sendable {
    struct Source: Decodable, Sendable {
        let outlet: String
        let url: URL
        let stripSuffix: String
        let requireCJK: Bool
        let limit: Int
    }

    let sources: [Source]
    var session: URLSession = .shared

    static func bundled() throws -> Self {
        guard let url = PortfolioResources.bundle.url(forResource: "international-news-feeds", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return Self(sources: try JSONDecoder().decode([Source].self, from: Data(contentsOf: url)))
    }

    func fetch(onBatch: @Sendable ([FinanceFeedItem]) async -> Void) async -> Int {
        await MarketFeedActivity.track(.press, hasData: { $0 > 0 }) {
            await fetchFeeds(onBatch: onBatch)
        }
    }

    private func fetchFeeds(onBatch: @Sendable ([FinanceFeedItem]) async -> Void) async -> Int {
        await withTaskGroup(of: [FinanceFeedItem].self) { group in
            var pending = sources.makeIterator()
            for source in sources.prefix(8) {
                _ = pending.next()
                group.addTask { await fetch(source) }
            }

            var successfulFeeds = 0
            for await items in group {
                guard !Task.isCancelled else { group.cancelAll(); break }
                if !items.isEmpty {
                    successfulFeeds += 1
                    await onBatch(items)
                }
                if let source = pending.next() {
                    group.addTask { await fetch(source) }
                }
            }
            return successfulFeeds
        }
    }

    private func fetch(_ source: Source) async -> [FinanceFeedItem] {
        var request = URLRequest(url: source.url, timeoutInterval: 10)
        request.setValue("application/atom+xml, application/rss+xml, application/xml, text/xml", forHTTPHeaderField: "Accept")
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await session.data(for: request),
              let response = response as? HTTPURLResponse,
              (200..<300).contains(response.statusCode), data.count <= 5_000_000 else { return [] }
        return Self.parse(data, from: source)
    }

    static func parse(_ data: Data, from source: Source, now: Date = Date()) -> [FinanceFeedItem] {
        let delegate = FeedXMLDelegate()
        let parser = XMLParser(data: data)
        parser.externalEntityResolvingPolicy = .never
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse() else { return [] }

        let iso = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions.insert(.withFractionalSeconds)
        let formats = ["EEE, dd MMM yyyy HH:mm:ss zzz", "dd MMM yyyy HH:mm:ss zzz",
                       "EEE, dd MMM yyyy HH:mm zzz", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd"]
        let dateFormatters = formats.map { format in
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = format
            return formatter
        }

        var titles = Set<String>()
        var items: [FinanceFeedItem] = []
        for entry in delegate.entries {
            let title = clean(entry["title"] ?? "")
                .replacingOccurrences(of: source.stripSuffix, with: "", options: [.regularExpression, .caseInsensitive])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, !source.requireCJK || title.range(of: #"\p{Han}"#, options: .regularExpression) != nil,
                  let rawURL = entry["link"] ?? entry["id"] ?? entry["guid"],
                  let url = URL(string: rawURL, relativeTo: source.url)?.absoluteURL,
                  let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
                  url.host != nil,
                  let rawDate = entry["pubdate"] ?? entry["published"] ?? entry["updated"] ?? entry["dc:date"],
                  let date = iso.date(from: rawDate) ?? fractional.date(from: rawDate) ??
                    dateFormatters.lazy.compactMap({ $0.date(from: rawDate) }).first,
                  date <= now.addingTimeInterval(86_400) else { continue }
            let key = title.lowercased().replacingOccurrences(of: #"[\p{P}\p{S}\s]+"#, with: "", options: .regularExpression)
            guard !key.isEmpty, titles.insert(key).inserted else { continue }

            let summary = clean(entry["description"] ?? entry["summary"] ?? "")
            items.append(FinanceFeedItem(
                id: "press|\(source.outlet)|\(key)", kind: .press, title: title,
                summary: summary.isEmpty ? nil : String(summary.prefix(500)), outlet: source.outlet,
                url: url, publishedAt: date
            ))
            if items.count >= source.limit { break }
        }
        return items
    }

    fileprivate static func clean(_ value: String) -> String {
        let withoutTags = value.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
        return withoutTags.replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private final class FeedXMLDelegate: NSObject, XMLParserDelegate {
    private static let itemTags: Set<String> = ["item", "entry"]
    private static let fields: Set<String> = [
        "title", "description", "summary", "link", "id", "guid", "pubdate", "published", "updated", "dc:date"
    ]
    private var depth = 0
    private var itemDepth: Int?
    private var current: [String: String] = [:]
    private var field: String?
    private var value = ""
    private(set) var entries: [[String: String]] = []

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        depth += 1
        let tag = elementName.lowercased()
        if itemDepth == nil, Self.itemTags.contains(tag) {
            itemDepth = depth
            current = [:]
        } else if let itemDepth, depth == itemDepth + 1, Self.fields.contains(tag) {
            if tag == "link", let href = attributes["href"] {
                if attributes["rel"] == nil || attributes["rel"] == "alternate" { current["link"] = href }
            } else {
                field = tag
                value = ""
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if field != nil { value.append(string) }
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let string = String(data: CDATABlock, encoding: .utf8) { self.parser(parser, foundCharacters: string) }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        defer { depth -= 1 }
        guard let itemDepth else { return }
        if depth == itemDepth {
            entries.append(current)
            self.itemDepth = nil
        } else if depth == itemDepth + 1, let field {
            let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { current[field] = text }
            self.field = nil
        }
    }

    func parser(_ parser: XMLParser, foundExternalEntityDeclarationWithName name: String, publicID: String?, systemID: String?) {
        parser.abortParsing()
    }

    func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) {
        parser.abortParsing()
    }
}

struct FinanceHeadlineTranslator: Sendable {
    private static let headlineSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpMaximumConnectionsPerHost = 2
        configuration.timeoutIntervalForResource = 9
        return URLSession(configuration: configuration)
    }()

    var session: URLSession = Self.headlineSession

    func translate(_ item: FinanceFeedItem) async -> String? {
        guard item.kind == .press, item.hasEnglishHeadline else { return nil }
        return await MarketFeedActivity.track(.translator, hasData: { $0 != nil }) {
            await translateHeadline(item.title)
        }
    }

    private func translateHeadline(_ title: String) async -> String? {
        let text = String(title.prefix(400))
        var components = URLComponents()
        components.queryItems = [URLQueryItem(name: "inputtext", value: text), URLQueryItem(name: "type", value: "EN2ZH_CN")]
        if let body = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B") {
            var request = URLRequest(url: URL(string: "https://m.youdao.com/translate")!, timeoutInterval: 7)
            request.httpMethod = "POST"
            request.httpBody = Data(body.utf8)
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            if let data = await requestData(request),
               let html = String(data: data, encoding: .utf8),
               let results = html.range(of: #"(?s)<ul[^>]*id=['"]translateResult['"][^>]*>.*?</ul>"#, options: [.regularExpression, .caseInsensitive]),
               let translation = validated(String(html[results]), source: text) {
                return translation
            }
        }

        for client in ["it", "at"] {
            var google = URLComponents(string: "https://translate.googleapis.com/translate_a/single")!
            google.queryItems = [URLQueryItem(name: "client", value: client), URLQueryItem(name: "sl", value: "en"),
                                 URLQueryItem(name: "tl", value: "zh-CN"), URLQueryItem(name: "dt", value: "t"),
                                 URLQueryItem(name: "q", value: text)]
            google.percentEncodedQuery = google.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            guard let url = google.url, let data = await requestData(URLRequest(url: url, timeoutInterval: 7)),
                  let payload = (try? JSONSerialization.jsonObject(with: data)) as? [Any],
                  let segments = payload.first as? [[Any]] else { continue }
            if let translated = validated(segments.compactMap { $0.first as? String }.joined(), source: text) { return translated }
        }
        return nil
    }

    private func requestData(_ request: URLRequest) async -> Data? {
        guard !Task.isCancelled, let (data, response) = try? await session.data(for: request),
              let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode),
              data.count <= 1_000_000 else { return nil }
        return data
    }

    private func validated(_ raw: String, source: String) -> String? {
        let text = InternationalNewsService.clean(raw)
        guard text != source, text.range(of: #"\p{Han}"#, options: .regularExpression) != nil else { return nil }
        return text
    }
}
