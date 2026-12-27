import SwiftUI

// The manual card and the independent voice menu use the same input form.
struct TransactionInputFields: View {
    @Binding var kind: PortfolioTransactionKind
    @Binding var symbol: String
    @Binding var name: String
    @Binding var shares: String
    @Binding var price: String
    @Binding var amount: String
    @Binding var note: String
    @Binding var currency: Currency
    var focusSymbolOnAppear = false
    @FocusState private var symbolFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("类型", selection: $kind) {
                ForEach(PortfolioTransactionKind.allCases) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented)
            if kind == .buy || kind == .sell {
                HStack {
                    Text("识别币种").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text(TradingMarket.inferred(from: symbol).currency.rawValue)
                        .font(.caption.monospaced().weight(.semibold)).foregroundStyle(.cyan)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(.cyan.opacity(0.14), in: Capsule())
                }
                HStack(spacing: 10) {
                    symbolField
                    field("名称", text: $name, placeholder: "可留空")
                }
                HStack(spacing: 10) {
                    field("股数", text: $shares, placeholder: "0", numeric: true)
                    field("成交价", text: $price, placeholder: "0.00", numeric: true)
                }
                Text(estimatedTotal)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            } else {
                Picker("币种", selection: $currency) {
                    ForEach(Currency.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                field("金额", text: $amount, placeholder: "0.00", numeric: true)
            }
            field("备注", text: $note, placeholder: "选填")
        }
        .onAppear {
            if focusSymbolOnAppear { symbolFocused = true }
        }
        .onChange(of: focusSymbolOnAppear) { _, requested in
            if requested { symbolFocused = true }
        }
    }

    private var estimatedTotal: String {
        let locale = Locale(identifier: "en_US_POSIX")
        guard let quantity = Decimal(string: shares, locale: locale), quantity > 0,
              let unitPrice = Decimal(string: price, locale: locale), unitPrice > 0 else { return "预估成交总额 —" }
        let total = quantity * unitPrice
        guard !total.isNaN else { return "预估成交总额 —" }
        let currency = TradingMarket.inferred(from: symbol).currency.rawValue
        return "预估成交总额 \(currency) \(total.formatted(.number.precision(.fractionLength(2))))"
    }

    private var symbolField: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("代码").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            TextField("SPCX", text: $symbol).textFieldStyle(.plain)
                .focused($symbolFocused)
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .padding(.horizontal, 10).padding(.vertical, 9)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.10), lineWidth: 1))
                .ledgerKeyboard(numeric: false)
        }
    }

    private func field(_ title: String, text: Binding<String>, placeholder: String, numeric: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            TextField(placeholder, text: text).textFieldStyle(.plain)
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .padding(.horizontal, 10).padding(.vertical, 9)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.10), lineWidth: 1))
                .ledgerKeyboard(numeric: numeric)
        }
    }
}

