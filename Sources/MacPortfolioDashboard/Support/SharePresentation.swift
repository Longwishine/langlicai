import AppKit
import SwiftUI

// Keep the amount at a readable size. Break at grouping separators when a
// signed currency amount is wider than its allotted line, retaining every digit.
enum ShareAmountLayout {
    static func lines(_ text: String, width: CGFloat = 920, fontSize: CGFloat = 64) -> [String] {
        let font = NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .semibold)
        var remaining = text
        var result: [String] = []
        while !remaining.isEmpty {
            if (remaining as NSString).size(withAttributes: [.font: font]).width <= width {
                result.append(remaining); break
            }
            let measured = (remaining as NSString).size(withAttributes: [.font: font]).width
            let targetWidth = min(width, measured / ceil(measured / width) + fontSize * 0.35)
            var end = remaining.startIndex
            var lastComma: String.Index?
            for index in remaining.indices {
                let next = remaining.index(after: index)
                if (String(remaining[..<next]) as NSString).size(withAttributes: [.font: font]).width > targetWidth { break }
                end = next
                if remaining[index] == "," { lastComma = next }
            }
            if let comma = lastComma { end = comma }
            if end == remaining.startIndex { end = remaining.index(after: end) }
            result.append(String(remaining[..<end]))
            remaining = String(remaining[end...])
        }
        return result.isEmpty ? [""] : result
    }
}

extension PortfolioViewModel {
    func portfolioReturnSharePayload(scope: PortfolioReturnShareScope, generatedAt: Date = Date()) -> HoldingProfitSharePayload? {
        let shareScope: PortfolioReturnShareScope = scope == .daily && isWeekendPerpWindow ? .weekend : scope
        guard let title = shareScope.filePrefix else { return nil }
        let amount: Double
        let percent: Double
        let subtitle: String
        if shareScope.usesSessionPerformance {
            let performance = sessionPerformance()
            guard performance.hasData, performance.openingAssets > 0, performance.percent.isFinite else { return nil }
            amount = valueFromBaseCurrency(performance.amount, to: currency)
            percent = performance.percent
            subtitle = todayPnlBasisLabel
        } else {
            let valuation = overviewValuation
            guard let unrealizedPercent = valuation.pnlPercent else { return nil }
            amount = valuation.pnl
            percent = unrealizedPercent
            subtitle = "账户浮动盈亏"
        }
        return HoldingProfitSharePayload(
            symbol: title, name: title,
            unrealizedReturnPct: percent,
            generatedAt: generatedAt, scope: shareScope,
            subtitle: subtitle,
            pnlAmountText: shareCardsShowAmounts
                ? PortfolioStatusBarStyle.signedAmount(amount, currency: currency) : nil
        )
    }
}

// The pool uses the original transparent mark over a white token surface.
struct AntPoolArtwork: View {
    var body: some View {
        ZStack {
            Circle().fill(.white)
            if let image = ResourceImageCache.image(named: "logo-ant", subdirectory: "Logos") {
                Image(nsImage: image).resizable().renderingMode(.template).scaledToFit()
                    .foregroundStyle(.black)
                    .padding(11)
            }
        }
    }
}
