import Foundation

struct AssetTrendStore {
    private static let journalCompactionByteLimit = 8 * 1_024 * 1_024

    private let fileURL: URL
    private let latestGoodBackupURL: URL
    private let journalURL: URL
    private let corruptDirectoryURL: URL

    init(filename: String = "asset-trend-v2.json", directoryURL: URL? = nil) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let directory = directoryURL ?? support.appendingPathComponent("MacPortfolioDashboard", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.fileURL = directory.appendingPathComponent(filename)

        let stem = filename.hasSuffix(".json") ? String(filename.dropLast(5)) : filename
        self.latestGoodBackupURL = directory.appendingPathComponent(stem + ".latest-good.json")
        self.journalURL = directory.appendingPathComponent(stem + ".journal.jsonl")
        self.corruptDirectoryURL = directory.appendingPathComponent("asset-trend-corrupt", isDirectory: true)
        try? FileManager.default.createDirectory(at: corruptDirectoryURL, withIntermediateDirectories: true)
    }

    func load(seed: () -> [AssetTrendSample]) -> [AssetTrendSample] {
        AssetTrendFileWriter.shared.performSynchronously(for: fileURL) {
            loadSynchronized(seed: seed)
        }
    }

    private func loadSynchronized(seed: () -> [AssetTrendSample]) -> [AssetTrendSample] {
        let journal = Self.decodeJournal(from: journalURL)

        if let checkpoint = Self.decodeSamples(from: fileURL) {
            let normalized = Self.mergedSamples(existing: checkpoint, incoming: journal.samples)
            if journal.containsInvalidLine || Self.fileByteCount(at: journalURL) >= Self.journalCompactionByteLimit {
                _ = Self.writeCheckpointPreservingHistory(
                    normalized, to: fileURL, latestGoodBackupURL: latestGoodBackupURL,
                    journalURL: journalURL, corruptDirectoryURL: corruptDirectoryURL
                )
            } else {
                Self.writeLatestGoodBackup(normalized, to: latestGoodBackupURL)
            }
            return normalized
        }

        let hadUnreadableCheckpoint = FileManager.default.fileExists(atPath: fileURL.path)
        if hadUnreadableCheckpoint {
            Self.quarantineCorruptFile(at: fileURL, corruptDirectoryURL: corruptDirectoryURL)
        }

        if let backup = Self.decodeSamples(from: latestGoodBackupURL) {
            let normalized = Self.mergedSamples(existing: backup, incoming: journal.samples)
            _ = Self.writeCheckpointPreservingHistory(
                normalized, to: fileURL, latestGoodBackupURL: latestGoodBackupURL,
                journalURL: journalURL, corruptDirectoryURL: corruptDirectoryURL
            )
            return normalized
        }

        if !journal.samples.isEmpty {
            let normalized = Self.normalizedSamples(journal.samples)
            _ = Self.writeCheckpointPreservingHistory(
                normalized, to: fileURL, latestGoodBackupURL: latestGoodBackupURL,
                journalURL: journalURL, corruptDirectoryURL: corruptDirectoryURL
            )
            return normalized
        }

        let points = Self.normalizedSamples(seed())
        _ = Self.writeCheckpointPreservingHistory(
            points, to: fileURL, latestGoodBackupURL: latestGoodBackupURL,
            journalURL: journalURL, corruptDirectoryURL: corruptDirectoryURL
        )
        return points
    }

    @discardableResult
    func save(_ points: [AssetTrendSample]) -> Bool {
        AssetTrendFileWriter.shared.performSynchronously(for: fileURL) {
            Self.writeCheckpointPreservingHistory(
                points, to: fileURL, latestGoodBackupURL: latestGoodBackupURL,
                journalURL: journalURL, corruptDirectoryURL: corruptDirectoryURL
            )
        }
    }

    func appendInBackground(_ sample: AssetTrendSample) {
        let fileURL = fileURL
        let latestGoodBackupURL = latestGoodBackupURL
        let journalURL = journalURL
        let corruptDirectoryURL = corruptDirectoryURL
        AssetTrendFileWriter.shared.enqueue(
            sample, fileURL: fileURL, latestGoodBackupURL: latestGoodBackupURL,
            journalURL: journalURL, corruptDirectoryURL: corruptDirectoryURL,
            compactionByteLimit: Self.journalCompactionByteLimit
        )
    }

    func append(_ sample: AssetTrendSample) async {
        await AssetTrendFileWriter.shared.append(
            sample,
            fileURL: fileURL,
            latestGoodBackupURL: latestGoodBackupURL,
            journalURL: journalURL,
            corruptDirectoryURL: corruptDirectoryURL,
            compactionByteLimit: Self.journalCompactionByteLimit
        )
    }

