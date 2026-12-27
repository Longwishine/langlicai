import AppKit
import SwiftUI

struct HoldingsCollageLayout {
    static let canvasWidth: CGFloat = 1080
    static let maximumHeight: CGFloat = 2400
    let count: Int
    let width: CGFloat
    let height: CGFloat
    let scale: CGFloat
    let pixelWidth: Int
    let pixelHeight: Int

    @MainActor init(cards: [HoldingProfitSharePayload]) throws {
        guard !cards.isEmpty else { throw HoldingsCollageError.empty }
        guard cards.allSatisfy({ $0.unrealizedReturnPct.isFinite || $0.unavailableReason != nil }) else {
            throw HoldingsCollageError.invalidCard
        }
        count = cards.count
        width = Self.canvasWidth
        let ledgerHeight: CGFloat
        if count <= 6 {
            ledgerHeight = CGFloat(count) * 118 + 56
        } else if count <= 14 {
            ledgerHeight = CGFloat((count + 1) / 2) * 112 + 56
        } else {
            ledgerHeight = 4 * 112 + 154
        }
        height = min(Self.maximumHeight, max(1600, 1014 + ledgerHeight))
        scale = min(2, sqrt(16_000_000 / (Self.canvasWidth * height)), 16_000 / height)
        pixelWidth = Int(floor(Self.canvasWidth * scale))
        pixelHeight = Int(floor(height * scale))
    }
}

struct PortfolioCompositionShareCard: View {
    let payload: HoldingsProfitCollagePayload
    let layout: HoldingsCollageLayout

    private var dark: Bool { payload.prefersDarkAppearance }
    private var ink: Color { dark ? Color(red: 0.95, green: 0.95, blue: 0.93) : Color(red: 0.10, green: 0.09, blue: 0.08) }
    private var muted: Color { dark ? Color(red: 0.65, green: 0.65, blue: 0.68) : Color(red: 0.42, green: 0.40, blue: 0.37) }
    private var warm: Color { dark ? Color(red: 0.92, green: 0.72, blue: 0.55) : Color(red: 0.55, green: 0.38, blue: 0.22) }
    private var cardFill: Color { dark ? Color(red: 0.105, green: 0.115, blue: 0.13) : Color.white.opacity(0.76) }
    private var gain: Color { dark ? Color(red: 0.54, green: 0.84, blue: 0.71) : Color(red: 0.07, green: 0.54, blue: 0.31) }
    private var loss: Color { dark ? Color(red: 1.0, green: 0.58, blue: 0.54) : Color(red: 0.80, green: 0.23, blue: 0.21) }

    private var weightedCards: [HoldingProfitSharePayload] {
        payload.cards.filter { card in
            guard card.unavailableReason == nil, let weight = card.marketValueWeight else { return false }
            return weight.isFinite && weight > 0
        }.sorted { ($0.marketValueWeight ?? 0) > ($1.marketValueWeight ?? 0) }
    }

    private var orderedCards: [HoldingProfitSharePayload] {
        let weightedSymbols = Set(weightedCards.map(\.symbol))
        return weightedCards + payload.cards.filter { !weightedSymbols.contains($0.symbol) }
    }

    private var stageCards: [HoldingProfitSharePayload] { Array(weightedCards.prefix(5)) }
    private var overflowCount: Int { max(0, weightedCards.count - stageCards.count) }
    private var gridCards: [HoldingProfitSharePayload] { Array(orderedCards.prefix(min(8, orderedCards.count))) }
    private var missingCount: Int { payload.summary?.missingCount ?? payload.cards.filter { $0.unavailableReason != nil }.count }
    private var isSingleColumnLedger: Bool { payload.cards.count <= 6 }
    private var isGridLedger: Bool { payload.cards.count > 6 && payload.cards.count <= 14 }
    private var longTailCards: [HoldingProfitSharePayload] { orderedCards.dropFirst(8).map { $0 } }

