import SwiftUI

enum MarketSessionIconKind: Equatable {
    case overnight
    case premarket
    case postmarket
    case weekend
    case regular
}

struct MarketSessionPresentation: Equatable {
    let title: String
    let icon: MarketSessionIconKind

    static func current(market: TradingMarket, phase: MarketTradingPhase, at date: Date) -> Self {
        let realWeekend = market == .us && phase == .closed && isRealUSWeekend(date)
        let title = realWeekend ? "周末" : phase.title
        let icon: MarketSessionIconKind
        switch phase {
        case .overnight: icon = .overnight
        case .premarket: icon = .premarket
        case .postmarket: icon = .postmarket
        case .regular, .middayBreak: icon = .regular
        case .closed: icon = .weekend
        }
        return Self(title: title, icon: icon)
    }

    static func forQuote(
        market: TradingMarket,
        phase: QuoteChangeMeasurementPhase,
        isWeekendReference: Bool,
        at date: Date
    ) -> Self? {
        guard market == .us else { return nil }
        switch phase {
        case .overnight: return Self(title: "夜盘", icon: .overnight)
        case .premarket: return Self(title: "盘前", icon: .premarket)
        case .postmarket: return Self(title: "盘后", icon: .postmarket)
        case .weekendPerp:
            return Self(title: isRealUSWeekend(date) ? "周末" : "休市", icon: .weekend)
        case .weekendReference:
            return Self(title: "盘后", icon: .postmarket)
        case .regular, .manual, .unknown:
            guard isWeekendReference else { return nil }
            return Self(title: "盘后", icon: .postmarket)
        }
    }

    private static func isRealUSWeekend(_ date: Date) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = USMarketCalendar.timeZone
        let weekday = calendar.component(.weekday, from: date)
        if weekday == 1 || weekday == 7 { return true }
        return weekday == 6 && calendar.component(.hour, from: date) >= 20
    }
}

struct MarketSessionGlyph: View {
    let kind: MarketSessionIconKind
    var size: CGFloat = 18
    @Environment(\.colorScheme) private var colorScheme

    static func regularExchangeRoofPath() -> Path {
        var roof = Path()
        roof.move(to: CGPoint(x: 3, y: 10.5))
        roof.addLine(to: CGPoint(x: 12, y: 4))
        roof.addLine(to: CGPoint(x: 21, y: 10.5))
        roof.closeSubpath()
        return roof
    }

    private var primary: Color {
        let palette = DashboardPalette(colorScheme: colorScheme)
        return kind == .regular ? palette.ink : palette.extendedSession
    }

    private var secondary: Color {
        if kind == .weekend { return primary.opacity(0.62) }
        return colorScheme == .dark
            ? Color(red: 0.82, green: 0.89, blue: 1.0)
            : Color(red: 0.36, green: 0.52, blue: 0.88)
    }

    var body: some View {
        Canvas { context, _ in
            var drawing = context
            drawing.scaleBy(x: size / 24, y: size / 24)
            let stroke = StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)
            switch kind {
            case .overnight:
                let outer = Path(ellipseIn: CGRect(x: 4, y: 5, width: 15.2, height: 15.2))
                let cutout = Path(ellipseIn: CGRect(x: 9.4, y: 3, width: 12.4, height: 12.4))
                let moon = outer.subtracting(cutout)
                drawing.fill(moon, with: .color(primary))
                let star = Path(ellipseIn: CGRect(x: 16.55, y: 5.15, width: 2.7, height: 2.7))
                drawing.fill(star, with: .color(secondary))

            case .premarket, .postmarket:
                var horizon = Path()
                horizon.move(to: CGPoint(x: 3.6, y: 17.2))
                horizon.addLine(to: CGPoint(x: 20.4, y: 17.2))
                drawing.stroke(horizon, with: .color(primary), style: stroke)
                var sun = Path()
                sun.addArc(center: CGPoint(x: 12, y: 17.2), radius: 4.8,
                           startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
                drawing.stroke(sun, with: .color(primary), style: stroke)
                var arrow = Path()
                if kind == .premarket {
                    arrow.move(to: CGPoint(x: 12, y: 10.6))
                    arrow.addLine(to: CGPoint(x: 12, y: 4.6))
                    arrow.move(to: CGPoint(x: 9.3, y: 7.3))
                    arrow.addLine(to: CGPoint(x: 12, y: 4.6))
                    arrow.addLine(to: CGPoint(x: 14.7, y: 7.3))
                } else {
                    arrow.move(to: CGPoint(x: 12, y: 4.6))
                    arrow.addLine(to: CGPoint(x: 12, y: 10.6))
                    arrow.move(to: CGPoint(x: 9.3, y: 7.9))
                    arrow.addLine(to: CGPoint(x: 12, y: 10.6))
                    arrow.addLine(to: CGPoint(x: 14.7, y: 7.9))
                }
                drawing.stroke(arrow, with: .color(secondary), style: stroke)

            case .weekend:
                for (x, y, width, height, opacity) in [
                    (3.6, 15.4, 3.8, 4.0, 0.62),
                    (9.2, 10.3, 4.2, 4.6, 0.78),
                    (14.7, 4.7, 5.2, 5.6, 1.0)
                ] {
                    var z = Path()
                    z.move(to: CGPoint(x: x, y: y))
                    z.addLine(to: CGPoint(x: x + width, y: y))
                    z.addLine(to: CGPoint(x: x, y: y + height))
                    z.addLine(to: CGPoint(x: x + width, y: y + height))
                    drawing.stroke(z, with: .color(primary.opacity(opacity)), style: stroke)
                }

            case .regular:
                var exchange = Path()
                drawing.stroke(Self.regularExchangeRoofPath(), with: .color(primary), style: stroke)
                exchange.move(to: CGPoint(x: 6, y: 10.5))
                exchange.addLine(to: CGPoint(x: 6, y: 17.5))
                exchange.move(to: CGPoint(x: 12, y: 10.5))
                exchange.addLine(to: CGPoint(x: 12, y: 17.5))
                exchange.move(to: CGPoint(x: 18, y: 10.5))
                exchange.addLine(to: CGPoint(x: 18, y: 17.5))
                exchange.move(to: CGPoint(x: 3.5, y: 17.5))
                exchange.addLine(to: CGPoint(x: 20.5, y: 17.5))
                exchange.move(to: CGPoint(x: 2.5, y: 20.5))
                exchange.addLine(to: CGPoint(x: 21.5, y: 20.5))
                drawing.stroke(exchange, with: .color(primary), style: stroke)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
