import AppKit
import SwiftUI

enum DashboardAppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark

    static let preferenceKey = "dashboardAppearanceMode"
    var id: Self { self }

    var title: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    @MainActor static func updateDockIcon(colorScheme: ColorScheme) {
        let name = colorScheme == .dark ? "AppIcon-Dark" : "AppIcon-Light"
        if let url = PortfolioResources.bundle.url(forResource: name, withExtension: "icns"),
           let icon = NSImage(contentsOf: url) {
            NSApp.applicationIconImage = icon
        }
    }
}

struct DashboardPalette {
    let colorScheme: ColorScheme
    private var dark: Bool { colorScheme == .dark }

    var window: Color { dark ? rgb(18, 18, 20) : rgb(244, 245, 247) }
    var card: Color { dark ? rgb(28, 28, 30) : .white }
    var stroke: Color { dark ? rgb(58, 58, 62) : rgb(225, 228, 232) }
    var pill: Color { dark ? rgb(42, 42, 45) : rgb(233, 236, 240) }
    var muted: Color { dark ? rgb(154, 156, 162) : rgb(106, 112, 122) }

    private func rgb(_ red: Double, _ green: Double, _ blue: Double) -> Color {
        Color(red: red / 255, green: green / 255, blue: blue / 255)
    }
}

struct SpaceBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        DashboardPalette(colorScheme: colorScheme).window.ignoresSafeArea()
    }
}

struct DashboardAppearanceCard: View {
    @AppStorage(DashboardAppearanceMode.preferenceKey) private var appearance = DashboardAppearanceMode.system
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("外观", systemImage: "circle.lefthalf.filled").font(.headline)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 10) {
                ForEach(DashboardAppearanceMode.allCases) { option in
                    Button {
                        appearance = option
                    } label: {
                        VStack(spacing: 7) {
                            appearancePreview(option)
                            HStack(spacing: 4) {
                                if appearance == option {
                                    Image(systemName: "checkmark").accessibilityHidden(true)
                                }
                                Text(option.title)
                            }
                            .font(.caption.weight(appearance == option ? .semibold : .regular))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(appearance == option ? DashboardPalette(colorScheme: colorScheme).pill : .clear, in: Capsule())
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(appearance == option ? [.isSelected] : [])
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    private func appearancePreview(_ option: DashboardAppearanceMode) -> some View {
        let palette = DashboardPalette(colorScheme: option.colorScheme ?? colorScheme)
        return VStack(alignment: .leading, spacing: 5) {
            Capsule().fill(palette.muted).frame(width: 28, height: 3)
            RoundedRectangle(cornerRadius: 3).fill(palette.card).frame(height: 13)
            HStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 3).fill(palette.pill)
                RoundedRectangle(cornerRadius: 3).fill(palette.card)
            }
            .frame(height: 10)
        }
        .padding(8)
        .frame(width: 82, height: 51)
        .background {
            if option == .system {
                RoundedRectangle(cornerRadius: 9).fill(LinearGradient(
                    colors: [DashboardPalette(colorScheme: .light).window, DashboardPalette(colorScheme: .dark).window],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ))
            } else {
                RoundedRectangle(cornerRadius: 9).fill(palette.window)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(DashboardPalette(colorScheme: colorScheme).stroke))
        .accessibilityHidden(true)
    }
}

private struct DashboardCardStyle: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let palette = DashboardPalette(colorScheme: colorScheme)
        let shape = RoundedRectangle(cornerRadius: 14)
        return content.background(palette.card, in: shape)
            .overlay { shape.strokeBorder(palette.stroke).allowsHitTesting(false) }
    }
}

extension View {
    @ViewBuilder
    func portfolioNavigationChrome() -> some View {
        #if os(iOS)
        self
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
        #else
        self
        #endif
    }

    func glassCard() -> some View {
        modifier(DashboardCardStyle())
    }
}
