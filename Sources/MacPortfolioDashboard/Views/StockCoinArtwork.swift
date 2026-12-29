import AppKit
import SwiftUI

/// Shared Lite-style coin treatment for overview tokens and exported share art.
struct StockCoinArtwork<Emblem: View>: View {
    let size: CGFloat
    var tilt: Double = -22
    var compact = false
    var emblemScale: CGFloat?
    @ViewBuilder var emblem: () -> Emblem

    var body: some View {
        ZStack {
            Ellipse()
                .fill(Color.black.opacity(0.18))
                .frame(width: size * 1.03, height: size * 0.22)
                .blur(radius: max(2, size * 0.035))
                .offset(y: size * 0.12)
            Circle()
                .fill(LinearGradient(colors: [edgeShadow, edgeLight, edgeMid, edgeShadow], startPoint: .topLeading, endPoint: .bottomTrailing))
                .offset(y: size * (compact ? 0.035 : 0.045))
            Circle()
                .fill(AngularGradient(colors: [rimMid, rimLight, rimDark, rimBright, rimMid], center: .center))
            Circle().stroke(rimDark.opacity(0.45), lineWidth: max(0.7, size * 0.012)).padding(size * 0.026)
            Circle()
                .fill(RadialGradient(colors: [Color.white, Color(red: 0.99, green: 0.98, blue: 0.96), Color(red: 0.94, green: 0.92, blue: 0.88)], center: .topLeading, startRadius: 0, endRadius: size * 0.72))
                .padding(size * (compact ? 0.095 : 0.085))
            emblem()
                .frame(width: size * (emblemScale ?? (compact ? 0.70 : 0.72)), height: size * (emblemScale ?? (compact ? 0.70 : 0.72)))
                .clipShape(Circle())
                .overlay(Circle().stroke(Color.black.opacity(0.045), lineWidth: max(0.5, size * 0.006)))
            Circle()
                .fill(LinearGradient(colors: [.white.opacity(0.27), .clear, .black.opacity(0.035)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .padding(size * 0.075)
                .allowsHitTesting(false)
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().stroke(Color.white.opacity(0.54), lineWidth: max(0.7, size * 0.009)))
        .shadow(color: .black.opacity(0.18), radius: max(3, size * 0.045), x: 0, y: max(2, size * 0.025))
        .scaleEffect(x: 1, y: 0.88)
        .rotationEffect(.degrees(tilt))
    }

    private var edgeShadow: Color { Color(red: 0.34, green: 0.27, blue: 0.20) }
    private var edgeMid: Color { Color(red: 0.62, green: 0.51, blue: 0.39) }
    private var edgeLight: Color { Color(red: 0.91, green: 0.84, blue: 0.74) }
    private var rimDark: Color { Color(red: 0.58, green: 0.47, blue: 0.36) }
    private var rimMid: Color { Color(red: 0.76, green: 0.66, blue: 0.54) }
    private var rimLight: Color { Color(red: 0.97, green: 0.91, blue: 0.82) }
    private var rimBright: Color { Color(red: 0.84, green: 0.75, blue: 0.64) }
}
