import AVFoundation
import Foundation
import Testing
@testable import MacPortfolioDashboard

@MainActor
private final class SpeechFileStub: SpeechFileRecognizing {
    var urls: [URL] = []
    var callbacks: [@MainActor (SpeechFileEvent) -> Void] = []
    var cancellations = 0
    var synchronousResult: SpeechFileEvent?

    func start(url: URL, contextualStrings: [String], receive: @escaping @MainActor (SpeechFileEvent) -> Void) throws -> () -> Void {
        urls.append(url)
        callbacks.append(receive)
        if let synchronousResult { receive(synchronousResult) }
        return { self.cancellations += 1 }
    }
}

@Suite("完整录音本地识别与恢复")
@MainActor
struct RecordedSpeechRecognizerTests {
    private func audioFile(quiet: Bool = false) throws -> SpeechRecordingFile {
        let owned = try SpeechRecordingFile()
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000))
        buffer.frameLength = 16_000
        let samples = try #require(buffer.floatChannelData?[0])
        for index in 0..<16_000 { samples[index] = quiet ? 0 : Float(sin(Double(index) * 0.08) * 0.2) }
        let file = try AVAudioFile(forWriting: owned.url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false
        ])
        try file.write(from: buffer)
        return owned // the local AVAudioFile is closed before recognition starts
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        #expect(condition())
    }

    @Test("WAV 完整关闭后包含全部帧，私有临时文件随所有者销毁")
    func completeRecordingAndCleanup() throws {
        var recording: SpeechRecordingFile? = try audioFile()
        let url = try #require(recording?.url)
        let directory = try #require(recording?.directory)
        let attributes = try FileManager.default.attributesOfItem(atPath: directory.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o700)
        let audio = try SpeechRecordingFile.snapshot(of: url)
        #expect(audio.frames == 16_000 && audio.duration == 1 && audio.peak > 0.19)
        recording = nil
        #expect(!FileManager.default.fileExists(atPath: directory.path))
    }

    @Test("系统空结果后同一录音自动重试；旧请求迟到回调不能覆盖新结果")
    func retriesSameAudio() async throws {
        let recording = try audioFile()
        let stub = SpeechFileStub()
        let speech = RecordedSpeechRecognizer(service: stub, retryGrace: .milliseconds(5))
        speech.verifyAudioFile(recording.url)
        #expect(speech.isFinishing && speech.completion == nil)
        stub.callbacks[0](SpeechFileEvent(error: NSError(domain: "kAFAssistantErrorDomain", code: 1110)))
        try await waitUntil { stub.urls.count == 2 }
        #expect(stub.urls == [recording.url, recording.url] && stub.cancellations == 1)
        stub.callbacks[0](SpeechFileEvent(text: "错误的旧结果", isFinal: true))
        #expect(speech.transcript.isEmpty)
        stub.callbacks[1](SpeechFileEvent(text: "入金人民币一万元", isFinal: true))
        let result = try #require(speech.completion)
        #expect(result.failure == nil && result.text == "入金人民币一万元")
        let draft = try VoiceLedgerParser.parse(result.text, securities: [], defaultCurrency: .usd)
        #expect(draft.kind == .deposit && draft.amount == "10000" && draft.currency == .cny)
        #expect(stub.cancellations == 2 && !speech.isFinishing)
        #expect(FileManager.default.fileExists(atPath: recording.url.path)) // input verification file is not owned
    }

    @Test("服务无响应自动重试一次，整体截止时间不因重试延长")
    func boundedTimeout() async throws {
        let recording = try audioFile()
        let stub = SpeechFileStub()
        let speech = RecordedSpeechRecognizer(service: stub, timeout: .milliseconds(100), retryGrace: .milliseconds(5))
        let start = ContinuousClock.now
        speech.verifyAudioFile(recording.url)
        try await waitUntil { speech.completion != nil }
        #expect(stub.urls.count == 2 && stub.cancellations == 2)
        #expect(speech.completion?.failure?.contains("响应超时") == true)
        #expect(start.duration(to: .now) < .seconds(1))
    }

    @Test("已有中间文字时服务中断仍可填写；不重新识别或清空内容")
    func preservesPartialResult() async throws {
        let recording = try audioFile()
        let stub = SpeechFileStub()
        let speech = RecordedSpeechRecognizer(service: stub, retryGrace: .milliseconds(5))
        speech.verifyAudioFile(recording.url)
        stub.callbacks[0](SpeechFileEvent(text: "卖出英伟达两股每股二百美元"))
        stub.callbacks[0](SpeechFileEvent(text: "", error: NSError(domain: "speech", code: 1101)))
        try await waitUntil { speech.completion != nil }
        let result = try #require(speech.completion)
        let draft = try VoiceLedgerParser.parse(result.text, securities: [], defaultCurrency: .usd)
        #expect(result.failure == nil && result.warning != nil && stub.urls.count == 1)
        #expect(draft.kind == .sell && draft.shares == "2" && draft.price == "200")
    }

    @Test("错误先于终稿到达时接受排队终稿，避免无谓重试")
    func queuedFinalWins() throws {
        let recording = try audioFile()
        let stub = SpeechFileStub()
        let speech = RecordedSpeechRecognizer(service: stub)
        speech.verifyAudioFile(recording.url)
        stub.callbacks[0](SpeechFileEvent(error: NSError(domain: "speech", code: 1101)))
        stub.callbacks[0](SpeechFileEvent(text: "出金五百美元", isFinal: true))
        #expect(speech.completion?.text == "出金五百美元" && speech.completion?.failure == nil)
        #expect(stub.urls.count == 1)
    }

    @Test("关闭菜单与快速重录时取消请求，不接受已取消会话结果")
    func cancelAndRestart() async throws {
        let recording = try audioFile()
        let stub = SpeechFileStub()
        let speech = RecordedSpeechRecognizer(service: stub, retryGrace: .milliseconds(5))
        speech.verifyAudioFile(recording.url)
        stub.callbacks[0](SpeechFileEvent(isFinal: true))
        speech.stop()
        speech.verifyAudioFile(recording.url)
        try await Task.sleep(for: .milliseconds(20))
        #expect(stub.urls.count == 2)
        stub.callbacks[0](SpeechFileEvent(text: "入金错误金额", isFinal: true))
        #expect(speech.transcript.isEmpty && speech.completion == nil)
        stub.callbacks[1](SpeechFileEvent(text: "买入苹果五股每股二百美元", isFinal: true))
        #expect(speech.completion?.text == "买入苹果五股每股二百美元")
    }

    @Test("真正静音不触发识别和重试，提示检查输入音量")
    func silentAudio() throws {
        let recording = try audioFile(quiet: true)
        let stub = SpeechFileStub()
        let speech = RecordedSpeechRecognizer(service: stub)
        speech.verifyAudioFile(recording.url)
        #expect(stub.urls.isEmpty && speech.completion?.failure?.contains("音量很低") == true)
    }

    @Test("连续两次空结果后停止重试，后续结果不能更改已结算错误")
    func emptyResultsAreBounded() async throws {
        let recording = try audioFile()
        let stub = SpeechFileStub()
        let speech = RecordedSpeechRecognizer(service: stub, retryGrace: .milliseconds(5))
        speech.verifyAudioFile(recording.url)
        stub.callbacks[0](SpeechFileEvent(isFinal: true))
        try await waitUntil { stub.urls.count == 2 }
        stub.callbacks[1](SpeechFileEvent(isFinal: true))
        try await waitUntil { speech.completion != nil }
        #expect(stub.urls.count == 2 && stub.cancellations == 2 && speech.completion?.failure != nil)
        stub.callbacks[1](SpeechFileEvent(text: "不应再接受的文字", isFinal: true))
        #expect(speech.completion?.text.isEmpty == true && speech.completion?.failure != nil)
    }

    @Test("立即完成的识别请求也释放资源，不被启动收尾覆盖")
    func synchronousCompletion() throws {
        let recording = try audioFile()
        let stub = SpeechFileStub()
        stub.synchronousResult = SpeechFileEvent(text: "转入一百元", isFinal: true)
        let speech = RecordedSpeechRecognizer(service: stub)
        speech.verifyAudioFile(recording.url)
        #expect(speech.completion?.text == "转入一百元" && stub.cancellations == 1 && !speech.isFinishing)
    }
}
