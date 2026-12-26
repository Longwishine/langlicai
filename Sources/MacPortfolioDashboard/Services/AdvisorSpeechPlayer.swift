import AVFoundation
import Foundation
import Observation

@MainActor
@Observable
final class AdvisorSpeechPlayer: NSObject, AVAudioPlayerDelegate {
    static let newsGuideSpeechID = UUID(uuidString: "0A1E7C79-7AA3-4F39-B80B-9B5E9D830001")!

    var playingMessageID: UUID?
    var loadingMessageID: UUID?
    var errorMessage: String?
    var preparingMessageIDs: Set<UUID> = []

    private let session: URLSession = .shared
    private var audioPlayer: AVAudioPlayer?
    private var activeID: UUID?
    private var currentChunkIndex = -1
    private var generatedChunkCount = 0
    private var totalChunkCount = 0
    private var isGenerating = false
    private var isWaitingForNextChunk = false
    private var generationTask: Task<Void, Never>?
    private var preparationTasks: [UUID: Task<Void, Never>] = [:]

    func prepare(text: String, id: UUID) {
        guard cachedChunkURLs(for: id).isEmpty else { return }
        guard !preparingMessageIDs.contains(id) else { return }

        let chunks = Self.speechChunks(from: Self.spokenText(from: text))
        guard !chunks.isEmpty else { return }

        Self.deleteCachedAudio(for: id)
        preparingMessageIDs.insert(id)
        preparationTasks[id] = Task { [weak self] in
            guard let self else { return }
            await self.generatePreparedChunks(chunks, for: id)
        }
    }

    func isPreparing(_ id: UUID) -> Bool {
        preparingMessageIDs.contains(id)
    }

    func togglePlayback(for message: AnalysisMessage) async {
        guard message.role == .assistant else { return }
        await togglePlayback(text: message.text, id: message.id)
    }

    func togglePlayback(text: String, id: UUID) async {
        if playingMessageID == id || loadingMessageID == id {
            stop()
            return
        }

        stop()
        errorMessage = nil
        activeID = id

        if preparingMessageIDs.contains(id) {
            loadingMessageID = id
            return
        }

        let cachedChunks = cachedChunkURLs(for: id)
        if !cachedChunks.isEmpty {
            totalChunkCount = cachedChunks.count
            generatedChunkCount = cachedChunks.count
            playChunk(at: 0)
            return
        }

        let spokenText = Self.spokenText(from: text)
        let chunks = Self.speechChunks(from: spokenText)
        guard !chunks.isEmpty else {
            errorMessage = "朗读失败：没有可朗读的内容"
            activeID = nil
            return
        }

        deleteCachedAudio(for: id)
        loadingMessageID = id
        totalChunkCount = chunks.count
        generatedChunkCount = 0
        isGenerating = true

        generationTask = Task { [weak self] in
            guard let self else { return }
            await self.generateChunks(chunks, for: id)
        }
    }

    func stop() {
        generationTask?.cancel()
        generationTask = nil
        audioPlayer?.stop()
        audioPlayer = nil
        playingMessageID = nil
        loadingMessageID = nil
        activeID = nil
        currentChunkIndex = -1
        generatedChunkCount = 0
        totalChunkCount = 0
        isGenerating = false
        isWaitingForNextChunk = false
    }

    func deleteCachedAudio(for id: UUID) {
        Self.deleteCachedAudio(for: id)
    }

