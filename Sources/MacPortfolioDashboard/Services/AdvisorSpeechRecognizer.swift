import AVFoundation
import Foundation
import Observation
import Speech

struct SpeechAudioSnapshot {
    let frames: UInt64
    let duration: Double
    let peak: Float
    let recentPeak: Float

    func emptyResultMessage(timedOut: Bool) -> String {
        if frames == 0 { return "麦克风没有返回音频，请检查系统选择的输入设备后重试。" }
        if peak < 0.0008 { return "录音音量很低，尚未听清内容。请靠近麦克风，检查输入音量后重试。" }
        return timedOut
            ? "已收到录音，但系统识别响应超时。请稍后重试。"
            : "已收到录音，但系统没有返回识别文字。请稍后重试，或检查系统语音识别是否可用。"
    }
}

// Used from the audio render callback; no audio or recognized words are stored.
final class SpeechAudioMonitor: @unchecked Sendable {
    private let lock = NSLock()
    private var frames: UInt64 = 0
    private var duration = 0.0
    private var peak: Float = 0
    private var recentPeak: Float = 0

    func consume(_ buffer: AVAudioPCMBuffer) {
        var maximum: Float = 0
        if let channels = buffer.floatChannelData {
            let channelCount = Int(buffer.format.channelCount)
            let samples = Int(buffer.frameLength)
            if buffer.format.isInterleaved {
                for index in 0..<(samples * channelCount) {
                    let value = abs(channels[0][index])
                    if value.isFinite { maximum = max(maximum, value) }
                }
            } else {
                for channel in 0..<channelCount {
                    for index in 0..<samples {
                        let value = abs(channels[channel][index])
                        if value.isFinite { maximum = max(maximum, value) }
                    }
                }
            }
        }
        lock.lock()
        frames += UInt64(buffer.frameLength)
        if buffer.format.sampleRate > 0 { duration += Double(buffer.frameLength) / buffer.format.sampleRate }
        peak = max(peak, maximum)
        recentPeak = maximum
        lock.unlock()
    }

    var snapshot: SpeechAudioSnapshot {
        lock.lock(); defer { lock.unlock() }
        return SpeechAudioSnapshot(frames: frames, duration: duration, peak: peak, recentPeak: recentPeak)
    }
}

@MainActor
@Observable
final class AdvisorSpeechRecognizer {
    private var lifecycle = SpeechRecognitionLifecycle()
    var isRecording: Bool { lifecycle.phase == .recording }
    var isStarting: Bool { lifecycle.phase == .starting }
    var isFinishing: Bool { lifecycle.phase == .finishing }
    var transcript: String { lifecycle.transcript }
    var completion: SpeechRecognitionCompletion? { lifecycle.completion }
    var errorMessage: String? { completion?.failure ?? completion?.warning }
    private(set) var inputLevel = 0.0
    var contextualStrings: [String] = []

    // SwiftUI can construct unused @State defaults during refresh. Create these
    // resources only when recording starts, never as a view-construction side effect.
    private var audioEngine: AVAudioEngine?
    private var recognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var hasInstalledTap = false
    private var hasEndedAudio = false
    private var monitor = SpeechAudioMonitor()
    private var finishTimeout: Task<Void, Never>?
    private var settlementTask: Task<Void, Never>?
    private var meterTask: Task<Void, Never>?
    private let preferOnDevice: Bool

    init(preferOnDevice: Bool = false) { self.preferOnDevice = preferOnDevice }

    func toggleRecording() async {
        if isRecording { finishRecording() }
        else { await startRecording() }
    }

