import AppKit
import Charts
import Foundation
import Observation
import SwiftUI

struct PortfolioStatusBarSnapshot: Equatable {
    let amountInBaseCurrency: Double
    let percent: Double
    let hasData: Bool
}

struct PortfolioContributionSlice: Identifiable, Equatable {
    let id: String
    let amount: Double
}

struct PortfolioContributionBreakdown {
    let gains: [PortfolioContributionSlice]
    let losses: [PortfolioContributionSlice]
    let unchangedCount: Int
    let missingCount: Int
    let dispersion: Double

    var gainTotal: Double { gains.reduce(0) { $0 + $1.amount } }
    var lossTotal: Double { losses.reduce(0) { $0 + $1.amount } }
}

extension PortfolioViewModel {
    var statusBarHoldingsByContribution: [Holding] {
        sortedContributionRows(sessionPerformance()).compactMap(\.holding)
    }

    func sortedContributionRows(_ performance: PortfolioSessionPerformance) -> [PortfolioSessionContribution] {
        performance.rows.sorted { lhs, rhs in
            func group(_ value: Double?) -> Int {
                guard let value else { return 3 }
                return value > 0 ? 0 : (value < 0 ? 1 : 2)
            }
            let leftGroup = group(lhs.amount)
            let rightGroup = group(rhs.amount)
            if leftGroup != rightGroup { return leftGroup < rightGroup }
            if let left = lhs.amount, let right = rhs.amount, left != right {
                return leftGroup == 1 ? left < right : left > right
            }
            return lhs.code < rhs.code
        }
    }

    func statusBarContributionBreakdown(_ performance: PortfolioSessionPerformance? = nil) -> PortfolioContributionBreakdown {
        var gains: [PortfolioContributionSlice] = []
        var losses: [PortfolioContributionSlice] = []
        var unchangedCount = 0
        var missingCount = 0
        var samples: [WeatherWeightedSample] = []
        let isWeekend = isWeekendPerpWindow
        for row in (performance ?? sessionPerformance()).rows {
            guard let contribution = row.amount else {
                missingCount += 1
                continue
            }
            if let holding = row.holding {
                let changePct: Double?
                if isWeekend {
                    let quote = displayQuote(for: row.code)
                    changePct = QuoteChangeMeasurementResolver.weekendChangePct(
                        for: quote, isReference: isWeekendReferenceQuote(quote, for: row.code)
                    )
                } else {
                    changePct = holding.priceChangePct
                }
                if let changePct {
                    samples.append(WeatherWeightedSample(
                        changePct: changePct,
                        weight: valueInBaseCurrency(holding.marketValue, currency: holding.currency)
                    ))
                }
            }
            let slice = PortfolioContributionSlice(id: row.code, amount: abs(contribution))
            if contribution > 0 { gains.append(slice) }
            else if contribution < 0 { losses.append(slice) }
            else { unchangedCount += 1 }
        }
        return PortfolioContributionBreakdown(
            gains: gains.sorted { $0.amount == $1.amount ? $0.id < $1.id : $0.amount > $1.amount },
            losses: losses.sorted { $0.amount == $1.amount ? $0.id < $1.id : $0.amount > $1.amount },
            unchangedCount: unchangedCount,
            missingCount: missingCount,
            dispersion: MarketWeatherScoring.holdings(samples: samples).dispersion
        )
    }

    func statusBarPerformance() -> PortfolioStatusBarSnapshot {
        let performance = sessionPerformance()
        return PortfolioStatusBarSnapshot(
            amountInBaseCurrency: performance.amount,
            percent: performance.percent,
            hasData: performance.hasData
        )
    }
}

enum PortfolioStatusBarStyle {
    static func signedAmount(_ value: Double, currency: Currency) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        formatter.usesGroupingSeparator = true
        let absolute = formatter.string(from: NSNumber(value: abs(value))) ?? String(format: "%.2f", abs(value))
        return "\(value < 0 ? "-" : "+")\(currency.symbol)\(absolute)"
    }

    static func summaryValue(amount: Double, percent: Double, currency: Currency, compact: Bool) -> String {
        signedAmount(amount, currency: currency) + (compact ? "" : " (\(signedPercent(percent)))")
    }

    static func signedPercent(_ value: Double) -> String {
        "\(value < 0 ? "−" : (value > 0 ? "+" : ""))\(String(format: "%.2f", abs(value)))%"
    }

    static func movementColor(_ value: Double, scheme: MarketColorScheme) -> NSColor {
        if value > 0 { return scheme == .american ? .systemGreen : .systemRed }
        if value < 0 { return scheme == .american ? .systemRed : .systemGreen }
        return .white
    }
}

