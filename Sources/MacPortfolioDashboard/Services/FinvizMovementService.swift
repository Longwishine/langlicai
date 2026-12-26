import Foundation

struct FinvizMovement: Identifiable, Sendable {
    let id: String
    let symbol: String
    let headline: String
    let points: [String]
    let published: Date?
    let checked: Date
    let source: URL
}

actor FinvizMovementService {
    private var inFlight: [String: Task<FinvizMovement?, Error>] = [:]

    static func source(for symbol: String) -> URL? {
        var url = URLComponents(string: "https://finviz.com/stock")
        url?.queryItems = [URLQueryItem(name: "t", value: symbol.replacingOccurrences(of: ".", with: "-"))]
        return url?.url
    }

    func fetch(_ symbol: String) async throws -> FinvizMovement? {
        if let existing = inFlight[symbol] { return try await existing.value }
        let task = Task { try await Self.query(symbol) }
        inFlight[symbol] = task
        defer { inFlight[symbol] = nil }
        return try await task.value
    }

    private static func query(_ symbol: String) async throws -> FinvizMovement? {
        let ticker = symbol.replacingOccurrences(of: ".", with: "-")
        guard ticker.range(of: #"^[A-Z][A-Z0-9-]{0,11}$"#, options: .regularExpression) != nil,
              let url = URL(string: "https://finviz.com/api/stocks-why-moving/\(ticker)") else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode
        if status == 204 { return nil }
        guard status == 200 else { throw URLError(.badServerResponse) }
        return try decode(data, symbol: symbol, checked: Date())
    }

    static func decode(_ data: Data, symbol: String, checked: Date) throws -> FinvizMovement {
        guard let payload = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ticker = payload["ticker"] as? String,
              ticker.caseInsensitiveCompare(symbol.replacingOccurrences(of: ".", with: "-")) == .orderedSame,
              let headline = (payload["headline"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !headline.isEmpty, let source = source(for: symbol) else { throw URLError(.cannotParseResponse) }
        let bullets = (payload["bulletPointsList"] as? [Any] ?? []).compactMap {
            ($0 as? String) ?? ($0 as? [String: Any])?["text"] as? String
        }
        let lines = (payload["summary"] as? String)?.components(separatedBy: .newlines) ?? []
        var seen: Set<String> = []
        let points = (lines + bullets).compactMap { raw -> String? in
            let value = raw.replacingOccurrences(of: #"^\s*[-*•]\s+"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            return !value.isEmpty && seen.insert(value).inserted ? value : nil
        }
        let timestamp = payload["dateTime"] as? String
        let date = timestamp.flatMap(parseTimestamp)
        let id = "\(symbol):\(payload["id"] ?? headline):\(timestamp ?? "")"
        return FinvizMovement(id: id, symbol: symbol, headline: headline, points: points,
                              published: date, checked: checked, source: source)
    }

    private static func parseTimestamp(_ value: String) -> Date? {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: value) { return date }
        iso.formatOptions = [.withInternetDateTime]
        if let date = iso.date(from: value) { return date }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = USMarketCalendar.timeZone
        format.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return format.date(from: String(value.prefix(19)))
    }
}
