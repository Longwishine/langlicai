import Foundation

struct WatchlistAddedBasis: Codable, Equatable, Sendable {
    let price: Double
    let date: Date
    let isDailyLow: Bool

    init?(price: Double, date: Date, isDailyLow: Bool) {
        guard price.isFinite, price > 0 else { return nil }
        self.price = price
        self.date = date
        self.isDailyLow = isDailyLow
    }

    func returnPercent(currentPrice: Double) -> Double? {
        guard currentPrice.isFinite, currentPrice > 0 else { return nil }
        let percent = (currentPrice / price - 1) * 100
        return percent.isFinite ? percent : nil
    }
}

enum WatchlistHoldingFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case held = "持仓"
    case unheld = "未持仓"

    var id: Self { self }

    func includes(isHeld: Bool) -> Bool {
        self == .all || (self == .held) == isHeld
    }
}

enum WatchlistOrdering {
    static func move(_ symbol: String, to target: String, visible: [String], in all: [String]) -> [String] {
        guard let start = visible.firstIndex(of: symbol), let end = visible.firstIndex(of: target), start != end else { return all }
        let visibleSet = Set(visible)
        let slots = all.indices.filter { visibleSet.contains(all[$0]) }
        guard slots.count == visible.count, visibleSet.count == visible.count else { return all }
        var moved = visible
        let item = moved.remove(at: start)
        moved.insert(item, at: end)
        var result = all
        for (index, item) in zip(slots, moved) { result[index] = item }
        return result
    }
}
