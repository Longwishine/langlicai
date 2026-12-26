import Foundation

enum SpeechRecognitionPhase: Equatable {
    case idle, starting, recording, finishing, completed, failed, cancelled
}

struct SpeechRecognitionCompletion: Equatable, Identifiable {
    let id: UUID
    let text: String
    let warning: String?
    let failure: String?
}

// This owns the callback ordering rules. Stopping the microphone is not a result.
struct SpeechRecognitionLifecycle {
    enum Effect { case none, settle, complete }
    private(set) var id = UUID()
    private(set) var phase: SpeechRecognitionPhase = .idle
    private(set) var transcript = ""
    private(set) var completion: SpeechRecognitionCompletion?
    private var pendingError: String?

    var isActive: Bool { [.starting, .recording, .finishing].contains(phase) }

    mutating func begin() -> UUID {
        id = UUID()
        phase = .starting
        transcript = ""
        completion = nil
        pendingError = nil
        return id
    }

    mutating func started(id: UUID) {
        guard id == self.id, phase == .starting else { return }
        phase = .recording
    }

    @discardableResult mutating func finish(id: UUID) -> Bool {
        guard id == self.id, phase == .recording else { return false }
        phase = .finishing
        return true
    }

    mutating func receive(id: UUID, text: String?, isFinal: Bool, error: String?) -> Effect {
        guard id == self.id, isActive else { return .none }
        let incoming = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // Some Speech callbacks contain an empty result alongside an error.
        // Never erase words that have already been recognized.
        if !incoming.isEmpty { transcript = incoming }
        if isFinal, !transcript.isEmpty {
            publish(warning: incoming.isEmpty ? "系统未返回完整终稿，已保留识别文字，请核对交易信息。" : nil)
            return .complete
        }
        if let error { pendingError = error }
        if isFinal || error != nil {
            phase = .finishing
            return .settle
        }
        return .none
    }

    mutating func settle(id: UUID, emptyMessage: String, timeout: Bool = false) {
        guard id == self.id, isActive else { return }
        if !transcript.isEmpty {
            publish(warning: timeout ? "最终识别等待超时，已保留识别文字，请核对交易信息。" : "识别提前结束，已保留识别文字，请核对交易信息。")
        } else {
            phase = .failed
            completion = SpeechRecognitionCompletion(id: id, text: "", warning: nil,
                failure: pendingError.map { emptyMessage + "\n" + $0 } ?? emptyMessage)
        }
    }

    mutating func fail(id: UUID, message: String) {
        guard id == self.id, isActive else { return }
        phase = .failed
        completion = SpeechRecognitionCompletion(id: id, text: transcript, warning: nil, failure: message)
    }

    mutating func cancel() {
        id = UUID()
        phase = .cancelled
        completion = nil
    }

    private mutating func publish(warning: String?) {
        phase = .completed
        completion = SpeechRecognitionCompletion(id: id, text: transcript, warning: warning, failure: nil)
    }
}
