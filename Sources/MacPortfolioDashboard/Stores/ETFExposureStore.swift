import Foundation

struct ETFExposureStore {
    private let fileURL: URL

    init(filename: String = "tencent-etf-disclosures.json", directoryURL: URL? = nil) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let directory = directoryURL ?? support.appendingPathComponent("MacPortfolioDashboard", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.fileURL = directory.appendingPathComponent(filename)
    }

    func load() -> [String: ETFExposure] {
        guard let data = try? Data(contentsOf: fileURL),
              let exposures = try? JSONDecoder.etfExposure.decode([ETFExposure].self, from: data) else {
            return [:]
        }
        return exposures.reduce(into: [String: ETFExposure]()) { result, exposure in
            guard let current = result[exposure.code] else {
                result[exposure.code] = exposure
                return
            }
            // A cache may contain the same code more than once. Keep the newest
            // fetched record; when timestamps are unavailable, retain the later
            // record in the persisted array.
            if (current.fetchedAt == nil && exposure.fetchedAt != nil)
                || (current.fetchedAt == nil && exposure.fetchedAt == nil)
                || (current.fetchedAt != nil && exposure.fetchedAt != nil && exposure.fetchedAt! >= current.fetchedAt!)
            {
                result[exposure.code] = exposure
            }
        }
    }

    @discardableResult
    func save(_ exposures: [String: ETFExposure]) -> Bool {
        let values = exposures.values.sorted { $0.code < $1.code }
        guard let data = try? JSONEncoder.etfExposure.encode(values) else { return false }
        do {
            try data.write(to: fileURL, options: [.atomic])
            return true
        } catch {
            return false
        }
    }
}

private extension JSONEncoder {
    static var etfExposure: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}

private extension JSONDecoder {
    static var etfExposure: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
