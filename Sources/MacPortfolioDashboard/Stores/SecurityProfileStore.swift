import Foundation

struct SecurityProfileStore {
    private let fileURL: URL

    init(filename: String = "security-profiles.json", directoryURL: URL? = nil) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let directory = directoryURL ?? support.appendingPathComponent("MacPortfolioDashboard", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.fileURL = directory.appendingPathComponent(filename)
    }

    func load(seed: () -> [String: SecurityProfile]) -> [String: SecurityProfile] {
        guard let data = try? Data(contentsOf: fileURL) else {
            let profiles = seed()
            save(profiles)
            return profiles
        }

        do {
            return try JSONDecoder.securityProfile.decode([String: SecurityProfile].self, from: data)
        } catch {
            return seed()
        }
    }

    func save(_ profiles: [String: SecurityProfile]) {
        guard let data = try? JSONEncoder.securityProfile.encode(profiles) else { return }
        try? data.write(to: fileURL, options: [.atomic])
    }
}

private extension JSONEncoder {
    static var securityProfile: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}

private extension JSONDecoder {
    static var securityProfile: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
