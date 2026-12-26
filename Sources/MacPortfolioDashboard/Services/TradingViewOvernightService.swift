import Foundation

struct TradingViewSocketQuote: Equatable, Codable {
    let ticker: String
    let price: Double
    let time: Date
    let change: Double?
    let changePct: Double?
    let volume: Double?

    init(ticker: String, price: Double, time: Date, change: Double?, changePct: Double?, volume: Double? = nil) {
        self.ticker = ticker; self.price = price; self.time = time
        self.change = change; self.changePct = changePct; self.volume = volume
    }
}

struct TradingViewSocketDiagnostic: Codable {
    let requested: [String]
    let missing: [String]
    let rejected: [String: String]
    let timedOut: Bool
    let failure: String?
    let elapsedSeconds: Double
}

struct TradingViewOvernightResult {
    var quotes: [TradingViewSocketQuote]
    var diagnostics: [TradingViewSocketDiagnostic]
}

// A bounded snapshot, with small subscription batches and one targeted retry.
// No scanner row or recent-trade cutoff is required to request BOATS itself.
struct TradingViewOvernightService {
    let session: URLSession

    func fetch(tickers: [String]) async throws -> [TradingViewSocketQuote] {
        try await fetchDetailed(tickers: tickers).quotes
    }

    func fetchDetailed(tickers: [String]) async throws -> TradingViewOvernightResult {
        let requested = Array(Set(tickers)).sorted { lhs, rhs in
            if lhs.hasPrefix("BOATS:") != rhs.hasPrefix("BOATS:") { return lhs.hasPrefix("BOATS:") }
            return lhs < rhs
        }
        guard !requested.isEmpty else { return .init(quotes: [], diagnostics: []) }
        var result = await snapshot(tickers: requested)
        try Task.checkCancellation()
        let received = Set(result.quotes.map(\.ticker))
        let missing = requested.filter { !received.contains($0) }
        if !missing.isEmpty {
            let retried = await snapshot(tickers: missing)
            result.diagnostics += retried.diagnostics
            var merged = Dictionary(result.quotes.map { ($0.ticker, $0) }, uniquingKeysWith: { _, new in new })
            for quote in retried.quotes where merged[quote.ticker].map({ quote.time >= $0.time }) ?? true {
                merged[quote.ticker] = quote
            }
            result.quotes = merged.values.sorted { $0.ticker < $1.ticker }
        }
        try Task.checkCancellation()
        return result
    }

    private func snapshot(tickers: [String]) async -> TradingViewOvernightResult {
        let batches = stride(from: 0, to: tickers.count, by: 40).map {
            Array(tickers[$0..<min($0 + 40, tickers.count)])
        }
        return await withTaskGroup(of: TradingViewOvernightResult.self) { group in
            var next = 0
            for _ in 0..<min(2, batches.count) {
                let batch = batches[next]
                group.addTask { await attempt(tickers: batch) }
                next += 1
            }
            var result = TradingViewOvernightResult(quotes: [], diagnostics: [])
            for await batch in group {
                result.quotes += batch.quotes
                result.diagnostics += batch.diagnostics
                if next < batches.count, !Task.isCancelled {
                    let batch = batches[next]
                    group.addTask { await attempt(tickers: batch) }
                    next += 1
                }
            }
            return result
        }
    }

    private func attempt(tickers: [String]) async -> TradingViewOvernightResult {
        let started = Date()
        var request = URLRequest(url: URL(string: "wss://data.tradingview.com/socket.io/websocket")!)
        request.setValue("https://www.tradingview.com", forHTTPHeaderField: "Origin")
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        let socket = session.webSocketTask(with: request)
        socket.maximumMessageSize = 1_048_576
        socket.resume()
        let deadline = Task {
            do {
                try await Task.sleep(for: .seconds(10))
                socket.cancel(with: .goingAway, reason: nil)
            } catch { }
        }
        defer { deadline.cancel(); socket.cancel(with: .normalClosure, reason: nil) }
        let sessionID = "qs_" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        var state = TradingViewSocketState(sessionID: sessionID, tickers: Set(tickers))
        var failed = false
        var failure: String?
        await withTaskCancellationHandler {
            do {
                try await send("set_auth_token", ["unauthorized_user_token"], on: socket)
                try await send("quote_create_session", [sessionID], on: socket)
                try await send("quote_set_fields", [sessionID, "lp", "lp_time", "ch", "chp", "volume"], on: socket)
                try await send("quote_add_symbols", [sessionID] + tickers, on: socket)
                var decoder = TradingViewSocketFrameDecoder()
                for _ in 0..<2048 {
                    try Task.checkCancellation()
                    let message = try await socket.receive()
                    let bytes: Data
                    switch message {
                    case .string(let string): bytes = Data(string.utf8)
                    case .data(let data): bytes = data
                    @unknown default: continue
                    }
                    for payload in try decoder.append(bytes) {
                        if payload.hasPrefix("~h~") {
                            try await socket.send(.string(TradingViewSocketFrameDecoder.frame(payload)))
                        } else { try state.consume(payload) }
                    }
                    if state.isComplete { break }
                }
            } catch { failed = true; failure = error.localizedDescription }
        } onCancel: { socket.cancel(with: .goingAway, reason: nil) }
        let quotes = state.quotes
        let received = Set(quotes.map(\.ticker))
        return .init(quotes: quotes, diagnostics: [.init(
            requested: tickers, missing: tickers.filter { !received.contains($0) },
            rejected: state.rejected, timedOut: failed && Date().timeIntervalSince(started) >= 9.5,
            failure: failure, elapsedSeconds: Date().timeIntervalSince(started)
        )])
    }

