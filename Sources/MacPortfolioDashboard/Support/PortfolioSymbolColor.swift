import Foundation

struct PortfolioSymbolColorComponents: Hashable {
    let hue: Double
    let saturation: Double
    let brightness: Double
}

private struct PortfolioPaletteAnchor {
    let hue: Double
    let saturation: Double
    let brightness: Double
}

/// A restrained categorical palette for the dashboard's dark canvas. The anchors keep
/// chroma and luminance within a narrow band so every security feels related to the same
/// visual system instead of being sampled from the full, highly saturated color wheel.
private let portfolioPalette: [PortfolioPaletteAnchor] = [
    .init(hue: 0.575, saturation: 0.54, brightness: 0.88), // mineral blue
    .init(hue: 0.505, saturation: 0.48, brightness: 0.82), // quiet teal
    .init(hue: 0.650, saturation: 0.46, brightness: 0.89), // soft indigo
    .init(hue: 0.735, saturation: 0.42, brightness: 0.87), // muted violet
    .init(hue: 0.385, saturation: 0.46, brightness: 0.79), // jade
    .init(hue: 0.095, saturation: 0.53, brightness: 0.91), // warm amber
    .init(hue: 0.025, saturation: 0.49, brightness: 0.90), // soft coral
    .init(hue: 0.935, saturation: 0.40, brightness: 0.87), // dusty rose
    .init(hue: 0.555, saturation: 0.31, brightness: 0.80), // blue slate
    .init(hue: 0.815, saturation: 0.36, brightness: 0.85)  // quiet plum
]

/// Produces a stable, symbol-specific color without relying on Swift's randomized `Hasher`.
/// Industries select a small harmonious family; the fingerprint then adds a subtle variation
/// so newly imported securities remain distinct without returning to neon rainbow colors.
func portfolioSymbolColorComponents(
    for symbol: String,
    sector: String? = nil
) -> PortfolioSymbolColorComponents {
    let normalized = TradingMarket.normalizedSymbol(symbol)
    var fingerprint: UInt64 = 14_695_981_039_346_656_037
    for byte in normalized.utf8 {
        fingerprint ^= UInt64(byte)
        fingerprint &*= 1_099_511_628_211
    }

    let family = portfolioPaletteFamily(for: sector)
    let familyIndex = Int(fingerprint % UInt64(family.count))
    let anchor = portfolioPalette[family[familyIndex]]
    let hueBits = UInt16(truncatingIfNeeded: fingerprint >> 16)
    let saturationBits = UInt16(truncatingIfNeeded: fingerprint >> 32)
    let brightnessBits = UInt16(truncatingIfNeeded: fingerprint >> 48)
    let centeredHue = Double(hueBits) / Double(UInt16.max) - 0.5
    let centeredSaturation = Double(saturationBits) / Double(UInt16.max) - 0.5
    let centeredBrightness = Double(brightnessBits) / Double(UInt16.max) - 0.5

    return PortfolioSymbolColorComponents(
        hue: wrappedHue(anchor.hue + centeredHue * 0.022),
        saturation: anchor.saturation + centeredSaturation * 0.045,
        brightness: anchor.brightness + centeredBrightness * 0.035
    )
}

private func portfolioPaletteFamily(for sector: String?) -> [Int] {
    let value = sector?.localizedLowercase ?? ""

    if containsAny(value, ["半导体", "芯片", "人工智能", "ai", "信息技术", "科技", "硬件", "电子"]) {
        return [0, 2, 1]
    }
    if containsAny(value, ["软件", "云", "网络安全", "互联网", "数据", "通信", "媒体", "游戏"]) {
        return [2, 0, 3]
    }
    if containsAny(value, ["医疗", "医药", "生物", "健康", "制药", "诊断"]) {
        return [1, 4, 0]
    }
    if containsAny(value, ["金融", "银行", "保险", "证券", "支付", "投资"]) {
        return [3, 2, 8]
    }
    if containsAny(value, ["消费", "零售", "食品", "饮料", "旅游", "酒店", "电商", "汽车"]) {
        return [5, 6, 7]
    }
    if containsAny(value, ["能源", "石油", "天然气", "电力", "公用事业"]) {
        return [6, 5, 4]
    }
    if containsAny(value, ["材料", "矿", "金属", "化工", "资源"]) {
        return [4, 1, 5]
    }
    if containsAny(value, ["工业", "制造", "设备", "机械", "运输", "物流", "建筑"]) {
        return [8, 0, 5]
    }
    if containsAny(value, ["地产", "房地产", "物业"]) {
        return [7, 3, 8]
    }

    return Array(portfolioPalette.indices)
}

private func containsAny(_ value: String, _ candidates: [String]) -> Bool {
    candidates.contains { value.contains($0) }
}

private func wrappedHue(_ value: Double) -> Double {
    let remainder = value.truncatingRemainder(dividingBy: 1)
    return remainder < 0 ? remainder + 1 : remainder
}
