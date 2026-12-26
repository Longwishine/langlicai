import AppKit
import Foundation
import SwiftUI
import UpdateCore

@MainActor
final class AppUpdateService: ObservableObject {
    static let shared = AppUpdateService()
    @Published private(set) var status = "尚未检查更新"
    @Published private(set) var busy = false
    @Published private(set) var available: UpdateRelease?
    private var verifiedManifest: Data?
    private var verifiedSignature: Data?

    private var currentBuild: Int {
        if let raw = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
           let build = Int(raw) { return build }
        return 0
    }

    private func fetch(_ url: URL, limit: Int) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("LangLiCai-macOS", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              data.count <= limit else { throw URLError(.badServerResponse) }
        return data
    }

    func check(automatic: Bool = false) async {
        guard !busy else { return }
        if automatic, let date = UserDefaults.standard.object(forKey: "lastMacUpdateCheck") as? Date,
           Date().timeIntervalSince(date) < 6 * 3600 { return }
        busy = true
        status = "正在检查更新…"
        defer { busy = false }
        do {
            let data = try await fetch(URL(string: "https://api.github.com/repos/Longwishine/langlicai/releases?per_page=100")!, limit: 2_000_000)
            struct Release: Decodable {
                let tag_name: String
                let draft: Bool
                let prerelease: Bool
            }
            let releases = try JSONDecoder().decode([Release].self, from: data)
            guard let latest = releases.first(where: { !$0.draft && !$0.prerelease && $0.tag_name.hasPrefix("mac-v") }) else {
                status = "暂无正式版本"
                return
            }
            guard latest.tag_name.range(of: #"^mac-v[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil else {
                throw UpdateFailure.invalidManifest
            }
            let base = "https://github.com/Longwishine/langlicai/releases/download/" + latest.tag_name + "/"
            async let manifest = fetch(URL(string: base + "manifest.json")!, limit: 16_384)
            async let signature = fetch(URL(string: base + "manifest.sig")!, limit: 64)
            let (m, s) = try await (manifest, signature)
            let release = try UpdateRelease.verify(manifest: m, signature: s)
            guard release.tag == latest.tag_name else { throw UpdateFailure.wrongRelease }
            UserDefaults.standard.set(Date(), forKey: "lastMacUpdateCheck")
            guard release.build > currentBuild else {
                available = nil
                status = "已是最新版本"
                return
            }
            let minimum = release.minimumOS.split(separator: ".").compactMap { Int($0) }
            let os = ProcessInfo.processInfo.operatingSystemVersion
            guard minimum.count == 2, os.majorVersion > minimum[0] ||
                    (os.majorVersion == minimum[0] && os.minorVersion >= minimum[1]) else {
                status = "此版本需要 macOS \(release.minimumOS) 或更新版本"
                return
            }
            verifiedManifest = m
            verifiedSignature = s
            available = release
            status = "发现版本 \(release.version)"
        } catch {
            available = nil
            status = "检查失败：\(error.localizedDescription)"
        }
    }

    func checkAndPresent(automatic: Bool = false) async {
        let previousCheck = UserDefaults.standard.object(forKey: "lastMacUpdateCheck") as? Date
        await check(automatic: automatic)
        if automatic, previousCheck == UserDefaults.standard.object(forKey: "lastMacUpdateCheck") as? Date { return }
        let alert = NSAlert()
        if let release = available {
            alert.messageText = "浪理财 \(release.version) 已发布"
            alert.informativeText = "更新会下载并验证安装包，随后退出并重新打开应用。"
            alert.addButton(withTitle: "更新并重启")
            alert.addButton(withTitle: "稍后")
            if alert.runModal() == .alertFirstButtonReturn { await install() }
        } else if !automatic {
            alert.messageText = status
            alert.addButton(withTitle: "好")
            alert.runModal()
        }
    }

    func install() async {
        guard !busy, let release = available, let manifest = verifiedManifest,
              let signature = verifiedSignature else { return }
        let target = Bundle.main.bundleURL
        guard target.pathExtension == "app",
              FileManager.default.isWritableFile(atPath: target.deletingLastPathComponent().path) else {
            status = "应用目录不可写，请将应用移至可写目录后重试"
            return
        }
        busy = true
        status = "正在下载更新…"
        defer { busy = false }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("langlicai-update-" + UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            let (download, response) = try await URLSession.shared.download(from: release.archiveURL)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw URLError(.badServerResponse) }
            let archive = work.appendingPathComponent(release.archiveName)
            try FileManager.default.moveItem(at: download, to: archive)
            status = "正在验证更新…"
            try release.verifyArchive(at: archive)
            try manifest.write(to: work.appendingPathComponent("manifest.json"), options: .atomic)
            try signature.write(to: work.appendingPathComponent("manifest.sig"), options: .atomic)
            guard let helper = Bundle.main.url(forAuxiliaryExecutable: "MacUpdateInstaller") else {
                throw UpdateFailure.installFailed
            }
            let process = Process()
            process.executableURL = helper
            process.arguments = [work.path, String(ProcessInfo.processInfo.processIdentifier), target.path]
            let log = work.appendingPathComponent("install.log")
            FileManager.default.createFile(atPath: log.path, contents: nil)
            let output = try FileHandle(forWritingTo: log)
            process.standardOutput = output
            process.standardError = output
            try process.run()
            status = "正在重启…"
            NSApp.terminate(nil)
        } catch {
            status = "更新失败：\(error.localizedDescription)"
            try? FileManager.default.removeItem(at: work)
        }
    }
}

struct UpdateSettingsView: View {
    @ObservedObject var updater = AppUpdateService.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("软件更新").font(.headline)
            Text(updater.status).foregroundStyle(.secondary)
            HStack {
                Button("检查更新") { Task { await updater.check() } }.disabled(updater.busy)
                if updater.available != nil {
                    Button("更新并重启") { Task { await updater.install() } }.disabled(updater.busy)
                }
            }
        }
    }
}
