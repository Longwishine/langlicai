import AppKit
import AuthenticationServices
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct OneDriveLedgerSheet: View {
    let viewModel: PortfolioViewModel

    @Environment(\.dismiss) private var dismiss
    @State private var client = LedgerOneDriveClient()
    @State private var connected = false
    @State private var busy: String?
    @State private var errorMessage: String?
    @State private var successMessage: String?
    @State private var step = Step.menu
    @State private var password = ""
    @State private var retryPortfolioSnapshot: Data?

    private enum Source: Identifiable {
        case oneDrive(LedgerOneDriveClient.Snapshot)
        case local(URL, Date)

        var id: String {
            switch self {
            case .oneDrive(let item): return item.id
            case .local(let url, _): return url.path
            }
        }

        var name: String {
            switch self {
            case .oneDrive(let item): return item.name
            case .local(let url, _): return url.lastPathComponent
            }
        }

        var label: String {
            let origin = name.hasPrefix("LangLiCai-Mac-") ? "Mac" : name.hasPrefix("LangLiCai-Lite-") ? "Lite" : "本机"
            return name.hasSuffix(".llcloud") ? "旧版加密" : origin
        }

        var date: Date? {
            switch self {
            case .oneDrive(let item): return item.date
            case .local(_, let date): return date
            }
        }
    }

    private struct Review {
        let imported: [PortfolioTransaction]
        let current: [PortfolioTransaction]
        let source: Source
    }

    private struct PortfolioUpload {
        let snapshot: Data
        let transactions: [PortfolioTransaction]?
        let holdingCount: Int
    }

    private enum Step {
        case menu
        case list(title: String, sources: [Source])
        case password(Source)
        case review(Review)
        case publish(PortfolioUpload)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("OneDrive 云备份", systemImage: "icloud")
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Group {
                switch step {
                case .menu:
                    menu
                case .list(let title, let sources):
                    snapshotList(title: title, sources: sources)
                case .password(let source):
                    passwordForm(source: source)
                case .review(let review):
                    restoreReview(review)
                case .publish(let upload):
                    reviewPortfolioUpload(upload)
                }
            }
            .disabled(busy != nil)
            if let busy { ProgressView(busy).controlSize(.small) }
            if let errorMessage {
                Text(errorMessage).font(.callout).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let successMessage {
                Label(successMessage, systemImage: "checkmark.circle").font(.callout).foregroundStyle(.mint)
            }
            HStack {
                if case .menu = step {
                    EmptyView()
                } else {
                    Button("返回") { showMenu() }
                }
                Spacer()
                Button("完成", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .disabled(busy != nil)
        }
        .padding(24)
        .frame(width: 500)
        .interactiveDismissDisabled(busy != nil)
        .task {
            do { connected = try await client.isConnected() }
            catch { errorMessage = error.localizedDescription }
        }
    }

    private var menu: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(connected ? "每次上传保留独立备份。流水由 OneDrive 账户权限保护，文件本身未加密。" : "登录与浪理财 Lite 相同的个人 Microsoft 账户，即可在两端使用同一组备份。")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if connected {
                HStack {
                    Button("备份流水 · \(viewModel.transactions.count) 条", systemImage: "icloud.and.arrow.up") { upload() }
                        .buttonStyle(.borderedProminent)
                        .disabled(viewModel.transactions.isEmpty)
                    Button("从云端恢复", systemImage: "icloud.and.arrow.down") {
                        run("正在读取云备份…") {
                            let sources = try await client.list().map(Source.oneDrive)
                            step = .list(title: "云备份", sources: sources)
                        }
                    }
                }
                HStack {
                    Button("备份流水并同步持仓") { previewPortfolioUpload(withLedger: true) }
                        .disabled(viewModel.transactions.isEmpty)
                    Button("仅同步持仓") { previewPortfolioUpload(withLedger: false) }
                }
                if let snapshot = retryPortfolioSnapshot {
                    Button("重试上次持仓同步") {
                        run("正在同步持仓…") { try await publishPortfolioSnapshot(snapshot) }
                    }
                }
            } else {
                Button("连接 OneDrive") {
                    run("正在连接 OneDrive…") {
                        let authorization = try LedgerOneDriveClient.authorization()
                        let callback = try await OneDriveWebLogin(window: NSApp.keyWindow ?? NSApp.mainWindow).authenticate(authorization.url)
                        try await client.connect(authorization, callback: callback)
                        connected = true
                        successMessage = "OneDrive 已连接。"
                    }
                }
                .buttonStyle(.borderedProminent)
            }
            Divider()
            HStack {
                Button("导出持仓快照…", systemImage: "square.and.arrow.up") { exportPortfolioSnapshot() }
                Button("本机恢复前快照", systemImage: "clock.arrow.circlepath") {
                    clearMessages()
                    do {
                        step = .list(title: "本机恢复前快照", sources: try viewModel.ledgerRecoverySnapshots().map { .local($0.url, $0.date) })
                    } catch { errorMessage = error.localizedDescription }
                }
                Spacer()
                if connected {
                    Button("断开连接") {
                        run("正在断开连接…") {
                            try await client.disconnect()
                            connected = false
                            retryPortfolioSnapshot = nil
                            successMessage = "OneDrive 已断开。"
                        }
                    }
                }
            }
        }
    }

    private func snapshotList(title: String, sources: [Source]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            if sources.isEmpty {
                Text("暂无备份。").foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(sources) { source in
                            Button {
                                clearMessages()
                                if source.name.hasSuffix(".llcloud") { step = .password(source) }
                                else { preview(source) }
                            } label: {
                                HStack {
                                    Text(source.date?.formatted(date: .abbreviated, time: .standard) ?? source.name)
                                        .lineLimit(1)
                                    Spacer()
                                    Text(source.label)
                                        .font(.caption.monospaced()).foregroundStyle(.secondary)
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                                }
                                .padding(9)
                                .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                            .help(source.name)
                        }
                    }
                }
                .frame(height: min(CGFloat(sources.count) * 42, 260))
            }
        }
    }

    private func passwordForm(source: Source) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("此旧版备份需要创建时的密码。").font(.headline)
            SecureField("旧版备份密码", text: $password)
            Button("解密并预览") {
                preview(source, legacyPassword: password)
                password = ""
            }
            .buttonStyle(.borderedProminent)
            .disabled(!(12...256).contains(password.utf16.count))
        }
    }

    private func restoreReview(_ review: Review) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(review.source.label) · \(review.source.date?.formatted(date: .abbreviated, time: .standard) ?? review.source.name)").font(.headline)
            Text("用备份中的 \(review.imported.count) 条流水替换本机 \(review.current.count) 条流水。")
                .foregroundStyle(.orange)
            if !review.current.isEmpty {
                Text("替换前会自动保存本机快照，可随时恢复。")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Button("确认替换") {
                run("正在恢复流水…") {
                    try await viewModel.restoreOneDriveLedger(review.imported, replacing: review.current)
                    step = .menu
                    successMessage = "已恢复 \(review.imported.count) 条流水。"
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .disabled(viewModel.transactions != review.current)
            if viewModel.transactions != review.current {
                Text("本机流水已变化，请返回并重新预览。")
                    .font(.callout).foregroundStyle(.orange)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func preview(_ source: Source, legacyPassword: String? = nil) {
        run("正在校验备份…") {
            let downloaded: Data?
            if case .oneDrive(let item) = source { downloaded = try await client.download(item) }
            else { downloaded = nil }
            let imported = try await Task.detached(priority: .userInitiated) {
                let archive: Data
                if let downloaded { archive = downloaded }
                else if case .local(let url, _) = source {
                    let handle = try FileHandle(forReadingFrom: url)
                    defer { try? handle.close() }
                    archive = try handle.read(upToCount: OneDriveLedgerBackup.maximumArchiveSize + 1) ?? Data()
                } else { throw CancellationError() }
                if let legacyPassword { return try OneDriveLedgerBackup.restore(archive, password: legacyPassword) }
                return try OneDriveLedgerBackup.restore(archive)
            }.value
            _ = try viewModel.ledgerCSVImportPlan(imported, mode: .replace)
            if imported == viewModel.transactions {
                step = .menu
                successMessage = "本机流水与备份一致，无需恢复。"
            } else {
                step = .review(Review(imported: imported, current: viewModel.transactions, source: source))
            }
        }
    }

    private func upload() {
        let transactions = viewModel.transactions
        run("正在上传流水…") {
            let archive = try await Task.detached(priority: .userInitiated) {
                try OneDriveLedgerBackup.make(transactions, forUpload: true)
            }.value
            try await client.upload(archive)
            successMessage = "已备份 \(transactions.count) 条流水。"
        }
    }

    private func previewPortfolioUpload(withLedger: Bool) {
        clearMessages()
        do {
            let snapshot = try viewModel.portfolioAssetSnapshot()
            step = .publish(PortfolioUpload(
                snapshot: snapshot, transactions: withLedger ? viewModel.transactions : nil,
                holdingCount: viewModel.holdings.filter { $0.shares > 0 }.count
            ))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func reviewPortfolioUpload(_ upload: PortfolioUpload) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(upload.transactions == nil ? "同步持仓" : "备份流水并同步持仓").font(.headline)
            Text("将 \(upload.holdingCount) 只证券的数量、分币种现金及可用参考估值发布到当前 OneDrive 应用文件夹。接入方需获得该文件的读取权限。")
            Text("本次会覆盖同名持仓快照。")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let transactions = upload.transactions {
                Text("同时上传 \(transactions.count) 条流水的独立备份。").font(.callout)
            }
            Button("确认发布") {
                run("正在备份与同步…") {
                    if let transactions = upload.transactions {
                        let archive = try await Task.detached(priority: .userInitiated) {
                            try OneDriveLedgerBackup.make(transactions, forUpload: true)
                        }.value
                        try await client.upload(archive)
                    }
                    retryPortfolioSnapshot = upload.snapshot
                    step = .menu
                    do {
                        try await publishPortfolioSnapshot(upload.snapshot)
                        if upload.transactions != nil { successMessage = "流水已备份，持仓已同步。" }
                    } catch {
                        if upload.transactions != nil { successMessage = "流水已备份，可单独重试持仓同步。" }
                        throw error
                    }
                }
            }
            .buttonStyle(.borderedProminent)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func publishPortfolioSnapshot(_ snapshot: Data) async throws {
        try await client.publishPortfolioSnapshot(snapshot)
        retryPortfolioSnapshot = nil
        successMessage = "持仓已同步。"
    }

    private func exportPortfolioSnapshot() {
        clearMessages()
        do {
            let snapshot = try viewModel.portfolioAssetSnapshot()
            let panel = NSSavePanel()
            panel.title = "导出持仓快照"
            panel.message = "快照含证券数量、分币种现金和可用参考估值。"
            panel.nameFieldStringValue = PortfolioAssetSnapshot.filename
            panel.allowedContentTypes = [.json]
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try snapshot.write(to: url, options: .atomic)
            successMessage = "已导出持仓快照。"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func run(_ status: String, action: @escaping @MainActor () async throws -> Void) {
        guard busy == nil else { return }
        clearMessages()
        busy = status
        Task {
            defer { busy = nil }
            do {
                try await action()
            } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
                return
            } catch {
                errorMessage = error.localizedDescription
                if connected, (try? await client.isConnected()) == false {
                    connected = false
                    retryPortfolioSnapshot = nil
                    step = .menu
                }
            }
        }
    }

    private func clearMessages() {
        errorMessage = nil
        successMessage = nil
    }

    private func showMenu() {
        password = ""
        step = .menu
        clearMessages()
    }
}

@MainActor
private final class OneDriveWebLogin: NSObject, ASWebAuthenticationPresentationContextProviding {
    private let window: NSWindow
    private var session: ASWebAuthenticationSession?
    private var continuation: CheckedContinuation<URL, Error>?

    init(window: NSWindow?) throws {
        guard let window else {
            throw LedgerOneDriveClient.Failure(message: "请打开浪理财主窗口后重试。")
        }
        self.window = window
        super.init()
    }

    func authenticate(_ url: URL) async throws -> URL {
        defer { session = nil }
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            let startFailure = LedgerOneDriveClient.Failure(message: "无法打开微软登录，请重试。")
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: LedgerOneDriveClient.callbackScheme) { [weak self] callback, error in
                Task { @MainActor in
                    if let callback { self?.finish(.success(callback)) }
                    else { self?.finish(.failure(error ?? startFailure)) }
                }
            }
            session.presentationContextProvider = self
            self.session = session
            if !session.start() { finish(.failure(startFailure)) }
        }
    }

    private func finish(_ result: Result<URL, Error>) {
        let pending = continuation
        continuation = nil
        session = nil
        pending?.resume(with: result)
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        window
    }
}
