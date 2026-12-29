import SwiftUI

@MainActor
struct MacVersionHighlights: View {
    static let openNotification = Notification.Name("langlicai.showVersionHighlights")
    private static var presentedOnLaunch = false

    static func claimLaunchPresentation() -> Bool {
        guard Bundle.main.bundleURL.pathExtension == "app", !presentedOnLaunch else { return false }
        presentedOnLaunch = true
        return true
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    private let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    private let highlights: [Highlight] = [
        Highlight(icon: "square.grid.3x3.fill", title: "全量标普 500 热力图",
                  summary: "按 GICS 三级行业浏览 500 家公司，行情按优先级逐步加载。"),
        Highlight(icon: "list.bullet.rectangle.portrait", title: "自选、持仓和指数",
                  summary: "紧凑视图和详情视图适应不同使用场景。自选支持拖拽排序、成本比较和全量分享卡。"),
        Highlight(icon: "newspaper", title: "市场消息",
                  summary: "关注、快讯、外媒、论坛与收藏集中在同一页，资讯与译文保存在本机。"),
        Highlight(icon: "chart.line.uptrend.xyaxis", title: "交易收益与分享",
                  summary: "查看胜率、盈亏比例、按标的归集或逐笔交割的收益，并生成分享图。")
    ]
    private let previousHighlights: [Highlight] = [
        Highlight(icon: "arrow.down.app", title: "应用内更新",
                  summary: "Mac 安装包通过签名清单验证，可从软件更新设置查看和安装。"),
        Highlight(icon: "desktopcomputer", title: "通用安装包",
                  summary: "同一个安装包支持 Apple 芯片与 Intel Mac。")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                if let icon = HoldingShareBrandArtwork.image {
                    Image(decorative: icon, scale: 1)
                        .resizable()
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 11))
                }
                Text("欢迎回来，看看我们的新功能！").font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    release(title: currentVersion.map { "当前版本 \($0)" } ?? "当前构建", highlights: highlights)
                    release(title: "近期版本 3.0.17", highlights: previousHighlights)
                }
            }
            HStack {
                Spacer()
                Button("开始使用") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 540, height: 540)
        .background(DashboardPalette(colorScheme: colorScheme).window)
    }

    private func release(title: String, highlights: [Highlight]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(highlights) { highlight in
                HStack(alignment: .top, spacing: 11) {
                    Image(systemName: highlight.icon)
                        .foregroundStyle(.cyan)
                        .frame(width: 32, height: 32)
                        .background(.cyan.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(highlight.title).font(.subheadline.weight(.semibold))
                        Text(highlight.summary).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    private struct Highlight: Identifiable {
        let icon: String
        let title: String
        let summary: String
        var id: String { title }
    }
}