    func startRecording() async {
        guard !lifecycle.isActive else { return }
        stop()
        let id = lifecycle.begin()
        let permissionError = await requestPermissions(id: id)
        guard lifecycle.id == id, lifecycle.isActive else { return }
        if let permissionError { fail(id: id, message: permissionError); return }

        let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
        guard let recognizer, recognizer.isAvailable else {
            fail(id: id, message: "系统语音识别暂时不可用，请稍后再试。")
            return
        }
        self.recognizer = recognizer
        #if os(iOS)
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            fail(id: id, message: "无法启用麦克风：\(error.localizedDescription)")
            return
        }
        #endif

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        request.contextualStrings = Array(contextualStrings.prefix(100))
        request.requiresOnDeviceRecognition = preferOnDevice && recognizer.supportsOnDeviceRecognition
        recognitionRequest = request
        hasEndedAudio = false
        let engine = AVAudioEngine()
        audioEngine = engine
        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            fail(id: id, message: "没有检测到可用的麦克风，请检查系统输入设备。")
            return
        }
        let captureMonitor = SpeechAudioMonitor()
        monitor = captureMonitor
        inputNode.installTap(onBus: 0, bufferSize: 1_024, format: format) { [weak request] buffer, _ in
            captureMonitor.consume(buffer)
            request?.append(buffer)
        }
        hasInstalledTap = true
        attachRecognitionTask(recognizer: recognizer, request: request, id: id)
        do {
            engine.prepare()
            try engine.start()
            lifecycle.started(id: id)
            meterTask = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self, self.lifecycle.id == id, self.isRecording else { return }
                    self.inputLevel = min(1, Double(captureMonitor.snapshot.recentPeak) * 8)
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
        } catch { fail(id: id, message: "无法启动麦克风：\(error.localizedDescription)") }
    }

    func finishRecording() {
        let id = lifecycle.id
        guard lifecycle.finish(id: id) else { return }
        endCapture()
        recognitionTask?.finish()
        // Cold-start speech models may take longer than the former six seconds.
        finishTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(12))
            guard !Task.isCancelled, let self, self.lifecycle.id == id, self.lifecycle.isActive else { return }
            self.settle(id: id, timedOut: true)
        }
    }

    func stop() {
        lifecycle.cancel()
        releaseResources()
    }

    // Explicit command-line verification with generated speech, using the same
    // buffer request, callbacks and finalization as microphone capture. It never
    // requests permissions, opens the microphone or enables cloud recognition.
    func verifyAudioFile(_ url: URL) {
        guard !lifecycle.isActive else { return }
        stop()
        let id = lifecycle.begin()
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            fail(id: id, message: "验证未运行：本机尚未授权系统语音识别。")
            return
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")),
              recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            fail(id: id, message: "验证未运行：本机离线语音识别不可用。")
            return
        }
        do {
            let file = try AVAudioFile(forReading: url)
            let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1024)!
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.requiresOnDeviceRecognition = true
            request.shouldReportPartialResults = true
            request.contextualStrings = contextualStrings
            self.recognizer = recognizer
            recognitionRequest = request
            hasEndedAudio = false
            monitor = SpeechAudioMonitor()
            attachRecognitionTask(recognizer: recognizer, request: request, id: id)
            lifecycle.started(id: id)
            while file.framePosition < file.length {
                try file.read(into: buffer)
                guard buffer.frameLength > 0 else { break }
                monitor.consume(buffer)
                request.append(buffer)
            }
            finishRecording()
        } catch { fail(id: id, message: "音频验证失败：\(error.localizedDescription)") }
    }

    private func attachRecognitionTask(recognizer: SFSpeechRecognizer, request: SFSpeechRecognitionRequest, id: UUID) {
        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            // Snapshot callback data on its own queue, before crossing actor boundaries.
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let failure = error.map { $0 as NSError }
            Task { @MainActor [weak self] in
                self?.receive(id: id, text: text, isFinal: isFinal, error: failure)
            }
        }
    }

    private func receive(id: UUID, text: String?, isFinal: Bool, error: NSError?) {
        guard lifecycle.id == id, lifecycle.isActive else { return }
        if let error {
            // Diagnostic metadata only; never log the recording or its transcription.
            NSLog("Speech callback error domain=%@ code=%ld", error.domain, error.code)
        }
        let effect = lifecycle.receive(id: id, text: text, isFinal: isFinal,
            error: error == nil ? nil : "系统语音识别服务提前结束。")
        switch effect {
        case .none: break
        case .complete: releaseResources()
        case .settle:
            endCapture()
            // A terminal error/empty callback can precede a queued transcription.
            // Keep accepting callbacks for this session before deciding it is empty.
            guard settlementTask == nil else { return }
            settlementTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, let self, self.lifecycle.id == id, self.lifecycle.isActive else { return }
                self.settle(id: id, timedOut: false)
            }
        }
    }

    private func settle(id: UUID, timedOut: Bool) {
        let audio = monitor.snapshot
        NSLog("Speech completion frames=%llu duration=%.2f timeout=%d hasText=%d",
              audio.frames, audio.duration, timedOut ? 1 : 0, transcript.isEmpty ? 0 : 1)
        lifecycle.settle(id: id, emptyMessage: audio.emptyResultMessage(timedOut: timedOut), timeout: timedOut)
        releaseResources()
    }

    private func fail(id: UUID, message: String) {
        lifecycle.fail(id: id, message: message)
        releaseResources()
    }

    private func endCapture() {
        meterTask?.cancel(); meterTask = nil
        inputLevel = 0
        audioEngine?.stop()
        if hasInstalledTap {
            audioEngine?.inputNode.removeTap(onBus: 0)
            hasInstalledTap = false
        }
        // The request is ended once; cleanup must not send a second stop signal.
        if !hasEndedAudio, let recognitionRequest {
            hasEndedAudio = true
            recognitionRequest.endAudio()
        }
    }

    private func releaseResources() {
        finishTimeout?.cancel(); finishTimeout = nil
        settlementTask?.cancel(); settlementTask = nil
        endCapture()
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil
        recognizer = nil
        audioEngine?.reset()
        audioEngine = nil
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    private func requestPermissions(id: UUID) async -> String? {
        let speechStatus: SFSpeechRecognizerAuthorizationStatus
        if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
            speechStatus = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
        } else { speechStatus = SFSpeechRecognizer.authorizationStatus() }
        guard lifecycle.id == id, lifecycle.isActive else { return nil }
        guard speechStatus == .authorized else {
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
