import Foundation

enum LedgerCSVImportMode: String, CaseIterable, Identifiable {
    case merge, replace
    var id: String { rawValue }
    var title: String { self == .merge ? "合并流水" : "完整恢复" }
}

struct LedgerCSVImportPlan {
    let transactions: [PortfolioTransaction]
    let addedCount: Int
    let skippedCount: Int
}

enum PortfolioLedgerCSV {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    // Stable, versioned schema. Older v1 files omit the optional marketVerified column.
    static let columns = ["version", "id", "sequence", "kind", "date", "timestamp", "symbol", "name", "shares", "price", "amount", "note", "isVoided", "market", "currency"]

    static func decimals(for transaction: PortfolioTransaction) -> PortfolioTransaction.CSVDecimals {
        func original(_ source: String?, precise: Decimal) -> String {
            if let source, PortfolioDecimal.parse(source) == precise { return source }
            return PortfolioDecimal.plainString(precise)
        }
        return .init(shares: original(transaction.csvDecimals?.shares, precise: transaction.preciseShares),
                     price: original(transaction.csvDecimals?.price, precise: transaction.precisePrice),
                     amount: original(transaction.csvDecimals?.amount, precise: transaction.preciseAmount))
    }

    static func encode(_ transactions: [PortfolioTransaction]) -> Data {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let rows = transactions.sorted { $0.sequence < $1.sequence }.map { item in
            let values = decimals(for: item)
            return ["1", item.id.uuidString, String(item.sequence), item.kind.rawValue,
             formatter.string(from: item.date), String(item.date.timeIntervalSince1970),
             item.symbol, item.name, values.shares, values.price, values.amount,
             item.note, item.isVoided ? "true" : "false", item.market.rawValue, item.currency.rawValue,
             item.marketVerified ? "true" : "false"]
        }
        let text = ([columns + ["marketVerified"]] + rows).map { $0.map(escape).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
        return Data(("\u{FEFF}" + text).utf8)
    }

    static func decode(_ data: Data) throws -> [PortfolioTransaction] {
        guard var text = String(data: data, encoding: .utf8) else {
            throw Failure(message: "请使用浪理财导出的 UTF-8 CSV 文件。")
        }
        if text.first == "\u{FEFF}" { text.removeFirst() }
        let rows = try parseRows(text)
        guard let header = rows.first, Set(header).count == header.count,
              Set(columns).isSubset(of: Set(header)) else {
            throw Failure(message: "CSV 表头不完整，请选择浪理财导出的全量流水文件。")
        }
        let indices = Dictionary(uniqueKeysWithValues: header.enumerated().map { ($0.element, $0.offset) })
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let secondsFormatter = ISO8601DateFormatter()
        var transactions: [PortfolioTransaction] = []
        var ids = Set<UUID>()
        var sequences = Set<Int64>()
        for (offset, row) in rows.dropFirst().enumerated() {
            let line = offset + 2
            func fail(_ detail: String) -> Failure { Failure(message: "CSV 第 \(line) 条记录：\(detail)") }
            guard row.count == header.count else { throw fail("列数不匹配。") }
            func value(_ column: String) -> String { row[indices[column]!] }
            guard value("version") == "1" else { throw fail("暂不支持这个文件版本。") }
            guard let id = UUID(uuidString: value("id")), ids.insert(id).inserted else { throw fail("流水 ID 无效或重复。") }
            guard let sequence = Int64(value("sequence")), sequence > 0,
                  sequences.insert(sequence).inserted else { throw fail("流水顺序无效或重复。") }
            guard let kind = PortfolioTransactionKind(rawValue: value("kind")),
                  let market = TradingMarket(rawValue: value("market")),
                  let currency = Currency(rawValue: value("currency")) else { throw fail("类型、市场或币种无效。") }
            guard let timestamp = Double(value("timestamp")), timestamp.isFinite,
                  let readableDate = formatter.date(from: value("date")) ?? secondsFormatter.date(from: value("date")),
                  abs(readableDate.timeIntervalSince1970 - timestamp) < 0.002 else { throw fail("交易时间无效或与时间戳不一致。") }
            guard let shares = Double(value("shares")), shares.isFinite, shares >= 0,
                  let price = Double(value("price")), price.isFinite, price >= 0,
                  let amount = Double(value("amount")), amount.isFinite, amount > 0 else { throw fail("股数、价格或金额无效。") }
            guard let preciseShares = PortfolioDecimal.parse(value("shares")), PortfolioDecimal.isFinite(preciseShares),
                  let precisePrice = PortfolioDecimal.parse(value("price")), PortfolioDecimal.isFinite(precisePrice),
                  let preciseAmount = PortfolioDecimal.parse(value("amount")), PortfolioDecimal.isFinite(preciseAmount) else {
                throw fail("金额或数量超出可支持的十进制精度。")
            }
            guard ["true", "false"].contains(value("isVoided")) else { throw fail("作废状态无效。") }
            let rawSymbol = value("symbol")
            let symbol = TradingMarket.normalizedSymbol(rawSymbol)
            if kind == .buy || kind == .sell {
                let expected = shares * price
                guard !symbol.isEmpty, !USSecurityIdentity.hasConflictingQualifier(rawSymbol), shares > 0, price > 0, expected.isFinite,
                      market == TradingMarket.inferred(from: symbol), currency == market.currency,
                      PortfolioDecimal.tradeAmountMatches(shares: preciseShares, price: precisePrice, amount: preciseAmount) else {
                    throw fail("证券代码、市场、币种或成交金额不一致。")
                }
            }
            let verified = indices["marketVerified"].map { row[$0] } ?? "true"
            guard ["true", "false"].contains(verified) else { throw fail("市场信息标记无效。") }
            var transaction = PortfolioTransaction(id: id, sequence: sequence, kind: kind,
                date: Date(timeIntervalSince1970: timestamp), symbol: symbol, name: value("name"),
                shares: shares, price: price, amount: amount, note: value("note"),
                isVoided: value("isVoided") == "true", market: market, currency: currency, marketVerified: verified == "true")
            let source = PortfolioTransaction.CSVDecimals(shares: value("shares"), price: value("price"), amount: value("amount"))
            if source != decimals(for: transaction) { transaction.csvDecimals = source }
            transactions.append(transaction)
        }
        guard !transactions.isEmpty else { throw Failure(message: "文件中没有流水记录，未改动当前账本。") }
        return transactions.sorted { $0.sequence > $1.sequence }
    }

    static func importPlan(_ imported: [PortfolioTransaction], existing: [PortfolioTransaction], mode: LedgerCSVImportMode) throws -> LedgerCSVImportPlan {
        guard !imported.isEmpty, Set(imported.map(\.id)).count == imported.count else {
            throw Failure(message: "导入流水为空或包含重复 ID。")
        }
        if mode == .replace {
            return LedgerCSVImportPlan(transactions: imported.sorted { $0.sequence > $1.sequence }, addedCount: imported.count, skippedCount: 0)
        }
        let byID = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
        var result = existing
        var sequence = existing.map(\.sequence).max() ?? 0
        var skipped = 0
        for var item in imported.sorted(by: { $0.sequence < $1.sequence }) {
            if let local = byID[item.id] {
                let exactValuesMatch = item.preciseShares == local.preciseShares
                    && item.precisePrice == local.precisePrice
                    && item.preciseAmount == local.preciseAmount
                var comparison = item
                comparison.sequence = local.sequence
                // Ignore harmless decimal text formatting differences, but compare the
                // parsed values above before taking local metadata for the equivalence check.
                comparison.csvDecimals = local.csvDecimals
                // Older Lite versions inferred the market of cash movements from their currency.
                if !item.marketVerified || !local.marketVerified {
                    comparison.marketVerified = local.marketVerified
                    if item.kind == .deposit || item.kind == .withdrawal { comparison.market = local.market }
                }
                if abs(comparison.date.timeIntervalSince(local.date)) < 0.001 { comparison.date = local.date }
                guard exactValuesMatch, comparison == local else {
                    throw Failure(message: "同一流水 ID 在两台设备上的内容不一致（\(item.id.uuidString.prefix(8))）。请核对文件，或选择完整恢复以使用文件中的账本。")
                }
                skipped += 1
                continue
            }
            guard sequence < Int64.max else { throw Failure(message: "流水顺序已超出可用范围。") }
            sequence += 1
            item.sequence = sequence
            result.append(item)
        }
        return LedgerCSVImportPlan(transactions: result.sorted { $0.sequence > $1.sequence }, addedCount: imported.count - skipped, skippedCount: skipped)
    }

    private static func escape(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    // RFC 4180: quoted commas/newlines, escaped quotes, CRLF and LF.
    private static func parseRows(_ text: String) throws -> [[String]] {
        let bytes = text.utf8
        var rows: [[String]] = []
        var row: [String] = []
        var field: [UInt8] = []
        var quoted = false
        var closedQuote = false
        var index = bytes.startIndex
        func finishField() {
            row.append(String(decoding: field, as: UTF8.self))
            field.removeAll(keepingCapacity: true)
            closedQuote = false
        }
        while index != bytes.endIndex {
            let byte = bytes[index]
            bytes.formIndex(after: &index)
            if quoted {
                if byte == 0x22 {
                    if index != bytes.endIndex, bytes[index] == 0x22 {
                        field.append(byte)
                        bytes.formIndex(after: &index)
                    } else {
                        quoted = false
                        closedQuote = true
                    }
                } else { field.append(byte) }
            } else if byte == 0x2C {
                finishField()
            } else if byte == 0x0A || byte == 0x0D {
                if byte == 0x0D, index != bytes.endIndex, bytes[index] == 0x0A { bytes.formIndex(after: &index) }
                finishField()
                if row != [""] { rows.append(row) }
                row = []
            } else if byte == 0x22, field.isEmpty, !closedQuote {
                quoted = true
            } else {
                guard !closedQuote, byte != 0x22 else { throw Failure(message: "CSV 引号格式错误，未导入任何记录。") }
                field.append(byte)
            }
        }
        guard !quoted else { throw Failure(message: "CSV 引号未闭合，未导入任何记录。") }
        if !field.isEmpty || !row.isEmpty || closedQuote {
            finishField()
            rows.append(row)
        }
        return rows
    }
}