    private var generatedAtText: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy/MM/dd HH:mm"
        return formatter.string(from: payload.generatedAt)
    }

    var body: some View {
        ZStack {
            if dark {
                Color(red: 0.05, green: 0.055, blue: 0.063)
            } else {
                LinearGradient(colors: [Color(red: 0.985, green: 0.976, blue: 0.955), Color(red: 0.955, green: 0.938, blue: 0.910), Color(red: 0.925, green: 0.905, blue: 0.872)], startPoint: .top, endPoint: .bottom)
            }
            Circle().fill(warm.opacity(dark ? 0.10 : 0.17)).frame(width: 980, height: 980).blur(radius: 110).offset(y: -80)
            VStack(spacing: 0) {
                masthead.frame(width: 936, height: 58)
                Rectangle().fill(warm.opacity(dark ? 0.22 : 0.30)).frame(width: 936, height: 1.5).padding(.top, 28)
                summary.frame(width: 936, height: 226).padding(.top, 20)
                orbitStage.frame(width: 1080, height: 430)
                distribution.frame(width: 936, height: 78)
                ledger.frame(width: 936, height: ledgerHeight)
                Spacer(minLength: 14)
                footer.frame(width: 936, height: 72)
            }
            .padding(.top, 58)
            .padding(.bottom, 28)
            .frame(width: 1080, height: layout.height, alignment: .top)
        }
        .foregroundStyle(ink)
        .frame(width: 1080, height: layout.height)
        .clipped()
        .environment(\.colorScheme, dark ? .dark : .light)
    }

    private var ledgerHeight: CGFloat {
        if isSingleColumnLedger { return CGFloat(payload.cards.count) * 118 + 56 }
        if isGridLedger { return CGFloat((payload.cards.count + 1) / 2) * 112 + 56 }
        return 4 * 112 + 154
    }

    private var masthead: some View {
        HStack(spacing: 14) {
            if let logo = HoldingShareBrandArtwork.image {
                Image(decorative: logo, scale: 1).resizable().scaledToFit().frame(width: 58, height: 58).clipShape(RoundedRectangle(cornerRadius: 15))
            }
            Text("浪理财").font(.system(size: 30, weight: .semibold))
            Spacer()
            Text(generatedAtText).font(.system(size: 26, weight: .medium, design: .monospaced)).foregroundStyle(muted)
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                Text(payload.scope == .weekend ? "周末变动率" : (payload.scope == .daily ? "今日盘中未实现收益率" : "持仓组合未实现收益率"))
                    .font(.system(size: 29, weight: .semibold)).foregroundStyle(warm).lineLimit(1).minimumScaleFactor(0.65)
                Spacer(minLength: 12)
                HStack(spacing: 7) {
                    Circle().fill(gain).frame(width: 8, height: 8)
                    Text("\(payload.summary?.profitableCount ?? 0) 盈")
                    Circle().fill(loss).frame(width: 8, height: 8)
                    Text("\(payload.summary?.losingCount ?? 0) 亏")
                    Text("\(payload.cards.count) 只").foregroundStyle(muted)
                }
                    .font(.system(size: 20, weight: .semibold))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(ink.opacity(dark ? 0.10 : 0.07), in: Capsule())
                    .lineLimit(1).minimumScaleFactor(0.60)
            }
            Text(payload.summary?.returnPct.map(PortfolioStatusBarStyle.signedPercent) ?? "—")
                .font(.system(size: 112, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(payload.summary?.returnPct.map { $0 < 0 ? loss : gain } ?? muted)
                .lineLimit(1).minimumScaleFactor(0.28).frame(height: 126, alignment: .leading)
            if let amount = payload.summary?.amountText {
                Text(amount).font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.40).frame(height: 44, alignment: .leading)
            } else if missingCount > 0 {
                Text("部分持仓等待行情 · \(missingCount) 只未计入收益")
                    .font(.system(size: 19, weight: .medium)).foregroundStyle(muted).lineLimit(1).minimumScaleFactor(0.65).frame(height: 30, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var orbitStage: some View {
        GeometryReader { geometry in
            let placements = stagePlacements(width: geometry.size.width)
            ZStack {
                Ellipse().fill(RadialGradient(colors: [warm.opacity(dark ? 0.14 : 0.18), .clear], center: .center, startRadius: 10, endRadius: 460))
                    .frame(width: 960, height: 340).position(x: geometry.size.width / 2, y: 225)
                Ellipse().stroke(warm.opacity(dark ? 0.30 : 0.38), style: StrokeStyle(lineWidth: 2.5, dash: [10, 8]))
                    .frame(width: 880, height: 208).rotationEffect(.degrees(-4)).position(x: geometry.size.width / 2, y: 228)
                ForEach(placements) { placement in
                    VStack(spacing: 8) {
                        CompositionShareCoin(symbol: placement.card.symbol, size: placement.size,
                                             tilt: [-4, -9, 8, -14, 13][placement.index])
                        Text(PortfolioStatusBarStyle.signedPercent(placement.card.unrealizedReturnPct))
                            .font(.system(size: placement.index == 0 ? 22 : 19, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(placement.card.unrealizedReturnPct < 0 ? loss : gain)
                            .padding(.horizontal, 13).padding(.vertical, 6)
                            .background((placement.card.unrealizedReturnPct < 0 ? loss : gain).opacity(dark ? 0.18 : 0.12), in: Capsule())
                    }
                    .position(x: placement.x, y: placement.y + placement.size / 2 + 25)
                }
                if overflowCount > 0, let overflow = overflowPlacement(width: geometry.size.width, placements: placements) {
                    ZStack {
                        Circle().fill(ink.opacity(dark ? 0.12 : 0.08)).overlay(Circle().stroke(warm.opacity(0.55), lineWidth: 2))
                        Text("+\(overflowCount)").font(.system(size: 23, weight: .semibold, design: .rounded)).foregroundStyle(muted)
                    }
                    .frame(width: overflow.size, height: overflow.size)
                    .position(x: overflow.x, y: overflow.y)
                }
                if stageCards.isEmpty {
                    Text("行情可用后显示持仓占比舞台").font(.system(size: 22, weight: .medium)).foregroundStyle(muted)
                        .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
                }
            }
        }
    }

    private struct Placement: Identifiable {
        var id: String { card.symbol }
        let card: HoldingProfitSharePayload
        let index: Int
        let x: CGFloat
        let y: CGFloat
        let size: CGFloat
    }

    private struct OverflowPlacement { let x: CGFloat; let y: CGFloat; let size: CGFloat }

    private func stagePlacements(width: CGFloat) -> [Placement] {
        guard !stageCards.isEmpty else { return [] }
        let maximumWeight = max(stageCards.first?.marketValueWeight ?? 0, 0.000_001)
        let sizes: [CGFloat] = stageCards.map { card in
            CGFloat(124 + 126 * pow(max(0, (card.marketValueWeight ?? 0) / maximumWeight), 0.75))
        }
        var xs = Array(repeating: width / 2, count: sizes.count)
        let radii = sizes.map { $0 / 2 }
        let overlap: CGFloat = 0.88
        if sizes.count > 1 { xs[1] = width / 2 - (radii[0] + radii[1]) * overlap }
        if sizes.count > 2 { xs[2] = width / 2 + (radii[0] + radii[2]) * overlap }
        if sizes.count > 3 { xs[3] = xs[1] - (radii[1] + radii[3]) * overlap }
        if sizes.count > 4 { xs[4] = xs[2] + (radii[2] + radii[4]) * overlap }
        let overflowSize: CGFloat = overflowCount > 0 ? min(sizes.last ?? 124, 136) : 0
        let overflowX = overflowCount > 0 ? xs.last! + (radii.last! + overflowSize / 2) * overlap : width / 2
        let left = xs.indices.map { xs[$0] - radii[$0] }.min() ?? width / 2
        let right = xs.indices.map { xs[$0] + radii[$0] }.max().map { overflowCount > 0 ? max($0, overflowX + overflowSize / 2) : $0 } ?? width / 2
        let low = min(left, overflowCount > 0 ? overflowX - overflowSize / 2 : left)
        let span = max(right - low, 1)
        let fitScale = min(1, (width - 112) / span)
        let groupCenter = (left + right) / 2
        let shift = width / 2 - groupCenter
        // y is the top of the coin. Keep the largest medallion and its return
        // badge inside the 430 point stage.
        let ys: [CGFloat] = [58, 74, 72, 52, 50]
        return stageCards.indices.map { index in
            Placement(card: stageCards[index], index: index,
                      x: width / 2 + (xs[index] + shift - width / 2) * fitScale,
                      y: ys[index], size: sizes[index] * fitScale)
        }
    }

    private func overflowPlacement(width: CGFloat, placements: [Placement]) -> OverflowPlacement? {
        guard overflowCount > 0, let last = placements.last else { return nil }
        let size = min(last.size, 136)
        let x = min(width - 62, last.x + last.size * 0.68)
        return OverflowPlacement(x: x, y: last.y + last.size / 2, size: size)
    }

    private var distribution: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("仓位分布").font(.system(size: 22, weight: .semibold)).foregroundStyle(muted)
                Spacer()
                Text(missingCount > 0 ? "\(missingCount) 只未计入" : "按持仓市值")
                    .font(.system(size: 20)).foregroundStyle(muted.opacity(0.75))
            }
            GeometryReader { geometry in
                Canvas { context, size in
                    let weighted = payload.cards.compactMap { card -> (String, Double)? in
                        guard let weight = card.marketValueWeight, weight.isFinite, weight > 0 else { return nil }
                        return (card.symbol, weight)
                    }
                    let total = weighted.reduce(0) { $0 + $1.1 }
                    guard total > 0 else {
                        var empty = Path()
                        empty.move(to: CGPoint(x: 2, y: size.height / 2))
                        empty.addLine(to: CGPoint(x: size.width - 2, y: size.height / 2))
                        context.stroke(empty, with: .color(muted.opacity(0.60)),
                                       style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [7, 6]))
                        return
                    }
                    var segments: [(String?, Double)]
                    if payload.cards.count > 14 {
                        let top = weightedCards.prefix(8).compactMap { card -> (String?, Double)? in
                            guard let weight = card.marketValueWeight else { return nil }
                            return (card.symbol, weight)
                        }
                        let tailWeight = weightedCards.dropFirst(8).compactMap(\.marketValueWeight).reduce(0, +)
                        segments = top
                        if tailWeight > 0 { segments.append((nil, tailWeight)) }
                    } else {
                        segments = weighted.map { (Optional($0.0), $0.1) }
                    }
                    let waitWidth = missingCount > 0 ? max(36, size.width * 0.06) : 0
                    let gaps = CGFloat(max(0, segments.count - 1)) * 5 + (missingCount > 0 ? 5 : 0)
                    let available = max(0, size.width - gaps - waitWidth)
                    var x: CGFloat = 0
                    for (symbol, weight) in segments {
                        let width = available * weight / total
                        let color: Color
                        let opacity: Double
                        if let symbol, let card = payload.cards.first(where: { $0.symbol == symbol }) {
                            color = card.unrealizedReturnPct < 0 ? loss : gain
                            if card.unrealizedReturnPct < 0 {
                                opacity = 1
                            } else {
                                let rank = weightedCards.firstIndex(where: { $0.symbol == symbol }) ?? 4
                                opacity = [1.0, 0.82, 0.66, 0.52, 0.45][min(rank, 4)]
                            }
                        } else {
                            color = muted
                            opacity = 0.70
                        }
                        context.fill(Path(roundedRect: CGRect(x: x, y: 0, width: width, height: size.height), cornerRadius: 7), with: .color(color.opacity(opacity)))
                        x += width + 5
                    }
                    if missingCount > 0 {
                        var hatch = Path()
                        hatch.move(to: CGPoint(x: size.width - waitWidth, y: size.height / 2))
                        hatch.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                        context.stroke(hatch, with: .color(muted.opacity(0.75)),
                                       style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [7, 6]))
                    }
                }
            }
            .frame(height: 14)
        }
    }

    private var ledger: some View {
        VStack(spacing: 0) {
            if isSingleColumnLedger {
                VStack(spacing: 0) {
                    ForEach(orderedCards.indices, id: \.self) { index in
                        let card = orderedCards[index]
                        singleRow(card).frame(height: 118)
                        if index < orderedCards.count - 1 { Rectangle().fill(warm.opacity(dark ? 0.14 : 0.20)).frame(height: 1).padding(.leading, 70) }
                    }
                }
            } else if isGridLedger {
                ForEach(0..<((orderedCards.count + 1) / 2), id: \.self) { row in
                    HStack(spacing: 12) {
                        compactCell(orderedCards[row * 2]).frame(width: 448, height: 112)
                        if row * 2 + 1 < orderedCards.count {
                            compactCell(orderedCards[row * 2 + 1]).frame(width: 448, height: 112)
                        } else { Color.clear.frame(width: 448, height: 112) }
                    }
                }
            } else {
                ForEach(0..<4, id: \.self) { row in
                    HStack(spacing: 12) {
                        compactCell(gridCards[row * 2]).frame(width: 448, height: 112)
                        compactCell(gridCards[row * 2 + 1]).frame(width: 448, height: 112)
                    }
                }
                longTailSummary.frame(height: 126)
            }
        }
        .padding(14)
        .background(cardFill, in: RoundedRectangle(cornerRadius: 28))
        .overlay(RoundedRectangle(cornerRadius: 28).stroke(warm.opacity(dark ? 0.16 : 0.24), lineWidth: 1.3))
    }

    private func singleRow(_ card: HoldingProfitSharePayload) -> some View {
        HStack(spacing: 12) {
            CompositionShareCoin(symbol: card.symbol, size: 54)
            VStack(alignment: .leading, spacing: 5) {
                Text(card.name).font(.system(size: 24, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.58)
                Text("\(card.symbol) · \(card.scope.usesSessionPerformance ? "参考价" : "成本") \(card.costText ?? "—") · 现价 \(card.currentPriceText ?? "—")")
                    .font(.system(size: 16, weight: .medium, design: .monospaced)).foregroundStyle(muted).lineLimit(1).minimumScaleFactor(0.48)
            }
            Spacer(minLength: 8)
            weightColumn(card, width: 112)
            if let amount = card.pnlAmountText {
                Text(card.unavailableReason == nil ? amount : "—")
                    .font(.system(size: 19, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(card.unavailableReason == nil ? ink : muted).lineLimit(1).minimumScaleFactor(0.46).frame(width: 170, alignment: .trailing)
            }
            percentBadge(card, width: 145)
        }
        .padding(.horizontal, 8)
    }

    private func compactCell(_ card: HoldingProfitSharePayload) -> some View {
        HStack(spacing: 9) {
            CompositionShareCoin(symbol: card.symbol, size: 48)
            VStack(alignment: .leading, spacing: 4) {
                Text(card.symbol).font(.system(size: 19, weight: .bold, design: .rounded)).lineLimit(1)
                Text(card.name).font(.system(size: 16)).foregroundStyle(muted).lineLimit(1).minimumScaleFactor(0.6)
                if let amount = card.pnlAmountText {
                    Text(card.unavailableReason == nil ? amount : "—").font(.system(size: 15, weight: .medium, design: .monospaced)).foregroundStyle(muted).lineLimit(1).minimumScaleFactor(0.45)
                }
            }
            Spacer(minLength: 2)
            VStack(alignment: .trailing, spacing: 5) {
                Text(card.marketValueWeight.map(weightText) ?? "—").font(.system(size: 16, weight: .semibold, design: .monospaced))
                    .foregroundStyle(muted)
                percentBadge(card, width: 122)
            }
        }
        .padding(.horizontal, 5)
    }

    private func weightColumn(_ card: HoldingProfitSharePayload, width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(card.marketValueWeight.map(weightText) ?? "—").font(.system(size: 18, weight: .semibold, design: .monospaced)).foregroundStyle(ink)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(muted.opacity(0.16))
                    Capsule().fill(ink.opacity(0.70)).frame(width: geometry.size.width * CGFloat(min(1, max(0, (card.marketValueWeight ?? 0) / (payload.cards.compactMap(\.marketValueWeight).max() ?? 100)))))
                }
            }.frame(height: 7)
        }.frame(width: width, alignment: .leading)
    }

    private func percentBadge(_ card: HoldingProfitSharePayload, width: CGFloat) -> some View {
        let color = card.unavailableReason == nil ? (card.unrealizedReturnPct < 0 ? loss : gain) : warm
        return Text(card.unavailableReason == nil ? PortfolioStatusBarStyle.signedPercent(card.unrealizedReturnPct) : "等待行情")
            .font(.system(size: 20, weight: .semibold, design: .rounded).monospacedDigit())
            .foregroundStyle(color)
            .lineLimit(1).minimumScaleFactor(0.52)
            .frame(width: width, height: 43)
            .background(color.opacity(dark ? 0.18 : 0.12), in: Capsule())
    }

    private func weightText(_ value: Double) -> String {
        "\(value.formatted(.number.precision(.fractionLength(2))))%"
    }

    private var longTailSummary: some View {
        let weight = longTailCards.compactMap(\.marketValueWeight).reduce(0, +)
        let valid = longTailCards.filter { $0.unavailableReason == nil && $0.marketValueWeight != nil }
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("其余 \(longTailCards.count) 只 · 合计占比 \(weightText(weight))")
                    .font(.system(size: 18, weight: .semibold)).foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.62)
                Text("盈 \(valid.filter { $0.unrealizedReturnPct > 0 }.count) · 亏 \(valid.filter { $0.unrealizedReturnPct < 0 }.count) · 待行情 \(longTailCards.filter { $0.unavailableReason != nil }.count)")
                    .font(.system(size: 15, weight: .medium)).foregroundStyle(muted).lineLimit(1)
            }
            Spacer(minLength: 6)
            Text("\(valid.count) 只纳入收益").font(.system(size: 17, weight: .medium)).foregroundStyle(muted).lineLimit(1)
        }
        .padding(.horizontal, 14)
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Rectangle().fill(warm.opacity(dark ? 0.22 : 0.30)).frame(height: 1.5)
            HStack {
                Text("浪理财 · 个人投资组合看板").font(.system(size: 21, weight: .medium)).foregroundStyle(muted)
                Spacer()
                Text("行情数据仅供参考").font(.system(size: 21)).foregroundStyle(muted)
            }.frame(height: 68)
        }
    }
}

