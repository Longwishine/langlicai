import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("Store persistence ordering")
struct StorePersistenceTests {
    @Test("analysis background saves preserve latest value")
    func analysisBackgroundSavesPreserveLatestValue() async throws {
        let directory = try makeDirectory()
        let store = AnalysisMessageStore(filename: "messages.json", directoryURL: directory)
        let old = message("old")
        let new = message("new")

        store.saveInBackground([old])
        store.saveInBackground([new])
        await AnalysisMessageStore.waitForBackgroundWrites()

        #expect(store.load { [] }.map(\.text) == ["new"])
    }

    @Test("analysis files are isolated and load waits for queued writes")
    func analysisFilesAreIsolatedAndLoadWaitsForQueuedWrites() async throws {
        let directory = try makeDirectory()
        let first = AnalysisMessageStore(filename: "first.json", directoryURL: directory)
        let second = AnalysisMessageStore(filename: "second.json", directoryURL: directory)

        first.saveInBackground([message("first")])
        second.saveInBackground([message("second")])
        #expect(first.load { [] }.map(\.text) == ["first"])
        #expect(second.load { [] }.map(\.text) == ["second"])
        await AnalysisMessageStore.waitForBackgroundWrites()
    }

    @Test("analysis synchronous save follows an earlier background save")
    func analysisSynchronousSaveFollowsEarlierBackgroundSave() async throws {
        let directory = try makeDirectory()
        let store = AnalysisMessageStore(filename: "messages.json", directoryURL: directory)

        store.saveInBackground([message("background")])
        store.save([message("synchronous")])
        await AnalysisMessageStore.waitForBackgroundWrites()

        #expect(store.load { [] }.map(\.text) == ["synchronous"])
    }

    @Test("asset append and checkpoint preserve every sample")
    func assetAppendAndCheckpointPreserveEverySample() async throws {
        let directory = try makeDirectory()
        let store = AssetTrendStore(filename: "trend.json", directoryURL: directory)
        let baseline = sample(0, 1_000)
        let appended = (1...4).map { sample($0, 1_000 + Double($0)) }

        #expect(store.save([baseline]))
        for point in appended { store.appendInBackground(point) }
        #expect(store.save([baseline]))

        let reloaded = AssetTrendStore(filename: "trend.json", directoryURL: directory).load { [] }
        #expect(reloaded == [baseline] + appended)
    }

    @Test("asset concurrent append and checkpoint preserve history")
    func assetConcurrentAppendAndCheckpointPreserveHistory() async throws {
        let directory = try makeDirectory()
        let store = AssetTrendStore(filename: "trend.json", directoryURL: directory)
        let baseline = sample(0, 2_000)
        let appended = (1...8).map { sample($0, 2_000 + Double($0)) }

        #expect(store.save([baseline]))
        await withTaskGroup(of: Void.self) { group in
            for point in appended {
                group.addTask { await store.append(point) }
            }
            for _ in 0..<4 {
                group.addTask {
                    _ = await Task.detached { store.save([baseline]) }.value
                }
            }
        }

        let reloaded = AssetTrendStore(filename: "trend.json", directoryURL: directory).load { [] }
        #expect(reloaded == [baseline] + appended)
    }

    private func message(_ text: String) -> AnalysisMessage {
        AnalysisMessage(role: .user, text: text, time: Date())
    }

    private func sample(_ seconds: Int, _ assets: Double) -> AssetTrendSample {
        AssetTrendSample(timestamp: Date(timeIntervalSince1970: 1_800_000_000 + Double(seconds)), totalAssets: assets)
    }

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("StorePersistenceTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