// Measure the currently displayed attributed title in AppKit points. Rounding
// up to one point covers fractional glyph bounds without retaining old widths.
enum PortfolioStatusBarLayout {
    static func stableWidth(current: CGFloat?, required: CGFloat, compact: Bool) -> CGFloat {
        ceil(max(0, required)) + 10
    }

    static func shouldClosePopover(anchorDisplayID: UInt32?, activeDisplayIDs: Set<UInt32>) -> Bool {
        guard let anchorDisplayID else { return false }
        return !activeDisplayIDs.contains(anchorDisplayID)
    }
}

@MainActor
final class PortfolioStatusBarController: NSObject {
    static let shared = PortfolioStatusBarController()

    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private weak var viewModel: PortfolioViewModel?
    private var observationID = UUID()
    private var lastTitle: NSAttributedString?
    private var lastCompactMode: Bool?
    private var stableLength: CGFloat?
    private var screenObserver: NSObjectProtocol?
    private var anchorDisplayID: UInt32?

    func start(viewModel: PortfolioViewModel) {
        // SwiftUI onAppear may run again when switching windows/Spaces. Reuse
        // both the observation and presentation instead of closing a live panel.
        if self.viewModel === viewModel, statusItem != nil, popover != nil { return }
        self.viewModel = viewModel
        observationID = UUID()

        if statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: PortfolioStatusBarLayout.stableWidth(current: nil, required: 0, compact: viewModel.statusBarCompactMode))
            item.autosaveName = "LangLiCaiDailyReturn"
            item.isVisible = true
            item.button?.target = self
            item.button?.action = #selector(togglePopover(_:))
            statusItem = item
        }

        if let controller = popover?.contentViewController as? NSHostingController<PortfolioStatusBarPopover> {
            controller.rootView = PortfolioStatusBarPopover(viewModel: viewModel)
        } else {
            let panel = NSPopover()
            panel.behavior = .transient
            panel.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            panel.appearance = NSAppearance(named: .darkAqua)
            panel.contentViewController = NSHostingController(rootView: PortfolioStatusBarPopover(viewModel: viewModel))
            popover = panel
        }
        if screenObserver == nil {
            screenObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in self?.screenConfigurationChanged() }
            }
        }
        observePerformance(id: observationID)
    }

    func stop() {
        observationID = UUID()
        popover?.close()
        popover = nil
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        anchorDisplayID = nil
        lastTitle = nil
        stableLength = nil
        lastCompactMode = nil
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
        viewModel = nil
    }

    private func observePerformance(id: UUID) {
        guard id == observationID, viewModel != nil else { return }
        withObservationTracking {
            refresh()
        } onChange: { [weak self] in
            // Observation fires before the model mutation; update on the next
            // main-actor turn so switching sessions uses the committed values.
            Task { @MainActor [weak self] in
                self?.observePerformance(id: id)
            }
        }
    }

    @objc private func togglePopover(_ sender: Any?) {
        guard let popover, let button = (sender as? NSStatusBarButton) ?? statusItem?.button else { return }
        // Native AppKit open/close animation keeps the clicked screen anchor;
        // no window re-parenting or app activation is needed. Respect Reduce Motion.
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if popover.isShown {
            popover.performClose(sender)
        } else {
            // Anchor to the clicked status-button window. Activating the main
            // application here can switch Spaces/displays and dismiss/reopen
            // the transient popover; it is not needed for a menu-bar panel.
            anchorDisplayID = (button.window?.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }

    private func refresh() {
        guard let viewModel, let button = statusItem?.button else { return }
        let snapshot = viewModel.statusBarPerformance()
        let compact = viewModel.statusBarCompactMode
        let isWeekend = viewModel.isWeekendPerpWindow
        let titlePrefix = isWeekend ? "周末变动 " : (compact ? "收益 " : "今日收益：")
        let labelAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let tooltip = "浪理财｜\(viewModel.todayPnlTitle) · \(viewModel.todayPnlBasisLabel)（\(viewModel.currency.rawValue)）\n点击查看持仓收益贡献"
        if button.toolTip != tooltip { button.toolTip = tooltip }
        button.setAccessibilityLabel(isWeekend ? "浪理财周末变动" : "浪理财今日收益")
        guard snapshot.hasData else {
            applyTitle(NSAttributedString(string: titlePrefix + "等待行情", attributes: labelAttributes), compact: compact)
            return
        }

        let amount = viewModel.valueFromBaseCurrency(snapshot.amountInBaseCurrency, to: viewModel.currency)
        let title = NSMutableAttributedString(string: titlePrefix, attributes: labelAttributes)
        title.append(NSAttributedString(
            string: PortfolioStatusBarStyle.summaryValue(amount: amount, percent: snapshot.percent, currency: viewModel.currency, compact: compact),
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
                .foregroundColor: PortfolioStatusBarStyle.movementColor(amount, scheme: viewModel.marketColorScheme)
            ]
        ))
        applyTitle(title, compact: compact)
    }

    private func applyTitle(_ title: NSAttributedString, compact: Bool) {
        guard let button = statusItem?.button else { return }
        if lastCompactMode != compact { stableLength = nil; lastCompactMode = compact }
        let length = PortfolioStatusBarLayout.stableWidth(current: stableLength, required: title.size().width, compact: compact)
        if stableLength != length { statusItem?.length = length; stableLength = length }
        if lastTitle?.isEqual(to: title) != true {
            button.attributedTitle = title
            lastTitle = title
        }
    }

    private func screenConfigurationChanged() {
        let displays = Set(NSScreen.screens.compactMap {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
        })
        if popover?.isShown == true,
           PortfolioStatusBarLayout.shouldClosePopover(anchorDisplayID: anchorDisplayID, activeDisplayIDs: displays) {
            popover?.performClose(nil)
            anchorDisplayID = nil
        }
        // AppKit owns mirrored status items and backing-scale changes. Do not
        // re-show, re-parent or reposition windows on every screen notification.
    }
}

