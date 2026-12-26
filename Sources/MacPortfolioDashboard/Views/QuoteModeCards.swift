import AppKit
import CoreText
import SwiftUI

@MainActor
struct QuoteModeCards: View {
    var viewModel: PortfolioViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private let sessions = ["盘前", "盘中", "盘后", "夜盘", "周末"]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { timeline in
            let session = sessionTitle(at: timeline.date)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    modeCard(.automatic, session: session)
                        .frame(minWidth: 285)
                    modeCard(.tencentOnly, session: session)
                        .frame(minWidth: 285)
                }
                VStack(spacing: 10) {
                    modeCard(.automatic, session: session)
                    modeCard(.tencentOnly, session: session)
                }
            }
        }
    }

    private func sessionTitle(at date: Date) -> String {
        if USMarketCalendar.weekendPerpInterval(containing: date) != nil { return "周末" }
        switch USMarketHours.session(at: date) {
        case .premarket: return "盘前"
        case .regular: return "盘中"
        case .postmarket: return "盘后"
        case .overnight: return "夜盘"
        case .closed: return "休市"
        }
    }

    private func modeCard(_ mode: PortfolioViewModel.QuoteDataSourceMode, session: String) -> some View {
        let pro = mode == .automatic
        let selected = mode == viewModel.quoteDataSourceMode
        let palette = DashboardPalette(colorScheme: colorScheme)
        return Button {
            viewModel.setQuoteDataSourceMode(mode)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    if pro {
                        Image(systemName: "sparkle").foregroundStyle(.cyan)
                    }
                    Text(pro ? "VIP" : "STANDARD").tracking(1.7)
                    Spacer(minLength: 6)
                    if selected {
                        Label("生效中", systemImage: "checkmark")
                            .padding(.vertical, 4)
                            .padding(.horizontal, 8)
                            .background(Color.cyan.opacity(pro ? 0.21 : 0.16), in: Capsule())
                    }
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(pro ? Color.white.opacity(0.84) : Color.primary.opacity(0.74))
                if pro {
                    QuoteModeDotTitle(selected: selected)
                        .frame(width: 151, height: 30, alignment: .leading)
                        .accessibilityHidden(true)
                } else {
                    Text(mode.title).font(.system(size: 21, weight: .semibold)).frame(height: 30)
                }
                Label(pro ? "24·7 行情" : "仅常规时段", systemImage: pro ? "arrow.triangle.2.circlepath" : "clock")
                    .font(.caption)
                    .foregroundStyle(pro ? Color.white.opacity(0.72) : Color.secondary)
                HStack(spacing: 5) {
                    ForEach(pro ? sessions : ["常规盘中"], id: \.self) { name in
                        let active = selected && (pro ? name == session : session == "盘中")
                        sessionPill(name, active: active, pro: pro)
                    }
                    if pro && session == "休市" {
                        sessionPill("休市", active: selected, pro: true)
                    }
                }
                .frame(minHeight: 22)
            }
            .padding(15)
            .frame(maxWidth: .infinity, minHeight: 145, alignment: .leading)
            .background {
                if pro {
                    QuoteModeObsidianBackground(animated: !reduceMotion, selected: selected)
                } else {
                    palette.pill
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(selected ? Color.cyan.opacity(0.58) : pro ? Color.white.opacity(0.10) : palette.stroke)
            }
        }
        .buttonStyle(.plain)
        .disabled(viewModel.isFetching)
        .help(mode.detail)
        .accessibilityLabel(mode.title)
        .accessibilityValue(selected ? "生效中 · \(session)" : "未选择")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private func sessionPill(_ title: String, active: Bool, pro: Bool) -> some View {
        HStack(spacing: 4) {
            TimelineView(.animation(minimumInterval: 0.12, paused: reduceMotion || !active)) { timeline in
                let opacity = active && !reduceMotion ? 0.72 + 0.28 * sin(timeline.date.timeIntervalSinceReferenceDate * 3) : 1
                Circle()
                    .fill(active ? Color.cyan : pro ? Color.white.opacity(0.30) : Color.secondary.opacity(0.46))
                    .frame(width: 5, height: 5)
                    .opacity(opacity)
                    .shadow(color: active ? .cyan : .clear, radius: 3)
            }
            Text(title).font(.caption2.weight(active ? .semibold : .regular)).lineLimit(1)
        }
        .foregroundStyle(pro ? Color.white.opacity(active ? 0.96 : 0.60) : Color.primary.opacity(0.74))
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(active ? Color.cyan.opacity(0.19) : pro ? Color.white.opacity(0.09) : Color.primary.opacity(0.06), in: Capsule())
    }
}

