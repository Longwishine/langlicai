import AVFoundation
import Foundation
import Observation
import Speech

struct SpeechFileEvent {
    var text: String?
    var isFinal = false
    var error: NSError?
}

@MainActor
protocol SpeechFileRecognizing {
    func start(url: URL, contextualStrings: [String], receive: @escaping @MainActor (SpeechFileEvent) -> Void) throws -> () -> Void
}

// File requests signal EOF themselves. Neither finish() nor endAudio() is sent:
// all samples are available before the recognition service starts reading them.
@MainActor
struct LocalSpeechFileRecognizer: SpeechFileRecognizing {
    func start(url: URL, contextualStrings: [String], receive: @escaping @MainActor (SpeechFileEvent) -> Void) throws -> () -> Void {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            throw RecordedSpeechFailure(message: "请在系统设置的“隐私与安全性 > 语音识别”中允许浪理财。")
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")),
              recognizer.supportsOnDeviceRecognition else {
            throw RecordedSpeechFailure(message: "本机的离线中文语音识别暂不可用，请检查系统中文听写及语言下载。")
        }
        guard recognizer.isAvailable else {
            throw RecordedSpeechFailure(message: "系统语音识别服务暂时不可用，请稍后重试。")
        }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        request.contextualStrings = Array(contextualStrings.prefix(100))
        let task = recognizer.recognitionTask(with: request) { result, error in
            let event = SpeechFileEvent(text: result?.bestTranscription.formattedString,
                isFinal: result?.isFinal ?? false, error: error.map { $0 as NSError })
            Task { @MainActor in receive(event) }
        }
        // Keep the recognizer and request alive for the entire attempt.
        return { [recognizer, request, task] in
            task.cancel()
            _ = recognizer
            _ = request
        }
    }
}

struct RecordedSpeechFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

// Short-lived, private recording. Ownership is never transferred to the ledger.
// Deinitialization also cleans up if a menu is destroyed during recording.
final class SpeechRecordingFile {
    let directory: URL
    let url: URL

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("langlicai-voice-" + UUID().uuidString, isDirectory: true)
        url = directory.appendingPathComponent("recording.wav")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700])
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    static func snapshot(of url: URL) throws -> SpeechAudioSnapshot {
        let file = try AVAudioFile(forReading: url)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4096) else {
            throw RecordedSpeechFailure(message: "无法读取录音，请重新录音。")
        }
        let monitor = SpeechAudioMonitor()
        while file.framePosition < file.length {
            try file.read(into: buffer)
            guard buffer.frameLength > 0 else { break }
            monitor.consume(buffer)
        }
        return monitor.snapshot
    }
}

@MainActor
@Observable
final class RecordedSpeechRecognizer {
    private var lifecycle = SpeechRecognitionLifecycle()
    var isRecording: Bool { lifecycle.phase == .recording }
    var isStarting: Bool { lifecycle.phase == .starting }
    var isFinishing: Bool { lifecycle.phase == .finishing }
    var transcript: String { lifecycle.transcript }
    var completion: SpeechRecognitionCompletion? { lifecycle.completion }
    var errorMessage: String? { completion?.failure ?? completion?.warning }
    private(set) var inputLevel = 0.0
    private(set) var isRetrying = false
    var contextualStrings: [String] = []

    private let service: any SpeechFileRecognizing
    private let timeout: Duration
    private let retryGrace: Duration
    private var recorder: AVAudioRecorder?
    private var recording: SpeechRecordingFile?
    private var sourceURL: URL?
    private var audio = SpeechAudioSnapshot(frames: 0, duration: 0, peak: 0, recentPeak: 0)
    private var attemptID = UUID()
    private var attemptCount = 0
    private var cancelRecognition: (() -> Void)?
    private var meterTask: Task<Void, Never>?
    private var deadlineTask: Task<Void, Never>?
    private var settlementTask: Task<Void, Never>?
    private var attemptTimeout: Task<Void, Never>?

    init(service: (any SpeechFileRecognizing)? = nil,
         timeout: Duration = .seconds(15), retryGrace: Duration = .seconds(1)) {
        self.service = service ?? LocalSpeechFileRecognizer()
        self.timeout = timeout
        self.retryGrace = retryGrace
    }

    func startRecording() async {
        guard !lifecycle.isActive else { return }
        stop()
        let id = lifecycle.begin()
        let permissionError = await requestPermissions(id: id)
        guard lifecycle.id == id, lifecycle.isActive else { return }
        if let permissionError { fail(id: id, message: permissionError); return }
        do {
            let recording = try SpeechRecordingFile()
            self.recording = recording
            sourceURL = recording.url
            let recorder = try AVAudioRecorder(url: recording.url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 16_000,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false
            ])
            self.recorder = recorder
            recorder.isMeteringEnabled = true
            guard recorder.prepareToRecord(), recorder.record() else {
                throw RecordedSpeechFailure(message: "无法启动麦克风，请检查系统输入设备。")
            }
            lifecycle.started(id: id)
            meterTask = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self, self.lifecycle.id == id, self.isRecording, let recorder = self.recorder else { return }
                    recorder.updateMeters()
                    self.inputLevel = min(1, pow(10, Double(recorder.peakPower(forChannel: 0)) / 20) * 8)
                    if !recorder.isRecording || recorder.currentTime >= 60 {
                        self.finishRecording()
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
        } catch { fail(id: id, message: "录音失败：\(error.localizedDescription)") }
    }

    func finishRecording() {
        let id = lifecycle.id
        guard lifecycle.finish(id: id) else { return }
        endCapture()
        guard let sourceURL else { fail(id: id, message: "没有可读取的录音，请重新录音。"); return }
        startTranscription(url: sourceURL, id: id)
    }

