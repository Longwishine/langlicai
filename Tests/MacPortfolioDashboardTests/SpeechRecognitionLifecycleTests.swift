import AVFoundation
import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("语音结束时序与识别文字保留")
struct SpeechRecognitionLifecycleTests {
    @Test("停止麦克风不代表识别完成；等待停止之后到达的文字")
    func stopBeforeFirstTranscript() throws {
        var session = SpeechRecognitionLifecycle()
        let id = session.begin()
        session.started(id: id)
        let firstFinish = session.finish(id: id)
        let repeatedFinish = session.finish(id: id)
        #expect(firstFinish && !repeatedFinish)
        #expect(session.phase == .finishing && session.completion == nil)
        _ = session.receive(id: id, text: "入金人民币", isFinal: false, error: nil)
        #expect(session.completion == nil)
        _ = session.receive(id: id, text: "入金人民币一万元", isFinal: true, error: nil)
        let result = try #require(session.completion)
        #expect(result.text == "入金人民币一万元" && result.failure == nil)
        let draft = try VoiceLedgerParser.parse(result.text, securities: [], defaultCurrency: .usd)
        #expect(draft.amount == "10000" && draft.currency == .cny && draft.kind == .deposit)
    }

    @Test("空终稿、空中间结果均不覆盖已识别内容", arguments: [false, true])
    func emptyResultPreservesWords(isFinal: Bool) throws {
        var session = SpeechRecognitionLifecycle()
        let id = session.begin()
        session.started(id: id)
        _ = session.receive(id: id, text: "买入英伟达五股每股二百美元", isFinal: false, error: nil)
        _ = session.receive(id: id, text: " \n", isFinal: isFinal, error: nil)
        #expect(session.transcript == "买入英伟达五股每股二百美元")
        if !isFinal { session.settle(id: id, emptyMessage: "不应出现", timeout: true) }
        let result = try #require(session.completion)
        #expect(result.failure == nil && !result.text.isEmpty && result.warning != nil)
    }

    @Test("错误先于最终文字到达时，宽限期内继续接收结果")
    func errorBeforeQueuedFinal() throws {
        var session = SpeechRecognitionLifecycle()
        let id = session.begin()
        session.started(id: id)
        _ = session.receive(id: id, text: nil, isFinal: false, error: "服务中断")
        #expect(session.phase == .finishing && session.completion == nil)
        _ = session.receive(id: id, text: "出金五百美元", isFinal: true, error: nil)
        #expect(try #require(session.completion).text == "出金五百美元")
        session.settle(id: id, emptyMessage: "旧定时器不应覆盖成功结果")
        #expect(session.completion?.failure == nil)
    }

    @Test("超时保留中间结果；系统最终修订可比中间结果短")
    func timeoutAndFinalCorrection() throws {
        var session = SpeechRecognitionLifecycle()
        let id = session.begin()
        session.started(id: id)
        _ = session.receive(id: id, text: "入金一千美元", isFinal: false, error: nil)
        session.finish(id: id)
        session.settle(id: id, emptyMessage: "不应出现", timeout: true)
        #expect(session.completion?.text == "入金一千美元" && session.completion?.failure == nil)
        let second = session.begin()
        session.started(id: second)
        _ = session.receive(id: second, text: "买入苹果五十股", isFinal: false, error: nil)
        _ = session.receive(id: second, text: "买入苹果五股", isFinal: true, error: nil)
        #expect(session.completion?.text == "买入苹果五股")
    }

    @Test("快速重录、关闭菜单与权限等待后的旧回调不能污染新一轮")
    func staleCallbacksAreIgnored() {
        var session = SpeechRecognitionLifecycle()
        let old = session.begin()
        session.cancel()
        session.fail(id: old, message: "旧权限失败")
        #expect(session.completion == nil && session.phase == .cancelled)
        let current = session.begin()
        session.started(id: current)
        for _ in 0..<50 {
            _ = session.receive(id: old, text: "入金错误金额", isFinal: true, error: "旧请求结束")
        }
        #expect(session.transcript.isEmpty && session.phase == .recording)
        _ = session.receive(id: current, text: "入金二百元", isFinal: true, error: nil)
        _ = session.receive(id: current, text: "", isFinal: true, error: "迟到的错误")
        #expect(session.completion?.text == "入金二百元" && session.completion?.failure == nil)
    }

    @Test("启动阶段立即返回的终稿不被音频启动完成状态覆盖")
    func finalDuringStartup() {
        var session = SpeechRecognitionLifecycle()
        let id = session.begin()
        _ = session.receive(id: id, text: "转入一百元", isFinal: true, error: nil)
        session.started(id: id)
        #expect(session.phase == .completed && session.completion?.text == "转入一百元")
    }

    @Test("真正空结果须在结算时才报告，区分无音频、静音与识别超时")
    func classifyEmptyAudio() throws {
        let missing = SpeechAudioSnapshot(frames: 0, duration: 0, peak: 0, recentPeak: 0)
        let quiet = SpeechAudioSnapshot(frames: 48000, duration: 1, peak: 0, recentPeak: 0)
        let captured = SpeechAudioSnapshot(frames: 48000, duration: 1, peak: 0.1, recentPeak: 0.1)
        #expect(missing.emptyResultMessage(timedOut: false).contains("没有返回音频"))
        #expect(quiet.emptyResultMessage(timedOut: false).contains("音量很低"))
        #expect(captured.emptyResultMessage(timedOut: true).contains("响应超时"))
        var session = SpeechRecognitionLifecycle()
        let id = session.begin()
        session.started(id: id)
        _ = session.receive(id: id, text: "", isFinal: true, error: nil)
        #expect(session.completion == nil)
        session.settle(id: id, emptyMessage: missing.emptyResultMessage(timedOut: false))
        #expect(try #require(session.completion).failure?.contains("没有返回音频") == true)
    }

    @Test("输入音量监控统计真实 PCM 帧而非仅依赖引擎启动状态")
    func pcmInputMeter() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512))
        buffer.frameLength = 512
        let samples = try #require(buffer.floatChannelData?[0])
        for index in 0..<512 { samples[index] = 0 }
        let monitor = SpeechAudioMonitor()
        monitor.consume(buffer)
        #expect(monitor.snapshot.frames == 512 && monitor.snapshot.peak == 0)
        samples[64] = -0.2
        monitor.consume(buffer)
        #expect(monitor.snapshot.frames == 1024)
        #expect(abs(monitor.snapshot.duration - 1024.0 / 48000) < 0.000001)
        #expect(abs(monitor.snapshot.peak - 0.2) < 0.000001)
    }
}
