 #if os(macOS)
import AppKit
#endif
import SwiftUI
import UniformTypeIdentifiers

private struct LedgerCSVFile: Identifiable {
    let id = UUID()
    let name: String
    let transactions: [PortfolioTransaction]
}

struct LedgerTransferCard: View {
    var viewModel: PortfolioViewModel
    @State private var incoming: LedgerCSVFile?
    @State private var notice: String?
    @State private var backupURL: URL?
    #if os(macOS)
    @State private var showingOneDrive = false
    #endif
    #if os(iOS)
    @State private var showingImporter = false
    @State private var showingExporter = false
    @State private var exportDocument: LedgerCSVDocument?
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label {
                Text("流水迁移与备份").font(.headline)
            } icon: {
                Image(systemName: "arrow.left.arrow.right.square").foregroundStyle(.cyan)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { transferButtons; Spacer(); recordCount }
                VStack(alignment: .leading, spacing: 10) { transferButtons; recordCount }
            }
            if let backupURL {
                #if os(macOS)
                Button("查看导入前备份", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([backupURL])
                }
                .font(.caption)
                #else
                ShareLink("保存导入前备份", item: backupURL).font(.caption)
                #endif
            }
        }
        .padding(16)
        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.08)))
        .sheet(item: $incoming) { file in
            LedgerCSVImportSheet(viewModel: viewModel, file: file) { message, backup in
                notice = message
                backupURL = backup
            }
        }
        #if os(macOS)
        .sheet(isPresented: $showingOneDrive) { OneDriveLedgerSheet(viewModel: viewModel) }
        #endif
        .alert("流水文件", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("好", role: .cancel) { notice = nil }
        } message: { Text(notice ?? "") }
        #if os(iOS)
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.commaSeparatedText]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let transactions = try PortfolioLedgerCSV.decode(Data(contentsOf: url))
                incoming = LedgerCSVFile(name: url.lastPathComponent, transactions: transactions)
            } catch { notice = "导入失败：\(error.localizedDescription)\n当前账本未改动。" }
        }
        .fileExporter(isPresented: $showingExporter, document: exportDocument,
                      contentType: .commaSeparatedText, defaultFilename: "浪理财-全量流水") { result in
            switch result {
            case .success: notice = "全量流水 CSV 已保存，可在另一台设备的浪理财中导入。"
            case .failure(let error): notice = "导出失败：\(error.localizedDescription)"
            }
        }
        #endif
    }

    private var transferButtons: some View {
        HStack(spacing: 12) {
                Button("导入 CSV", systemImage: "square.and.arrow.down") { chooseImport() }
                Button("导出全量 CSV", systemImage: "square.and.arrow.up") { exportCSV() }
                    .disabled(viewModel.transactions.isEmpty)
                #if os(macOS)
                Button("OneDrive", systemImage: "icloud") { showingOneDrive = true }
                #endif
        }
    }

    private var recordCount: some View {
        Text("共 \(viewModel.transactions.count) 条")
            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
    }

    private func exportCSV() {
        #if os(macOS)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "浪理财-全量流水-\(Date().formatted(.iso8601.year().month().day().dateSeparator(.omitted))).csv"
        panel.title = "导出全量流水"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try PortfolioLedgerCSV.encode(viewModel.transactions).write(to: url, options: .atomic)
            notice = "已导出全部 \(viewModel.transactions.count) 条流水（含已作废记录）。\n\(url.path)"
        } catch { notice = "导出失败：\(error.localizedDescription)" }
        #else
        exportDocument = LedgerCSVDocument(data: PortfolioLedgerCSV.encode(viewModel.transactions))
        showingExporter = true
        #endif
    }

    private func chooseImport() {
        #if os(macOS)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.title = "选择另一台设备导出的浪理财流水 CSV"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let transactions = try PortfolioLedgerCSV.decode(Data(contentsOf: url))
            incoming = LedgerCSVFile(name: url.lastPathComponent, transactions: transactions)
        } catch { notice = "导入失败：\(error.localizedDescription)\n当前账本未改动。" }
        #else
        showingImporter = true
        #endif
    }
}

private struct LedgerCSVImportSheet: View {
    var viewModel: PortfolioViewModel
    let file: LedgerCSVFile
    let onComplete: (String, URL?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var mode: LedgerCSVImportMode = .merge
    @State private var error: String?

    private var preview: Result<LedgerCSVImportPlan, Error> {
        Result { try viewModel.ledgerCSVImportPlan(file.transactions, mode: mode) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("导入流水").font(.title2.weight(.semibold))
            Text(file.name).font(.callout).textSelection(.enabled)
            Text("文件含 \(file.transactions.count) 条记录，其中 \(file.transactions.filter(\.isVoided).count) 条已作废。")
                .font(.caption).foregroundStyle(.secondary)
            Picker("导入方式", selection: $mode) {
                ForEach(LedgerCSVImportMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Text(mode == .merge
                 ? "追加新流水，自动跳过重复记录。"
                 : "替换当前 \(viewModel.transactions.count) 条流水，重新计算现金和持仓。")
                .font(.callout).foregroundStyle(mode == .replace ? .orange : .secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("导入前自动备份。")
                .font(.caption).foregroundStyle(.secondary)
            switch preview {
            case .success(let plan):
                Label(mode == .merge ? "新增 \(plan.addedCount) 条 · 跳过重复 \(plan.skippedCount) 条" : "恢复 \(plan.transactions.count) 条完整记录", systemImage: "checkmark.circle")
                    .foregroundStyle(.mint)
            case .failure(let failure):
                Text(failure.localizedDescription).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let error { Text(error).font(.caption).foregroundStyle(.orange) }
            HStack {
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(mode == .replace ? "确认完整恢复" : "确认导入") { confirmImport() }
                    .buttonStyle(.borderedProminent)
                    .disabled((try? preview.get()) == nil)
            }
        }
        .padding(24)
        #if os(macOS)
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
        #endif
        .onChange(of: mode) { _, _ in error = nil }
    }

    private func confirmImport() {
        do {
            let result = try viewModel.importLedgerCSV(file.transactions, mode: mode)
            dismiss()
            onComplete("\(mode.title)完成：\(result.plan.addedCount) 条，跳过重复 \(result.plan.skippedCount) 条。" + (result.backupURL == nil ? "当前记录已是最新。" : "\n导入前的账本已自动备份。"), result.backupURL)
        } catch { self.error = error.localizedDescription }
    }
}

#if os(iOS)
private struct LedgerCSVDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
#endif
