import Foundation

struct NewsImpactScoreStore {
    private let fileURL: URL

    init(directoryURL: URL? = nil) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let directory = directoryURL ?? support.appendingPathComponent("MacPortfolioDashboard", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.fileURL = directory.appendingPathComponent("news-impact-score.json")
    }

    func load() -> NewsImpactScore? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(NewsImpactScore.self, from: data)
    }

    func save(_ score: NewsImpactScore) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(score) else { return }
        try? data.write(to: fileURL, options: [.atomic])
    }
}
