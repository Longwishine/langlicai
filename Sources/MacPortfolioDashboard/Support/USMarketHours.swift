import Foundation

enum USMarketHours {
    enum Session {
        case regular
        case premarket
        case postmarket
        case overnight
        case closed

        var tradingViewSession: TradingViewQuoteService.ExtendedSession {
            switch self {
            case .premarket:
                return .premarket
            case .postmarket:
                return .postmarket
            case .overnight:
                return .overnight
            case .closed:
                return .delayed
            case .regular:
                return .delayed
            }
        }
    }

    static func session(at date: Date = Date()) -> Session {
        if USMarketCalendar.overnightInterval(containing: date) != nil {
            return .overnight
        }
        guard USMarketCalendar.isTradingDay(date) else {
            return .closed
        }

        let minutes = USMarketCalendar.minutesSinceStartOfDay(date)
        let regularClose = USMarketCalendar.regularCloseMinutes(on: date)
        let postmarketClose = USMarketCalendar.postmarketCloseMinutes(on: date)

        switch minutes {
        case (4 * 60)..<(9 * 60 + 30):
            return .premarket
        case (9 * 60 + 30)..<regularClose:
            return .regular
        case regularClose..<postmarketClose:
            return .postmarket
        default:
            return .closed
        }
    }

    static var isRegularTradingSession: Bool {
        session() == .regular
    }
}
