import SwiftUI

struct RealizedSaleDetailsView: View {
    var viewModel: PortfolioViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var selectedSaleID: UUID?
    @State private var selectedGroupID: PortfolioRealizedSaleGroup.Key?
    @State private var detailedGroupID: PortfolioRealizedSaleGroup.Key?
    @State private var mode: Mode

    private enum Mode: Hashable {
        case grouped, individual
    }

    init(viewModel: PortfolioViewModel, prefersGroupedSales: Bool = true) {
        self.viewModel = viewModel
        _mode = State(initialValue: prefersGroupedSales ? .grouped : .individual)
    }

    var body: some View {
        let sales = viewModel.realizedSalesByProfit(viewModel.realizedSaleDetails)
        let groups = viewModel.realizedGroupsByProfit()
        let selectedGroup = groups.first { $0.id == selectedGroupID }
        let detailedGroup = groups.first { $0.id == detailedGroupID }

        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(detailedGroup.map { "\($0.id.symbol) 卖出明细" } ?? "卖出明细")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text("成交原币")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if detailedGroup != nil {
                    Button("返回标的汇总") { detailedGroupID = nil }
                } else {
                    Picker("查看方式", selection: $mode) {
                        Text("按标的").tag(Mode.grouped)
                        Text("逐笔").tag(Mode.individual)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                Button {
                    dismiss()
                } label: {
                    Text("完成")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
            }

            if let detailedGroup {
                individualSales(sales.filter { $0.symbol == detailedGroup.id.symbol && $0.currency == detailedGroup.id.currency })
            } else if mode == .individual {
                individualSales(sales)
            } else {
                groupTable(groups)
                if let group = selectedGroup {
                    HStack {
                        if group.pnl == nil {
                            Text("有卖出成本待核算").foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("查看 \(group.sales.count) 笔卖出") {
                            selectedSaleID = group.sales.first?.id
                            detailedGroupID = group.id
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(minWidth: 900, idealWidth: 930, minHeight: 350, idealHeight: 440)
        .onAppear {
            selectedGroupID = groups.first?.id
            selectedSaleID = sales.first?.id
        }
    }

    @ViewBuilder
    private func individualSales(_ sales: [PortfolioRealizedSale]) -> some View {
        saleTable(sales)
        if let sale = sales.first(where: { $0.id == selectedSaleID }) ?? sales.first {
            settlement(sale)
        }
    }

    private func groupTable(_ groups: [PortfolioRealizedSaleGroup]) -> some View {
        Table(groups, selection: $selectedGroupID) {
            TableColumn("标的") { group in
                Text(group.name == group.id.symbol ? group.id.symbol : "\(group.id.symbol)  \(group.name)")
                    .lineLimit(1)
            }
            .width(min: 108, ideal: 165)
            TableColumn("币种") { group in
                Text(group.id.currency.rawValue).font(.caption.monospaced())
            }
            .width(min: 44, ideal: 54)
            TableColumn("卖出笔数") { group in
                number(group.sales.count.formatted())
            }
            .width(min: 55, ideal: 66)
            TableColumn("合计股数") { group in
                number(group.soldShares.formatted(.number.precision(.fractionLength(0...6))))
            }
            .width(min: 68, ideal: 88)
            TableColumn("卖出金额") { group in
                number(money(group.preciseProceeds, currency: group.id.currency))
            }
            .width(min: 95, ideal: 112)
            TableColumn("对应买入成本") { group in
                number(money(group.preciseReleasedCost, currency: group.id.currency))
            }
            .width(min: 100, ideal: 123)
            TableColumn("已实现盈亏") { group in
                number(
                    money(group.precisePnl, currency: group.id.currency, signed: true),
                    tint: amountTint(group.pnl)
                )
            }
            .width(min: 95, ideal: 120)
        }
        .tableStyle(.inset(alternatesRowBackgrounds: true))
    }

    private func saleTable(_ sales: [PortfolioRealizedSale]) -> some View {
        Table(sales, selection: $selectedSaleID) {
            TableColumn("标的") { sale in
                Text(sale.name == sale.symbol || sale.name.isEmpty ? sale.symbol : "\(sale.symbol)  \(sale.name)")
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .width(min: 98, ideal: 142)
            TableColumn("成交时间") { sale in
                Text(sale.date.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits).hour().minute()))
                    .font(.caption.monospacedDigit())
                    .lineLimit(1)
            }
            .width(min: 102, ideal: 115)
            TableColumn("股数") { sale in
                number(sale.soldShares.formatted(.number.precision(.fractionLength(0...6))))
            }
            .width(min: 45, ideal: 58)
            TableColumn("买入均价") { sale in
                number(unitPrice(sale.preciseAverageBuyPrice, currency: sale.currency))
            }
            .width(min: 86, ideal: 97)
            TableColumn("卖出价") { sale in
                number(unitPrice(sale.preciseSalePrice, currency: sale.currency))
            }
            .width(min: 86, ideal: 97)
            TableColumn("每股差价") { sale in
                number(
                    unitPrice(sale.preciseUnitSpread, currency: sale.currency, signed: true),
                    tint: amountTint(sale.unitSpread)
                )
            }
            .width(min: 87, ideal: 102)
            TableColumn("已实现盈亏") { sale in
                number(
                    money(sale.precisePnl, currency: sale.currency, signed: true),
                    tint: amountTint(sale.pnl)
                )
            }
            .width(min: 95, ideal: 120)
        }
        .tableStyle(.inset(alternatesRowBackgrounds: true))
    }

    private func settlement(_ sale: PortfolioRealizedSale) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(sale.symbol)
                    .font(.subheadline.weight(.semibold))
                Text(sale.currency.rawValue)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }
            .frame(minWidth: 52, alignment: .leading)
            Divider().frame(height: 25)

            settlementMetric("卖出金额", value: money(sale.preciseProceeds, currency: sale.currency))
            Image(systemName: "minus")
                .foregroundStyle(.secondary)
                .accessibilityLabel("减")
            settlementMetric("对应买入成本", value: money(sale.preciseReleasedCost, currency: sale.currency))
            Image(systemName: "equal")
                .foregroundStyle(.secondary)
                .accessibilityLabel("等于")
            settlementMetric(
                "已实现盈亏",
                value: money(sale.precisePnl, currency: sale.currency, signed: true),
                tint: amountTint(sale.pnl)
            )
            RealizedReturnShareButton(snapshot: .settlement(sale, viewModel: viewModel))
        }
        .font(.caption2)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
    }

    private func settlementMetric(_ title: String, value: String, tint: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.68)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func number(_ value: String, tint: Color = .primary) -> some View {
        Text(value)
            .font(.caption.monospacedDigit())
            .foregroundStyle(tint)
            .lineLimit(1)
            .minimumScaleFactor(0.70)
            .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func amountTint(_ value: Double?) -> Color {
        guard let value, value != 0 else { return .secondary }
        return Color(nsColor: PortfolioStatusBarStyle.movementColor(value, scheme: viewModel.marketColorScheme))
    }

    private func money(_ value: Double?, currency: Currency, signed: Bool = false) -> String {
        guard let value else { return "—" }
        if signed, value != 0 {
            return PortfolioStatusBarStyle.signedAmount(value, currency: currency)
        }
        return viewModel.displayNativeAmount(value, currency: currency)
    }

    private func money(_ value: Decimal?, currency: Currency, signed: Bool = false) -> String {
        guard let value else { return "—" }
        return viewModel.displayPreciseNativeAmount(value, currency: currency, signed: signed)
    }

    private func unitPrice(_ value: Double?, currency: Currency, signed: Bool = false) -> String {
        guard let value else { return "—" }
        let sign = value < 0 ? "-" : (signed && value > 0 ? "+" : "")
        let absolute = abs(value).formatted(.number.grouping(.automatic).precision(.fractionLength(2...6)))
        return sign + currency.symbol + absolute
    }

    private func unitPrice(_ value: Decimal?, currency: Currency, signed: Bool = false) -> String {
        guard let value else { return "—" }
        return viewModel.displayPreciseUnitPrice(value, currency: currency, signed: signed)
    }
}