private struct CompositionShareCoin: View {
    let symbol: String
    let size: CGFloat
    var tilt: Double = -22

    var body: some View {
        ZStack {
            Ellipse().fill(Color.black.opacity(0.18)).frame(width: size * 1.04, height: size * 0.28)
                .blur(radius: max(3, size * 0.045)).offset(y: size * 0.16)
            Circle().fill(LinearGradient(colors: [Color(red: 0.50, green: 0.42, blue: 0.34), Color(red: 0.88, green: 0.80, blue: 0.70), Color(red: 0.48, green: 0.39, blue: 0.31)], startPoint: .leading, endPoint: .trailing))
                .offset(y: size * 0.035)
            Circle().fill(AngularGradient(colors: [Color(red: 0.70, green: 0.60, blue: 0.49), Color(red: 0.94, green: 0.87, blue: 0.78), Color(red: 0.60, green: 0.49, blue: 0.38), Color(red: 0.92, green: 0.84, blue: 0.74), Color(red: 0.70, green: 0.60, blue: 0.49)], center: .center))
            Circle().stroke(Color(red: 0.36, green: 0.29, blue: 0.22).opacity(0.32), lineWidth: max(1, size * 0.012)).padding(size * 0.022)
            Circle().fill(RadialGradient(colors: [.white, Color(red: 0.95, green: 0.93, blue: 0.89)], center: .topLeading, startRadius: 1, endRadius: size * 0.8)).padding(size * 0.075)
            if let artwork = HoldingShareLogoLibrary.artwork(for: symbol) {
                Image(nsImage: artwork.image).resizable().interpolation(.high).scaledToFit().padding(size * 0.17).clipShape(Circle())
            } else {
                HoldingShareFallbackLogo(symbol: symbol, showsOrnaments: false).scaleEffect(0.35).frame(width: size * 0.70, height: size * 0.70).clipShape(Circle())
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().stroke(Color.white.opacity(0.65), lineWidth: max(1, size * 0.008)))
        .shadow(color: .black.opacity(0.18), radius: max(3, size * 0.045), x: 0, y: max(2, size * 0.025))
        .scaleEffect(x: 1, y: 0.88)
        .rotationEffect(.degrees(tilt))
    }
}