    // The same file-reading and recognition path used by the microphone flow.
    // Verification does not request permission or open the microphone.
    func verifyAudioFile(_ url: URL) {
        guard !lifecycle.isActive else { return }
        stop()
        let id = lifecycle.begin()
        sourceURL = url
        lifecycle.started(id: id)
        lifecycle.finish(id: id)
        startTranscription(url: url, id: id)
    }

    func stop() {
        lifecycle.cancel()
        releaseResources()
    }

    private func startTranscription(url: URL, id: UUID) {
        do {
            audio = try SpeechRecordingFile.snapshot(of: url)
            guard audio.frames > 0, audio.peak >= 0.0008 else {
                fail(id: id, message: audio.emptyResultMessage(timedOut: false))
                return
            }
            deadlineTask = Task { [weak self] in
                guard let self else { return }
                try? await Task.sleep(for: self.timeout)
                guard !Task.isCancelled, self.lifecycle.id == id, self.lifecycle.isActive else { return }
                self.settle(id: id, timedOut: true)
            }
            startAttempt(url: url, id: id)
        } catch { fail(id: id, message: "无法读取录音：\(error.localizedDescription)") }
    }

    private func startAttempt(url: URL, id: UUID) {
        // Invalidate the old callback before cancelling its task.
        attemptID = UUID()
        let attempt = attemptID
        cancelRecognition?()
        cancelRecognition = nil
        attemptTimeout?.cancel(); attemptTimeout = nil
        attemptCount += 1
        do {
            let cancel = try service.start(url: url, contextualStrings: contextualStrings) { [weak self] event in
                self?.receive(event, id: id, attempt: attempt)
            }
            // A test adapter may complete synchronously during start().
            if lifecycle.id == id, lifecycle.isActive, attemptID == attempt { cancelRecognition = cancel }
            else { cancel() }
            if attemptCount == 1, lifecycle.id == id, lifecycle.isActive {
                attemptTimeout = Task { [weak self] in
                    guard let self else { return }
                    try? await Task.sleep(for: self.timeout / 2)
                    guard !Task.isCancelled, self.lifecycle.id == id, self.lifecycle.isActive,
                          self.attemptID == attempt, self.transcript.isEmpty else { return }
                    self.settlementTask?.cancel(); self.settlementTask = nil
                    self.isRetrying = true
                    self.startAttempt(url: url, id: id)
                }
            }
        } catch {
            if let failure = error as? RecordedSpeechFailure { fail(id: id, message: failure.message) }
            else { receive(SpeechFileEvent(error: error as NSError), id: id, attempt: attempt) }
        }
    }

    private func receive(_ event: SpeechFileEvent, id: UUID, attempt: UUID) {
        guard lifecycle.id == id, lifecycle.isActive, attemptID == attempt else { return }
        if let error = event.error {
            NSLog("Recorded speech callback domain=%@ code=%ld attempt=%ld", error.domain, error.code, attemptCount)
        }
        let effect = lifecycle.receive(id: id, text: event.text, isFinal: event.isFinal,
            error: event.error == nil ? nil : "系统语音识别服务提前结束。")
        switch effect {
        case .none: break
        case .complete: releaseResources()
        case .settle:
            guard settlementTask == nil else { return }
            settlementTask = Task { [weak self] in
                guard let self else { return }
                try? await Task.sleep(for: self.retryGrace)
                guard !Task.isCancelled, self.lifecycle.id == id, self.lifecycle.isActive, self.attemptID == attempt else { return }
                self.settlementTask = nil
                if self.transcript.isEmpty, self.attemptCount < 2, let url = self.sourceURL {
                    self.isRetrying = true
                    self.startAttempt(url: url, id: id)
                } else { self.settle(id: id, timedOut: false) }
            }
        }
    }

    private func settle(id: UUID, timedOut: Bool) {
        NSLog("Recorded speech completion frames=%llu duration=%.2f timeout=%d hasText=%d attempts=%ld",
            audio.frames, audio.duration, timedOut ? 1 : 0, transcript.isEmpty ? 0 : 1, attemptCount)
        lifecycle.settle(id: id, emptyMessage: audio.emptyResultMessage(timedOut: timedOut), timeout: timedOut)
        releaseResources()
    }

    private func fail(id: UUID, message: String) {
        lifecycle.fail(id: id, message: message)
        releaseResources()
    }

    private func endCapture() {
        meterTask?.cancel(); meterTask = nil
        recorder?.stop()
        recorder = nil // close the WAV header before creating a URL request
        inputLevel = 0
    }

    private func releaseResources() {
        attemptID = UUID()
        deadlineTask?.cancel(); deadlineTask = nil
        settlementTask?.cancel(); settlementTask = nil
        attemptTimeout?.cancel(); attemptTimeout = nil
        endCapture()
        cancelRecognition?(); cancelRecognition = nil
        sourceURL = nil
        recording = nil
        attemptCount = 0
        isRetrying = false
    }

    private func requestPermissions(id: UUID) async -> String? {
        let status: SFSpeechRecognizerAuthorizationStatus
        if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
            status = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
        } else { status = SFSpeechRecognizer.authorizationStatus() }
        guard lifecycle.id == id, lifecycle.isActive else { return nil }
        guard status == .authorized else {
            return "请在系统设置的“隐私与安全性 > 语音识别”中允许浪理财。"
        }
        let microphoneGranted: Bool
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: microphoneGranted = true
        case .notDetermined:
            microphoneGranted = await withCheckedContinuation { continuation in
                AVCaptureDevice.requestAccess(for: .audio) { continuation.resume(returning: $0) }
            }
        default: microphoneGranted = false
        }
        return microphoneGranted ? nil : "请在系统设置的“隐私与安全性 > 麦克风”中允许浪理财。"
    }
}