struct VoiceLedgerSheet: View {
    private enum Phase: Equatable { case recording, finalizing, review, failure }
    var viewModel: PortfolioViewModel
    @AppStorage(DashboardAppearanceMode.preferenceKey) private var appearance = DashboardAppearanceMode.system
    @Environment(\.dismiss) private var dismiss
    @State private var recognizer = RecordedSpeechRecognizer()
    @State private var phase: Phase = .recording
    @State private var transcript = ""
    @State private var draft = VoiceLedgerDraft(kind: .buy, currency: .usd, date: Date())
    @State private var error: String?
    @State private var isSubmitting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("语音智能记账", systemImage: "mic.fill").font(.headline).foregroundStyle(.cyan)
                Spacer()
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Divider()
            VStack(alignment: .leading, spacing: 16) {
                switch phase {
                case .recording, .finalizing: recordingPanel
                case .review: reviewPanel
                case .failure: failurePanel
                }
            }
            if phase == .review {
                Divider()
                HStack {
                    Button("重新录音", systemImage: "mic") { Task { await beginRecording() } }
                    Spacer()
                    Button("确认记账") { confirm() }
                        .buttonStyle(.borderedProminent).tint(.cyan)
                        .disabled(validationMessage != nil || isSubmitting)
                }
            }
        }
        .padding(20)
        #if os(macOS)
        .frame(width: menuWidth)
        .fixedSize(horizontal: false, vertical: true)
        #endif
        .preferredColorScheme(appearance.colorScheme)
        .task { await beginRecording() }
        .onChange(of: recognizer.transcript) { _, value in transcript = value }
        .onChange(of: recognizer.isFinishing) { _, finishing in
            if finishing, phase == .recording { phase = .finalizing }
        }
        .onChange(of: recognizer.completion) { _, completion in
            guard let completion else { return }
            if let failure = completion.failure {
                transcript = completion.text
                error = failure
                phase = .failure
            } else {
                prepareReview(text: completion.text, warning: completion.warning)
            }
        }
        .onChange(of: draft.symbol) { _, value in
            guard draft.kind == .buy || draft.kind == .sell else { return }
            let code = TradingMarket.normalizedSymbol(value)
            draft.currency = TradingMarket.inferred(from: code).currency
            draft.name = viewModel.securityProfiles[code]?.name ?? ""
        }
        .onDisappear { recognizer.stop() }
    }

    private var recordingPanel: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                Image(systemName: "waveform").font(.title).foregroundStyle(.cyan)
                VStack(alignment: .leading, spacing: 4) {
                    Text(phase == .finalizing ? (recognizer.isRetrying ? "正在用原录音重试识别…" : "正在本地识别完整录音…") : (recognizer.isRecording ? "正在收音…" : "正在准备麦克风…"))
                        .font(.headline)
                }
            }
            if phase == .recording {
                ProgressView(value: recognizer.inputLevel).tint(.cyan)
                    .accessibilityLabel("麦克风输入音量")
            }
            Text(transcript.isEmpty ? "如「买入英伟达五股，每股二百美元」或「入金人民币一万元」" : transcript)
                .font(.body).lineLimit(6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(12).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityLabel("正在识别的记账内容").accessibilityValue(transcript)
            HStack {
                Spacer()
                if phase == .finalizing { ProgressView().controlSize(.small) }
                Button("结束", systemImage: "stop.fill") {
                    guard recognizer.isRecording else { return }
                    phase = .finalizing
                    recognizer.finishRecording()
                }
                .buttonStyle(.borderedProminent).tint(.red)
                .disabled(!recognizer.isRecording || phase == .finalizing)
                Spacer()
            }
        }
    }

    private var menuWidth: CGFloat {
        switch phase {
        case .recording, .finalizing: return 400
        case .review: return draft.kind == .buy || draft.kind == .sell ? 460 : 380
        case .failure: return 360
        }
    }

    private var reviewPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("核对交易信息").font(.headline)
            ForEach(draft.warnings, id: \.self) { Text($0).font(.caption).foregroundStyle(.orange) }
            TransactionInputFields(kind: $draft.kind, symbol: $draft.symbol, name: $draft.name,
                shares: $draft.shares, price: $draft.price, amount: $draft.amount,
                note: $draft.note, currency: $draft.currency)
            if draft.kind == .buy || draft.kind == .sell {
                Text("成交金额：\(viewModel.displayNativeAmount(number(draft.shares) * number(draft.price), currency: resolvedCurrency))")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Text("记录时间：\(draft.date.formatted(.dateTime.year().month().day().hour().minute()))").font(.caption2).foregroundStyle(.secondary)
            if let message = error ?? validationMessage { Text(message).font(.caption).foregroundStyle(.orange) }
        }
    }

    private var failurePanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(error ?? recognizer.errorMessage ?? "未识别到记账内容，请重新录音。", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange).font(.callout)
            if !transcript.isEmpty {
                TextEditor(text: $transcript).font(.body).frame(height: 100)
                Button("根据文字填写表单") { prepareReview() }
            }
            Button("重新录音", systemImage: "mic.fill") { Task { await beginRecording() } }
                .buttonStyle(.borderedProminent).tint(.cyan)
        }
    }

    private func beginRecording() async {
        guard !recognizer.isStarting, !recognizer.isRecording, !recognizer.isFinishing else { return }
        phase = .recording
        error = nil
        transcript = ""
        isSubmitting = false
        recognizer.contextualStrings = ["买入", "卖出", "入金", "出金", "美元", "人民币", "港币", "每股", "成交价"]
            + viewModel.holdings.flatMap { [$0.code, $0.name] }
        await recognizer.startRecording()
    }

    private func prepareReview(text suppliedText: String? = nil, warning: String? = nil) {
        let text = (suppliedText ?? transcript).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        transcript = text
        do {
            let securities = viewModel.securityProfiles.values.map {
                VoiceLedgerSecurity(symbol: $0.symbol, name: $0.name, aliases: $0.aliases ?? [])
            } + viewModel.holdings.map { VoiceLedgerSecurity(symbol: $0.code, name: $0.name) }
            draft = try VoiceLedgerParser.parse(text, securities: securities, defaultCurrency: viewModel.currency)
            if let warning { draft.warnings.append(warning) }
            error = nil
            phase = .review
        } catch { self.error = error.localizedDescription; phase = .failure }
        recognizer.stop()
    }

    private var resolvedCurrency: Currency {
        draft.kind == .buy || draft.kind == .sell ? TradingMarket.inferred(from: draft.symbol).currency : draft.currency
    }

    private var validationMessage: String? {
        let amount: Double
        switch draft.kind {
        case .deposit, .withdrawal:
            amount = number(draft.amount)
            guard amount > 0 else { return "请填写有效且大于 0 的金额。" }
        case .buy, .sell:
            guard !draft.symbol.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "请填写证券代码。" }
            let shares = number(draft.shares), price = number(draft.price)
            guard shares > 0, price > 0 else { return "请填写有效且大于 0 的股数和每股成交价。" }
            amount = shares * price
            if draft.kind == .sell {
                let held = viewModel.holdings.first { $0.code == TradingMarket.normalizedSymbol(draft.symbol) }?.shares ?? 0
                if shares > held + 0.000001 { return "卖出股数超过当前持仓（\(held.formatted()) 股）。" }
            }
        }
        guard amount.isFinite, amount > 0 else { return "成交金额无效，请检查输入。" }
        return nil
    }

    private func number(_ text: String) -> Double {
        guard let value = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)), value.isFinite else { return 0 }
        return value
    }

    private func confirm() {
        guard phase == .review, validationMessage == nil, !isSubmitting else { return }
        isSubmitting = true
        let saved = viewModel.addTransaction(kind: draft.kind, symbol: draft.symbol, name: draft.name,
            shares: number(draft.shares), price: number(draft.price), amount: number(draft.amount),
            note: draft.note, currency: resolvedCurrency, date: draft.date,
            preciseValues: PortfolioTransaction.CSVDecimals(
                shares: draft.shares.trimmingCharacters(in: .whitespacesAndNewlines),
                price: draft.price.trimmingCharacters(in: .whitespacesAndNewlines),
                amount: draft.amount.trimmingCharacters(in: .whitespacesAndNewlines)
            ))
        if saved { recognizer.stop(); dismiss() }
        else { error = viewModel.transactionErrorMessage ?? "记账失败，草稿已保留。"; isSubmitting = false }
    }
}

private extension View {
    @ViewBuilder func ledgerKeyboard(numeric: Bool) -> some View {
        #if os(iOS)
        self.keyboardType(numeric ? .decimalPad : .default).textInputAutocapitalization(.never).autocorrectionDisabled()
        #else
        self
        #endif
    }
}