private struct QuoteModeObsidianBackground: View {
    let animated: Bool
    let selected: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.14, paused: !animated)) { timeline in
            let phase = animated ? timeline.date.timeIntervalSinceReferenceDate * 0.28 : 0
            ZStack {
                gradient
                rings(phase: phase)
            }
        }
        .accessibilityHidden(true)
    }

    private var gradient: some View {
        LinearGradient(
            colors: [Color(red: 0.10, green: 0.125, blue: 0.16), Color(red: 0.035, green: 0.045, blue: 0.065)],
            startPoint: .topTrailing, endPoint: .bottomLeading
        )
        .overlay {
            RadialGradient(colors: [Color.cyan.opacity(selected ? 0.18 : 0.08), .clear],
                           center: .topTrailing, startRadius: 4, endRadius: 180)
        }
    }

    private func rings(phase: Double) -> some View {
        Canvas { context, size in
            for ring in 0..<3 {
                let path = orbit(ring: ring, size: size, phase: phase)
                context.stroke(path, with: .color(Color.cyan.opacity(selected ? 0.17 : 0.09)), lineWidth: 0.8)
            }
            for star in 0..<30 {
                let xRatio = 0.48 + Double((star * 37) % 101) / 200.0
                let yRatio = 0.07 + Double((star * 53) % 101) / 118.0
                let point = CGRect(x: size.width * CGFloat(xRatio), y: size.height * CGFloat(yRatio), width: 1.3, height: 1.3)
                let alpha = 0.18 + (sin(phase * 2 + Double(star)) + 1) * 0.12
                context.fill(Path(ellipseIn: point), with: .color(Color.white.opacity(alpha)))
            }
        }
        .opacity(selected ? 1 : 0.72)
    }

    private func orbit(ring: Int, size: CGSize, phase: Double) -> Path {
        let center = CGPoint(x: size.width * 0.82, y: size.height * 0.60)
        let radiusX = size.width * 0.22
        let radiusY = size.height * 0.20
        let tilt = size.height * 0.21
        let scale = 1 + Double(ring) * 0.19
        var path = Path()
        for step in 0...80 {
            let theta = Double(step) * Double.pi / 40
            let wave = sin(theta * 3 + phase + Double(ring)) * 0.085
            let radiusScale = CGFloat(scale + wave)
            let x = center.x + CGFloat(cos(theta)) * radiusX * radiusScale
            let y = center.y + CGFloat(sin(theta)) * radiusY * radiusScale - CGFloat(cos(theta)) * tilt
            let point = CGPoint(x: x, y: y)
            if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }

}

@MainActor
private struct QuoteModeDotTitle: View {
    let selected: Bool
    private static let dots: [(Int, Int, Double)] = {
        let width = 72, height = 17
        guard let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return [] }
        let text = NSAttributedString(string: "高级行情", attributes: [
            .font: NSFont.systemFont(ofSize: 15, weight: .regular),
            .foregroundColor: NSColor.white, .kern: 2
        ])
        context.textPosition = CGPoint(x: 0, y: 2)
        CTLineDraw(CTLineCreateWithAttributedString(text), context)
        var dots: [(Int, Int, Double)] = []
        for y in 0..<height {
            for x in 0..<width {
                let alpha = bytes[(y * width + x) * 4 + 3]
                if alpha >= 58 { dots.append((x, y, alpha >= 104 ? 1 : 0.58)) }
            }
        }
        return dots
    }()

    var body: some View {
        if Self.dots.isEmpty {
            Text("高级行情").font(.title2.bold()).foregroundStyle(.white)
        } else {
            Canvas { context, size in
                let cell = min(size.width / 72, size.height / 17)
                for (x, y, strength) in Self.dots {
                    let radius = cell * (strength > 0.9 ? 0.35 : 0.27)
                    let center = CGPoint(x: (Double(x) + 0.5) * cell, y: (Double(y) + 0.5) * cell)
                    if selected && strength > 0.9 {
                        let halo = radius * 1.55
                        context.fill(Path(ellipseIn: CGRect(x: center.x - halo, y: center.y - halo, width: halo * 2, height: halo * 2)),
                                     with: .color(.white.opacity(0.16)))
                    }
                    context.fill(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
                                 with: .color(.white.opacity(strength * (selected ? 0.98 : 0.68))))
                }
            }
        }
    }
}