    private func send(_ method: String, _ params: [Any], on socket: URLSessionWebSocketTask) async throws {
        let data = try JSONSerialization.data(withJSONObject: ["m": method, "p": params])
        let payload = String(decoding: data, as: UTF8.self)
        try await socket.send(.string(TradingViewSocketFrameDecoder.frame(payload)))
    }
}

struct TradingViewSocketFrameDecoder {
    private var buffer = Data()
    private static let marker = Data("~m~".utf8)

    static func frame(_ payload: String) -> String {
        "~m~\(payload.utf8.count)~m~\(payload)"
    }

    mutating func append(_ data: Data) throws -> [String] {
        buffer.append(data)
        guard buffer.count <= 1_048_576 else { throw URLError(.dataLengthExceedsMaximum) }
        var result: [String] = []
        while buffer.count >= 3 {
            guard buffer.prefix(3) == Self.marker else { throw URLError(.cannotParseResponse) }
            guard let delimiter = buffer.range(of: Self.marker, in: 3..<buffer.count) else { break }
            guard let size = Int(String(decoding: buffer[3..<delimiter.lowerBound], as: UTF8.self)),
                  (0...1_048_576).contains(size) else { throw URLError(.cannotParseResponse) }
            let end = delimiter.upperBound + size
            guard buffer.count >= end else { break }
            guard let payload = String(data: buffer[delimiter.upperBound..<end], encoding: .utf8) else {
                throw URLError(.cannotParseResponse)
            }
            result.append(payload)
            buffer = Data(buffer.dropFirst(end))
        }
        return result
    }
}

struct TradingViewSocketState {
    let sessionID: String
    let tickers: Set<String>
    private var values: [String: [String: Any]] = [:]
    private var completeValues: [String: [String: Any]] = [:]
    private var completed: Set<String> = []
    private(set) var rejected: [String: String] = [:]

    init(sessionID: String, tickers: Set<String>) {
        self.sessionID = sessionID
        self.tickers = tickers
    }

    var isComplete: Bool { completed.isSuperset(of: tickers) }

    var quotes: [TradingViewSocketQuote] {
        completeValues.keys.sorted().compactMap { ticker in
            guard let row = completeValues[ticker],
                  let price = Self.number(row["lp"]), price > 0,
                  let timestamp = Self.number(row["lp_time"]), timestamp > 0 else { return nil }
            return TradingViewSocketQuote(
                ticker: ticker,
                price: price,
                time: Date(timeIntervalSince1970: timestamp),
                change: Self.number(row["ch"]),
                changePct: Self.number(row["chp"]), volume: Self.number(row["volume"])
            )
        }
    }

    mutating func consume(_ payload: String) throws {
        guard let message = try JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any],
              let method = message["m"] as? String else { return } // connection handshake
        guard let params = message["p"] as? [Any], params.first as? String == sessionID else { return }
        if method == "qsd", params.count >= 2, let row = params[1] as? [String: Any],
           let ticker = row["n"] as? String, tickers.contains(ticker) {
            guard row["s"] as? String == "ok" else {
                // Keep any complete sale received earlier in this snapshot.
                rejected[ticker] = row["s"] as? String ?? "invalid response"
                completed.insert(ticker)
                return
            }
            if let update = row["v"] as? [String: Any] {
                values[ticker, default: [:]].merge(update) { _, new in new }
                if let row = values[ticker], let price = Self.number(row["lp"]), price > 0,
                   let timestamp = Self.number(row["lp_time"]), timestamp > 0,
                   timestamp >= (Self.number(completeValues[ticker]?["lp_time"]) ?? 0) {
                    completeValues[ticker] = row
                }
            }
        } else if method == "quote_completed", params.count >= 2,
                  let ticker = params[1] as? String, tickers.contains(ticker) {
            completed.insert(ticker)
        }
    }

    private static func number(_ value: Any?) -> Double? {
        guard let value = value as? NSNumber,
              CFGetTypeID(value) != CFBooleanGetTypeID(), value.doubleValue.isFinite else { return nil }
        return value.doubleValue
    }
}
