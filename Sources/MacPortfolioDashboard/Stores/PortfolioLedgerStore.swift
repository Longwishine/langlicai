import Foundation

struct PortfolioLedgerStore {
    struct LoadResult {
        let transactions: [PortfolioTransaction]
        let recoveryNotice: String?
    }

    private let fileURL: URL
    private let latestGoodBackupURL: URL
    private let corruptDirectoryURL: URL

    init(filename: String = "portfolio-ledger.json", directoryURL: URL? = nil) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let directory = directoryURL ?? support.appendingPathComponent("MacPortfolioDashboard", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.fileURL = directory.appendingPathComponent(filename)
        let backupName = filename.hasSuffix(".json")
            ? String(filename.dropLast(5)) + ".latest-good.json"
            : filename + ".latest-good.json"
        self.latestGoodBackupURL = directory.appendingPathComponent(backupName)
        self.corruptDirectoryURL = directory.appendingPathComponent("portfolio-ledger-corrupt", isDirectory: true)
        try? FileManager.default.createDirectory(at: corruptDirectoryURL, withIntermediateDirectories: true)
    }

    func load(seed: () -> [PortfolioTransaction]) -> [PortfolioTransaction] {
        loadResult(seed: seed).transactions
    }

    func loadResult(seed: () -> [PortfolioTransaction]) -> LoadResult {
        if let transactions = Self.decodeTransactions(from: fileURL) {
            let normalized = Self.normalizedSequences(transactions)
            _ = Self.writeLatestGoodBackup(normalized, to: latestGoodBackupURL)
            if normalized != transactions {
                _ = save(normalized)
            }
            return LoadResult(transactions: normalized, recoveryNotice: nil)
        }

        let hadUnreadablePrimary = FileManager.default.fileExists(atPath: fileURL.path)
        if hadUnreadablePrimary {
            Self.quarantineCorruptFile(at: fileURL, corruptDirectoryURL: corruptDirectoryURL)
        }

        if let backup = Self.decodeTransactions(from: latestGoodBackupURL) {
            let normalized = Self.normalizedSequences(backup)
            _ = save(normalized)
            return LoadResult(
                transactions: normalized,
                recoveryNotice: hadUnreadablePrimary ? "流水文件异常，已自动从最近一次完整备份恢复。" : nil
            )
        }

        if hadUnreadablePrimary {
            return LoadResult(
                transactions: [],
                recoveryNotice: "流水文件无法读取，原文件已保留；为避免覆盖真实数据，本次没有载入示例流水。"
            )
        }

        let transactions = Self.normalizedSequences(seed())
        let didSave = save(transactions)
        return LoadResult(
            transactions: transactions,
            recoveryNotice: didSave ? nil : "初始流水未能写入本地磁盘，请检查可用空间和目录权限。"
        )
    }

    @discardableResult
    func save(_ transactions: [PortfolioTransaction]) -> Bool {
        let normalized = Self.normalizedSequences(transactions)
        guard Self.isSemanticallyValid(normalized) else { return false }
        if let existing = Self.decodeTransactions(from: fileURL) {
            _ = Self.writeLatestGoodBackup(Self.normalizedSequences(existing), to: latestGoodBackupURL)
        } else if FileManager.default.fileExists(atPath: fileURL.path) {
            Self.quarantineCorruptFile(at: fileURL, corruptDirectoryURL: corruptDirectoryURL)
        }

        guard let data = try? JSONEncoder.portfolio.encode(normalized) else { return false }
        do {
            try data.write(to: fileURL, options: [.atomic])
        } catch {
            return false
        }
        _ = Self.writeLatestGoodBackup(normalized, to: latestGoodBackupURL)
        return true
    }

    func backupBeforeImport(_ transactions: [PortfolioTransaction]) throws -> URL {
        let directory = fileURL.deletingLastPathComponent().appendingPathComponent("ledger-import-backups", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("流水导入前-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(8)).csv")
        try PortfolioLedgerCSV.encode(transactions).write(to: url, options: .atomic)
        return url
    }

    private var cloudRecoveryDirectory: URL {
        fileURL.deletingLastPathComponent().appendingPathComponent("onedrive-before-restore", isDirectory: true)
    }

    func saveCloudRecoverySnapshot(_ archive: Data) throws {
        let directory = cloudRecoveryDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let url = directory.appendingPathComponent("LangLiCai-\(UUID().uuidString).llbackup")
        try archive.write(to: url, options: [.atomic])
    }

    func cloudRecoverySnapshots() throws -> [(url: URL, date: Date)] {
        let directory = cloudRecoveryDirectory
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .creationDateKey]
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
            .compactMap { url in
                guard OneDriveLedgerBackup.supported(url.lastPathComponent), let values = try? url.resourceValues(forKeys: keys),
                      values.isRegularFile == true else { return nil }
                return (url, values.creationDate ?? .distantPast)
            }
            .sorted { $0.date > $1.date }
    }