    private static func decodeSamples(from url: URL) -> [AssetTrendSample]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder.assetTrend.decode([AssetTrendSample].self, from: data)
    }

    private static func decodeJournal(from url: URL) -> (samples: [AssetTrendSample], containsInvalidLine: Bool) {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return ([], false) }
        var samples: [AssetTrendSample] = []
        var containsInvalidLine = false
        for line in data.split(separator: 0x0A, omittingEmptySubsequences: true) {
            if let sample = try? JSONDecoder.assetTrend.decode(AssetTrendSample.self, from: Data(line)) {
                samples.append(sample)
            } else {
                containsInvalidLine = true
            }
        }
        return (samples, containsInvalidLine)
    }

    fileprivate static func appendSample(_ sample: AssetTrendSample, to journalURL: URL) -> Bool {
        guard sample.totalAssets.isFinite,
              let encoded = try? JSONEncoder.assetTrend.encode(sample) else { return false }
        var line = encoded
        line.append(0x0A)

        let fileManager = FileManager.default
        if !fileManager.fileExists(atPath: journalURL.path) {
            guard fileManager.createFile(atPath: journalURL.path, contents: nil) else { return false }
        }

        do {
            let handle = try FileHandle(forWritingTo: journalURL)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
            try handle.synchronize()
            return true
        } catch {
            return false
        }
    }

    fileprivate static func writeCheckpointPreservingHistory(
        _ points: [AssetTrendSample],
        to fileURL: URL,
        latestGoodBackupURL: URL,
        journalURL: URL,
        corruptDirectoryURL: URL
    ) -> Bool {
        var output = normalizedSamples(points)
        if let existing = decodeSamples(from: fileURL) {
            output = mergedSamples(existing: existing, incoming: output)
        } else if FileManager.default.fileExists(atPath: fileURL.path) {
            quarantineCorruptFile(at: fileURL, corruptDirectoryURL: corruptDirectoryURL)
        }
        if let backup = decodeSamples(from: latestGoodBackupURL) {
            output = mergedSamples(existing: backup, incoming: output)
        }

        let journal = decodeJournal(from: journalURL)
        output = mergedSamples(existing: output, incoming: journal.samples)
        if journal.containsInvalidLine {
            quarantineCorruptFile(at: journalURL, corruptDirectoryURL: corruptDirectoryURL)
        }

        guard let data = try? JSONEncoder.assetTrend.encode(output) else { return false }
        do {
            try data.write(to: fileURL, options: [.atomic])
            try data.write(to: latestGoodBackupURL, options: [.atomic])
            try Data().write(to: journalURL, options: [.atomic])
            return true
        } catch {
            return false
        }
    }

    private static func normalizedSamples(_ points: [AssetTrendSample]) -> [AssetTrendSample] {
        AssetTrendSampleMerger.normalized(points)
    }

    private static func mergedSamples(existing: [AssetTrendSample], incoming: [AssetTrendSample]) -> [AssetTrendSample] {
        normalizedSamples(existing + incoming)
    }

    private static func writeLatestGoodBackup(_ samples: [AssetTrendSample], to url: URL) {
        guard let data = try? JSONEncoder.assetTrend.encode(samples) else { return }
        try? data.write(to: url, options: [.atomic])
    }

    fileprivate static func fileByteCount(at url: URL) -> Int {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber else { return 0 }
        return size.intValue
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

private final class AssetTrendFileWriter: @unchecked Sendable {
    static let shared = AssetTrendFileWriter()
    private let lock = NSLock()
    private var queues: [String: DispatchQueue] = [:]

    func enqueue(
        _ sample: AssetTrendSample,
        fileURL: URL,
        latestGoodBackupURL: URL,
        journalURL: URL,
        corruptDirectoryURL: URL,
        compactionByteLimit: Int
    ) {
        queue(for: fileURL).async {
            self.writeAppend(sample, fileURL: fileURL, latestGoodBackupURL: latestGoodBackupURL,
                             journalURL: journalURL, corruptDirectoryURL: corruptDirectoryURL,
                             compactionByteLimit: compactionByteLimit)
        }
    }

    func append(
        _ sample: AssetTrendSample,
        fileURL: URL,
        latestGoodBackupURL: URL,
        journalURL: URL,
        corruptDirectoryURL: URL,
        compactionByteLimit: Int
    ) async {
        await withCheckedContinuation { continuation in
            queue(for: fileURL).async {
                self.writeAppend(sample, fileURL: fileURL, latestGoodBackupURL: latestGoodBackupURL,
                                 journalURL: journalURL, corruptDirectoryURL: corruptDirectoryURL,
                                 compactionByteLimit: compactionByteLimit)
                continuation.resume()
            }
        }
    }

    func performSynchronously<T>(for fileURL: URL, _ operation: () -> T) -> T {
        queue(for: fileURL).sync(execute: operation)
    }

    private func writeAppend(
        _ sample: AssetTrendSample, fileURL: URL, latestGoodBackupURL: URL,
        journalURL: URL, corruptDirectoryURL: URL, compactionByteLimit: Int
    ) {
        guard AssetTrendStore.appendSample(sample, to: journalURL) else { return }
        guard AssetTrendStore.fileByteCount(at: journalURL) >= compactionByteLimit else { return }
        _ = AssetTrendStore.writeCheckpointPreservingHistory(
            [], to: fileURL, latestGoodBackupURL: latestGoodBackupURL,
            journalURL: journalURL, corruptDirectoryURL: corruptDirectoryURL
        )
    }

    private func queue(for fileURL: URL) -> DispatchQueue {
        let key = fileURL.standardizedFileURL.path
        lock.lock()
        defer { lock.unlock() }
        if let queue = queues[key] { return queue }
        let queue = DispatchQueue(label: "MacPortfolioDashboard.AssetTrendStore.\(key)")
        queues[key] = queue
        return queue
    }
}

private extension JSONEncoder {
    static var assetTrend: JSONEncoder {
        JSONEncoder()
    }
}

private extension JSONDecoder {
    static var assetTrend: JSONDecoder {
        JSONDecoder()
    }
}