    static func deleteCachedAudio(for id: UUID) {
        let fileManager = FileManager.default
        for url in allChunkURLs(for: id) {
            try? fileManager.removeItem(at: url)
        }
        try? fileManager.removeItem(at: legacyAudioURL(for: id))
        try? fileManager.removeItem(at: completionMarkerURL(for: id))
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            guard self.audioPlayer === player else { return }
            self.playNextChunkIfPossible()
        }
    }

    private func generateChunks(_ chunks: [String], for id: UUID) async {
        do {
            for (index, chunk) in chunks.enumerated() {
                if Task.isCancelled { return }
                let audioData = try await synthesizeCleanText(chunk)
                if Task.isCancelled { return }
                try writeAudioData(audioData, for: id, chunkIndex: index)
                generatedChunkCount = index + 1

                if index == 0, activeID == id, playingMessageID == nil {
                    loadingMessageID = nil
                    playChunk(at: 0)
                } else if isWaitingForNextChunk, activeID == id {
                    isWaitingForNextChunk = false
                    playNextChunkIfPossible()
                }
            }
            try writeCompletionMarker(for: id, chunkCount: chunks.count)
            isGenerating = false
            loadingMessageID = nil
        } catch {
            isGenerating = false
            loadingMessageID = nil
            playingMessageID = nil
            guard !Self.isCancellation(error) else {
                if activeID == id {
                    activeID = nil
                }
                return
            }
            if activeID == id {
                errorMessage = "朗读失败：\(error.localizedDescription)"
            }
        }
    }

    private func generatePreparedChunks(_ chunks: [String], for id: UUID) async {
        do {
            for (index, chunk) in chunks.enumerated() {
                if Task.isCancelled { return }
                let audioData = try await synthesizeCleanText(chunk)
                if Task.isCancelled { return }
                try writeAudioData(audioData, for: id, chunkIndex: index)
            }
            try writeCompletionMarker(for: id, chunkCount: chunks.count)
            preparingMessageIDs.remove(id)
            preparationTasks[id] = nil

            if activeID == id, loadingMessageID == id {
                let cachedChunks = cachedChunkURLs(for: id)
                totalChunkCount = cachedChunks.count
                generatedChunkCount = cachedChunks.count
                isGenerating = false
                playChunk(at: 0)
            }
        } catch {
            preparingMessageIDs.remove(id)
            preparationTasks[id] = nil
            Self.deleteCachedAudio(for: id)
            guard !Self.isCancellation(error) else { return }
            if activeID == id {
                loadingMessageID = nil
                activeID = nil
                errorMessage = "音频预加载失败：\(error.localizedDescription)"
            }
        }
    }

    private func playNextChunkIfPossible() {
        let nextIndex = currentChunkIndex + 1
        if nextIndex < generatedChunkCount {
            playChunk(at: nextIndex)
        } else if isGenerating, nextIndex < totalChunkCount {
            audioPlayer = nil
            isWaitingForNextChunk = true
            loadingMessageID = activeID
        } else {
            audioPlayer = nil
            playingMessageID = nil
            loadingMessageID = nil
            activeID = nil
            currentChunkIndex = -1
            isWaitingForNextChunk = false
        }
    }

    private func playChunk(at index: Int) {
        guard let id = activeID else { return }
        let url = audioURL(for: id, chunkIndex: index)
        guard FileManager.default.fileExists(atPath: url.path) else {
            isWaitingForNextChunk = isGenerating
            return
        }
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.delegate = self
            player.prepareToPlay()
            audioPlayer = player
            currentChunkIndex = index
            loadingMessageID = nil
            playingMessageID = id
            player.play()
        } catch {
            playingMessageID = nil
            loadingMessageID = nil
            errorMessage = "朗读失败：\(error.localizedDescription)"
        }
    }

    private func synthesizeCleanText(_ text: String) async throws -> Data {
        guard !text.isEmpty else { throw AdvisorSpeechError.emptyText }
        guard !AppConfig.xiaomiMiMoAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AdvisorSpeechError.missingAPIKey
        }
        guard let endpoint = URL(string: "\(AppConfig.xiaomiMiMoBaseURL)/chat/completions") else {
            throw AdvisorSpeechError.invalidResponse
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(AppConfig.xiaomiMiMoAPIKey)", forHTTPHeaderField: "Authorization")
        request.setValue(AppConfig.xiaomiMiMoAPIKey, forHTTPHeaderField: "api-key")

        let payload = MiMoSpeechRequest(
            model: AppConfig.xiaomiMiMoTTSModel,
            messages: [
                MiMoSpeechMessage(role: "user", content: "用沉稳、清晰、略带私人理财师质感的普通话朗读。语速中等偏快，重要风险提示处略微放慢。"),
                MiMoSpeechMessage(role: "assistant", content: text)
            ],
            audio: MiMoSpeechAudio(format: "wav", voice: AppConfig.xiaomiMiMoTTSVoice)
        )
        request.httpBody = try JSONEncoder().encode(payload)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AdvisorSpeechError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            let message = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
            throw AdvisorSpeechError.requestFailed(message.limited(to: 420))
        }
        let speechResponse = try JSONDecoder().decode(MiMoSpeechResponse.self, from: data)
        guard let encodedAudio = speechResponse.choices.first?.message.audio?.data,
              let audioData = Data(base64Encoded: encodedAudio) else {
            throw AdvisorSpeechError.invalidResponse
        }
        return audioData
    }

    private func writeAudioData(_ data: Data, for id: UUID, chunkIndex: Int) throws {
        try ensureCacheDirectory()
        try data.write(to: audioURL(for: id, chunkIndex: chunkIndex), options: [.atomic])
    }

    private static func cachedChunkURLs(for id: UUID) -> [URL] {
        let directory = cacheDirectory()
        guard let expectedChunkCount = completedChunkCount(for: id) else {
            let legacyURL = legacyAudioURL(for: id)
            return FileManager.default.fileExists(atPath: legacyURL.path) ? [legacyURL] : []
        }
        let prefix = "\(id.uuidString)-"
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let chunkURLs = urls
            .filter { $0.lastPathComponent.hasPrefix(prefix) && $0.pathExtension == "wav" }
            .sorted { lhs, rhs in
                chunkIndex(from: lhs) < chunkIndex(from: rhs)
            }
        return chunkURLs.count == expectedChunkCount ? chunkURLs : []
    }

    private static func allChunkURLs(for id: UUID) -> [URL] {
        let directory = cacheDirectory()
        let prefix = "\(id.uuidString)-"
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.lastPathComponent.hasPrefix(prefix) && $0.pathExtension == "wav" }
    }

    private func cachedChunkURLs(for id: UUID) -> [URL] {
        Self.cachedChunkURLs(for: id)
    }

    private func audioURL(for id: UUID, chunkIndex: Int) -> URL {
        Self.cacheDirectory().appendingPathComponent("\(id.uuidString)-\(chunkIndex).wav")
    }

    private static func legacyAudioURL(for id: UUID) -> URL {
        cacheDirectory().appendingPathComponent("\(id.uuidString).wav")
    }

    private static func completionMarkerURL(for id: UUID) -> URL {
        cacheDirectory().appendingPathComponent("\(id.uuidString).complete")
    }

    private static func cacheDirectory() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return support
            .appendingPathComponent("MacPortfolioDashboard", isDirectory: true)
            .appendingPathComponent("SpeechCache", isDirectory: true)
    }

    private func ensureCacheDirectory() throws {
        try FileManager.default.createDirectory(at: Self.cacheDirectory(), withIntermediateDirectories: true)
    }

    private func writeCompletionMarker(for id: UUID, chunkCount: Int) throws {
        try ensureCacheDirectory()
        try "\(chunkCount)".write(to: Self.completionMarkerURL(for: id), atomically: true, encoding: .utf8)
    }

    private static func completedChunkCount(for id: UUID) -> Int? {
        guard let text = try? String(contentsOf: completionMarkerURL(for: id), encoding: .utf8),
              let count = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              count > 0 else {
            return nil
        }
        return count
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError {
            return true
        }
        if let urlError = error as? URLError, urlError.code == .cancelled {
            return true
        }
        let message = error.localizedDescription.localizedLowercase
        return message.contains("cancelled") || message.contains("canceled") || message.contains("已取消")
    }

    private static func chunkIndex(from url: URL) -> Int {
        let filename = url.deletingPathExtension().lastPathComponent
        return Int(filename.split(separator: "-").last ?? "") ?? 0
    }

    private static func speechChunks(from text: String, maxLength: Int = 520) -> [String] {
        let paragraphs = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let units = paragraphs.isEmpty ? [text] : paragraphs
        var chunks: [String] = []
        var current = ""

        for unit in units.flatMap({ splitLongText($0, maxLength: maxLength) }) {
            if current.isEmpty {
                current = unit
            } else if current.count + unit.count + 1 <= maxLength {
                current += "\n" + unit
            } else {
                chunks.append(current)
                current = unit
            }
        }
        if !current.isEmpty {
            chunks.append(current)
        }
        return chunks
    }

    private static func splitLongText(_ text: String, maxLength: Int) -> [String] {
        guard text.count > maxLength else { return [text] }
        let separators = CharacterSet(charactersIn: "。！？；.!?;，, ")
        var parts: [String] = []
        var current = ""
        for scalar in text.unicodeScalars {
            current.unicodeScalars.append(scalar)
            if current.count >= maxLength || (current.count >= maxLength / 2 && separators.contains(scalar)) {
                parts.append(current.trimmingCharacters(in: .whitespacesAndNewlines))
                current = ""
            }
        }
        if !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append(current.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return parts
    }

    private static func spokenText(from markdown: String) -> String {
        let normalizedLines = markdown
            .components(separatedBy: .newlines)
            .compactMap { rawLine -> String? in
                let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !line.isEmpty else { return "" }
                if line.range(of: #"^\|?\s*:?-{3,}:?\s*(\|\s*:?-{3,}:?\s*)+\|?$"#, options: .regularExpression) != nil {
                    return nil
                }
                if line.hasPrefix("|"), line.hasSuffix("|") {
                    return line
                        .split(separator: "|")
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                        .joined(separator: "，")
                }
                return line
            }
            .joined(separator: "\n")

        return normalizedLines
            .replacingOccurrences(of: #"(\d+(?:\.\d+)?)%"#, with: "百分之$1", options: .regularExpression)
            .replacingOccurrences(of: #"(?<=\d)\.(?=\d)"#, with: "点", options: .regularExpression)
            .replacingOccurrences(of: #"(?m)^\s{0,3}#{1,6}\s*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?m)^\s*[-*+]\s+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?m)^\s*\d+\.\s+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"https?://\S+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\*\*([^*]+)\*\*"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"\*([^*]+)\*"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"`([^`]+)`"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"[/\\|#*_~>`<\[\]{}()（）【】「」『』“”‘’""'':：;；,，.。!！?？、·•$￥%]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private enum AdvisorSpeechError: LocalizedError {
    case emptyText
    case missingAPIKey
    case invalidResponse
    case requestFailed(String)

    var errorDescription: String? {
        switch self {
        case .emptyText:
            return "没有可朗读的内容"
        case .missingAPIKey:
            return "缺少 MiMo API Key"
        case .invalidResponse:
            return "MiMo 没有返回可播放音频"
        case .requestFailed(let message):
            return message
        }
    }
}

private struct MiMoSpeechRequest: Encodable {
    let model: String
    let messages: [MiMoSpeechMessage]
    let audio: MiMoSpeechAudio
}

private struct MiMoSpeechMessage: Codable {
    let role: String
    let content: String
}

private struct MiMoSpeechAudio: Encodable {
    let format: String
    let voice: String
}

private struct MiMoSpeechResponse: Decodable {
    struct Choice: Decodable {
        let message: Message
    }

    struct Message: Decodable {
        let audio: Audio?
    }

    struct Audio: Decodable {
        let data: String
    }

    let choices: [Choice]
}
