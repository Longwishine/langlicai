import Foundation

struct AnalysisMessageStore {
    private let fileURL: URL
    private let retainedNaturalDays = 5

    init(filename: String = "analysis-messages.json", directoryURL: URL? = nil) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let directory = directoryURL ?? support.appendingPathComponent("MacPortfolioDashboard", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.fileURL = directory.appendingPathComponent(filename)
    }

    func load(seed: () -> [AnalysisMessage]) -> [AnalysisMessage] {
        AnalysisMessageFileWriter.shared.performSynchronously(to: fileURL) {
            loadSynchronized(seed: seed)
        }
    }

    private func loadSynchronized(seed: () -> [AnalysisMessage]) -> [AnalysisMessage] {
        guard let data = try? Data(contentsOf: fileURL) else {
            let messages = seed()
            Self.write(messages, to: fileURL, retainedNaturalDays: retainedNaturalDays)
            return messages
        }

        do {
            let messages = normalizeLoadedMessages(Self.pruneExpired(
                try JSONDecoder.analysisMessages.decode([AnalysisMessage].self, from: data),
                retainedNaturalDays: retainedNaturalDays
            ))
            Self.write(messages, to: fileURL, retainedNaturalDays: retainedNaturalDays)
            return messages
        } catch {
            return seed()
        }
    }

    func save(_ messages: [AnalysisMessage]) {
        AnalysisMessageFileWriter.shared.performSynchronously(to: fileURL) {
            Self.write(messages, to: fileURL, retainedNaturalDays: retainedNaturalDays)
        }
    }

    func saveInBackground(_ messages: [AnalysisMessage]) {
        let fileURL = fileURL
        let retainedNaturalDays = retainedNaturalDays
        AnalysisMessageFileWriter.shared.enqueue(messages, to: fileURL, retainedNaturalDays: retainedNaturalDays)
    }

    static func waitForBackgroundWrites() async {
        await AnalysisMessageFileWriter.shared.waitForPendingWrites()
    }

    fileprivate static func write(_ messages: [AnalysisMessage], to fileURL: URL, retainedNaturalDays: Int) {
        guard let data = try? JSONEncoder.analysisMessages.encode(pruneExpired(messages, retainedNaturalDays: retainedNaturalDays)) else { return }
        try? data.write(to: fileURL, options: [.atomic])
    }

    fileprivate static func pruneExpired(_ messages: [AnalysisMessage], retainedNaturalDays: Int, now: Date = Date()) -> [AnalysisMessage] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let cutoff = calendar.date(byAdding: .day, value: -(retainedNaturalDays - 1), to: today) ?? today
        return messages.filter { $0.time >= cutoff }
    }

    private func normalizeLoadedMessages(_ messages: [AnalysisMessage]) -> [AnalysisMessage] {
        messages.map { message in
            guard message.role == .assistant, message.hasAnimatedDisplay == false else {
                return message
            }
            var normalized = message
            normalized.hasAnimatedDisplay = true
            return normalized
        }
    }
}

private final class AnalysisMessageFileWriter: @unchecked Sendable {
    static let shared = AnalysisMessageFileWriter()
    private let lock = NSLock()
    private var queues: [String: DispatchQueue] = [:]

    func enqueue(_ messages: [AnalysisMessage], to fileURL: URL, retainedNaturalDays: Int) {
        queue(for: fileURL).async {
            AnalysisMessageStore.write(messages, to: fileURL, retainedNaturalDays: retainedNaturalDays)
        }
    }

    func performSynchronously<T>(to fileURL: URL, _ operation: () -> T) -> T {
        queue(for: fileURL).sync(execute: operation)
    }

    func waitForPendingWrites() async {
        let queues = allQueues()
        await Task.detached(priority: .utility) {
            queues.forEach { $0.sync {} }
        }.value
    }

    private func queue(for fileURL: URL) -> DispatchQueue {
        let key = fileURL.standardizedFileURL.path
        lock.lock()
        defer { lock.unlock() }
        if let queue = queues[key] { return queue }
        let queue = DispatchQueue(label: "MacPortfolioDashboard.AnalysisMessageStore.\(key)")
        queues[key] = queue
        return queue
    }

    private func allQueues() -> [DispatchQueue] {
        lock.lock()
        defer { lock.unlock() }
        return Array(queues.values)
    }
}
private extension JSONEncoder {
    static var analysisMessages: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}

private extension JSONDecoder {
    static var analysisMessages: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