private struct PortfolioStatusBarPopover: View {
    var viewModel: PortfolioViewModel

    var body: some View {
        let performance = viewModel.sessionPerformance()
        let breakdown = viewModel.statusBarContributionBreakdown(performance)
        let rows = viewModel.sortedContributionRows(performance)
        let amount = viewModel.valueFromBaseCurrency(performance.amount, to: viewModel.currency)
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Label(viewModel.todayPnlTitle, systemImage: "chart.line.uptrend.xyaxis")
                    .font(.headline)
                Spacer()
                PortfolioMinibarShareButton(viewModel: viewModel)
                Button {
                    switch viewModel.currency {
                    case .usd: viewModel.currency = .cny
                    case .cny: viewModel.currency = .hkd
                    case .hkd: viewModel.currency = .usd
                    }
                } label: {
                    Text(viewModel.currency.rawValue)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(.primary.opacity(0.08), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("点击切换显示币种（USD → CNY → HKD）")
                .accessibilityLabel("切换显示币种")
                .accessibilityValue(viewModel.currency.rawValue)
            }
            HStack {
                Text("状态栏显示").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Picker("状态栏显示方式", selection: Binding(
                    get: { viewModel.statusBarCompactMode },
                    set: { viewModel.statusBarCompactMode = $0 }
                )) {
                    Text("宽松").tag(false)
                    Text("紧凑").tag(true)
                }
                .pickerStyle(.segmented)
                .controlSize(.small)
                .labelsHidden()
                .frame(width: 146)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(performance.hasData ? PortfolioStatusBarStyle.summaryValue(amount: amount, percent: performance.percent, currency: viewModel.currency, compact: viewModel.statusBarCompactMode) : "等待行情")
                    .font(.system(size: 28, weight: .semibold, design: .rounded).monospacedDigit())
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(performance.hasData ? color(for: amount) : .white)
                Text(viewModel.todayPnlBasisLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Divider()
            if performance.hasData {
                HStack(alignment: .top, spacing: 12) {
                    PortfolioContributionDonut(title: "盈利贡献", slices: breakdown.gains, isLoss: false, viewModel: viewModel)
                    PortfolioContributionDonut(title: "亏损贡献", slices: breakdown.losses, isLoss: true, viewModel: viewModel)
                }
                Divider()
            }
            HStack {
                Text("\(rows.count) 个标的")
                Spacer()
                Text("收益贡献（\(viewModel.currency.rawValue)）")
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)

            if rows.isEmpty {
                Text("暂无收益明细")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 90)
            } else {
                PortfolioContributionScrollView(contentHeight: CGFloat(rows.count) * 58 - 1) {
                    VStack(spacing: 0) {
                        ForEach(rows) { row in
                            contributionRow(row)
                            if row.id != rows.last?.id { Divider() }
                        }
                    }
                    .padding(.trailing, 8)
                }
                .frame(height: min(CGFloat(rows.count) * 58, 210))
            }
        }
        .padding(16)
        .frame(width: 350)
        .preferredColorScheme(.dark)
    }

    private func contributionRow(_ row: PortfolioSessionContribution) -> some View {
        let details = viewModel.minibarContributionRow(row)
        let movement = details.changeValue
        let amount = details.contributionValue
        let quote = viewModel.displayQuote(for: row.code)
        let measurement = QuoteChangeMeasurementResolver.resolve(
            quote: quote,
            market: row.holding?.market ?? TradingMarket.inferred(from: row.code),
            isWeekendReference: viewModel.isWeekendReferenceQuote(quote, for: row.code)
        )
        let changeTitle = viewModel.isWeekendPerpWindow ? "周末涨跌幅" : "单日涨跌幅"
        let priceText = details.priceText
        let changeText = details.changeText
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Circle().fill(portfolioContributionColor(row.code)).frame(width: 5, height: 5)
                    Text(row.code).font(.system(.subheadline, design: .rounded).weight(.semibold))
                        .fixedSize()
                    Text(row.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Text(details.positionText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 4) {
                Text(priceText)
                    .font(.system(.subheadline, design: .monospaced).weight(.medium))
                    .accessibilityLabel("最新价")
                    .accessibilityValue(priceText)
                Text(changeText)
                    .font(.system(.caption, design: .monospaced).weight(.medium))
                    .foregroundStyle(movement.map { color(for: $0) } ?? .secondary)
                    .accessibilityLabel(changeTitle)
                    .accessibilityValue(changeText)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(width: 82, alignment: .trailing)
            .help(row.holding.map { "最新价（\($0.currency.rawValue)） · \(changeTitle)\n\(measurement.detail)" } ?? "已清仓")
            Text(details.contributionText)
                .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                .foregroundStyle(amount.map { color(for: $0) } ?? .secondary)
                .fixedSize()
        }
        .frame(height: 57)
        .help(row.amount == nil ? "等待有效行情" : measurement.detail)
    }

    private func color(for value: Double) -> Color {
        Color(nsColor: PortfolioStatusBarStyle.movementColor(value, scheme: viewModel.marketColorScheme))
    }
}

func portfolioContributionColor(_ symbol: String) -> Color {
    let components = portfolioSymbolColorComponents(for: symbol)
    return Color(hue: components.hue, saturation: components.saturation, brightness: components.brightness)
}

private struct PortfolioContributionDonut: View {
    let title: String
    let slices: [PortfolioContributionSlice]
    let isLoss: Bool
    var viewModel: PortfolioViewModel
    @State private var selectedAngle: Double?

    private var total: Double { slices.reduce(0) { $0 + $1.amount } }
    private var selectedSlice: PortfolioContributionSlice? {
        guard let selectedAngle, selectedAngle >= 0, selectedAngle < total else { return slices.first }
        var cumulative = 0.0
        return slices.first { slice in
            cumulative += slice.amount
            return selectedAngle < cumulative
        }
    }

    var body: some View {
        let displayTotal = viewModel.valueFromBaseCurrency(isLoss ? -total : total, to: viewModel.currency)
        VStack(spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(PortfolioStatusBarStyle.signedAmount(displayTotal, currency: viewModel.currency))
                .font(.system(size: 20, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(Color(nsColor: PortfolioStatusBarStyle.movementColor(displayTotal, scheme: viewModel.marketColorScheme)))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            ZStack {
                if slices.isEmpty {
                    Circle().stroke(.white.opacity(0.08), lineWidth: 16).padding(9)
                } else {
                    Chart(slices) { slice in
                        SectorMark(angle: .value("贡献", slice.amount), innerRadius: .ratio(0.65), angularInset: 1.5)
                            .foregroundStyle(portfolioContributionColor(slice.id))
                            .opacity(selectedAngle == nil || selectedSlice?.id == slice.id ? 1 : 0.4)
                            .accessibilityLabel(slice.id)
                            .accessibilityValue("\(slice.amount / total * 100, specifier: "%.1f")%")
                    }
                    .chartLegend(.hidden)
                    .chartAngleSelection(value: $selectedAngle)
                }
                VStack(spacing: 1) {
                    Text("\(slices.count)").font(.title3.monospacedDigit().weight(.semibold))
                    Text("个标的").font(.system(size: 9)).foregroundStyle(.secondary)
                }
                .allowsHitTesting(false)
            }
            .frame(height: 104)
            if let selectedSlice {
                HStack(spacing: 4) {
                    Circle().fill(portfolioContributionColor(selectedSlice.id)).frame(width: 5, height: 5)
                    Text("\(selectedSlice.id) · \(selectedSlice.amount / total * 100, specifier: "%.1f")%")
                        .font(.system(size: 10).monospacedDigit())
                        .lineLimit(1)
                }
            } else {
                Text(isLoss ? "暂无亏损" : "暂无盈利").font(.system(size: 10)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .help("各扇区表示标的在本组\(isLoss ? "亏损绝对额" : "盈利总额")中的贡献占比，点选查看标的及百分比。")
    }
}