    func matchesPersistedLedger(_ transactions: [PortfolioTransaction]) -> Bool {
        guard let persisted = Self.decodeTransactions(from: fileURL) else {
            return transactions.isEmpty && !FileManager.default.fileExists(atPath: fileURL.path)
        }
        return Self.normalizedSequences(persisted).elementsEqual(transactions) { saved, current in
            // Compare at the precision of the JSON timestamp, which uses the Unix epoch.
            guard saved.date.timeIntervalSince1970 == current.date.timeIntervalSince1970 else { return false }
            var current = current
            current.date = saved.date
            return saved == current
        }
    }

    private static func decodeTransactions(from url: URL) -> [PortfolioTransaction]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard let decoded = try? JSONDecoder.portfolio.decode([PortfolioTransaction].self, from: data) else {
            return nil
        }
        let normalized = normalizedSequences(decoded)
        return isSemanticallyValid(normalized) ? decoded : nil
    }

    private static func isSemanticallyValid(_ transactions: [PortfolioTransaction]) -> Bool {
        guard Set(transactions.map(\.id)).count == transactions.count else { return false }
        var cashByCurrency: [Currency: Double] = [:]
        var sharesBySymbol: [String: Double] = [:]
        let ordered = transactions
            .filter { !$0.isVoided }
            .sorted {
                if $0.sequence != $1.sequence { return $0.sequence < $1.sequence }
                if $0.date != $1.date { return $0.date < $1.date }
                return $0.id.uuidString < $1.id.uuidString
            }

        for transaction in ordered {
            guard transaction.amount.isFinite, transaction.amount > 0 else { return false }
            switch transaction.kind {
            case .deposit:
                let next = cashByCurrency[transaction.currency, default: 0] + transaction.amount
                guard next.isFinite else { return false }
                cashByCurrency[transaction.currency] = next
            case .withdrawal:
                let next = cashByCurrency[transaction.currency, default: 0] - transaction.amount
                guard next.isFinite else { return false }
                cashByCurrency[transaction.currency] = next
            case .buy, .sell:
                let normalizedSymbol = TradingMarket.normalizedSymbol(transaction.symbol)
                guard !normalizedSymbol.isEmpty,
                      transaction.shares.isFinite, transaction.shares > 0,
                      transaction.price.isFinite, transaction.price > 0,
                      transaction.market == TradingMarket.inferred(from: normalizedSymbol),
                      transaction.currency == transaction.market.currency else {
                    return false
                }
                let calculatedAmount = transaction.shares * transaction.price
                let tolerance = max(0.000_001, abs(calculatedAmount) * 0.000_000_01)
                guard calculatedAmount.isFinite,
                      abs(transaction.amount - calculatedAmount) <= tolerance else {
                    return false
                }

                if transaction.kind == .buy {
                    let nextCash = cashByCurrency[transaction.currency, default: 0] - transaction.amount
                    let nextShares = sharesBySymbol[normalizedSymbol, default: 0] + transaction.shares
                    guard nextCash.isFinite, nextShares.isFinite else { return false }
                    cashByCurrency[transaction.currency] = nextCash
                    sharesBySymbol[normalizedSymbol] = nextShares
                } else {
                    let available = sharesBySymbol[normalizedSymbol, default: 0]
                    guard transaction.shares <= available + 0.000_001 else { return false }
                    sharesBySymbol[normalizedSymbol] = max(0, available - transaction.shares)
                    let next = cashByCurrency[transaction.currency, default: 0] + transaction.amount
                    guard next.isFinite else { return false }
                    cashByCurrency[transaction.currency] = next
                }
            }
        }
        return true
    }

    private static func normalizedSequences(_ transactions: [PortfolioTransaction]) -> [PortfolioTransaction] {
        let sequences = transactions.map(\.sequence)
        let needsMigration = sequences.contains(where: { $0 <= 0 }) || Set(sequences).count != sequences.count
        guard needsMigration else { return transactions }

        var normalized = transactions
        for index in normalized.indices {
            normalized[index].sequence = Int64(normalized.count - index)
        }
        return normalized
    }

    private static func writeLatestGoodBackup(_ transactions: [PortfolioTransaction], to url: URL) -> Bool {
        guard let data = try? JSONEncoder.portfolio.encode(transactions) else { return false }
        do {
            try data.write(to: url, options: [.atomic])
            return true
        } catch {
            return false
        }
    }

    private static func quarantineCorruptFile(at fileURL: URL, corruptDirectoryURL: URL) {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        try? FileManager.default.createDirectory(at: corruptDirectoryURL, withIntermediateDirectories: true)
        let target = corruptDirectoryURL.appendingPathComponent(
            "\(fileURL.lastPathComponent).corrupt-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString)"
        )
        try? FileManager.default.copyItem(at: fileURL, to: target)
    }
}

private extension JSONEncoder {
    static var portfolio: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}

private extension JSONDecoder {
    static var portfolio: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
