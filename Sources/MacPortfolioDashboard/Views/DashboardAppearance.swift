import SwiftUI

struct SpaceBackground: View {
    var body: some View {
        LinearGradient(
            colors: [
                Color(red: 0.03, green: 0.03, blue: 0.06),
                Color(red: 0.04, green: 0.05, blue: 0.10),
                Color(red: 0.02, green: 0.02, blue: 0.04)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .ignoresSafeArea()
        .overlay(alignment: .topLeading) {
            Circle()
                .fill(.cyan.opacity(0.16))
                .frame(width: 280, height: 280)
                .blur(radius: 70)
                .offset(x: -110, y: -120)
        }
        .overlay(alignment: .topTrailing) {
            Circle()
                .fill(.purple.opacity(0.14))
                .frame(width: 260, height: 260)
                .blur(radius: 76)
                .offset(x: 100, y: -90)
        }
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
        self.background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(.white.opacity(0.09), lineWidth: 1)
            )
    }
}
