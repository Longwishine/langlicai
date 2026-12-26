import AppKit
import SwiftUI
import WebKit

enum MeteoconAsset {
    private static let packagedResourceDirectory = Bundle.main.resourceURL?
        .appendingPathComponent("MacPortfolioDashboard_MacPortfolioDashboard.bundle", isDirectory: true)

    static func svg(named resourceName: String) -> String? {
        guard let resourceURL = url(named: resourceName) else { return nil }
        return try? String(contentsOf: resourceURL, encoding: .utf8)
    }

    static func url(named resourceName: String) -> URL? {
        if let packagedURL = packagedResourceDirectory?
            .appendingPathComponent(resourceName)
            .appendingPathExtension("svg"),
           FileManager.default.fileExists(atPath: packagedURL.path) {
            return packagedURL
        }

        return PortfolioResources.bundle.url(
            forResource: resourceName,
            withExtension: "svg",
            subdirectory: "Meteocons"
        )
        ?? PortfolioResources.bundle.url(forResource: resourceName, withExtension: "svg")
    }
}

struct MeteoconAnimatedView: View {
    let resourceName: String
    let fallbackSymbolName: String
    let size: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Image(systemName: fallbackSymbolName)
                .font(.system(size: size * 0.62, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.white.opacity(0.72))

            MeteoconWebView(resourceName: resourceName, reduceMotion: reduceMotion)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
    }
}

struct MeteoconSpectrumAnimatedView: View {
    let currentWeather: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        MeteoconSpectrumWebView(currentWeather: currentWeather, reduceMotion: reduceMotion)
            .frame(height: 214)
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("九级天气光谱：暴雨不高于3度，雷雨4到9度，阵雨10到14度，阴15到20度，多云21到23度，晴间多云24到27度，晴朗28到31度，烈日32到35度，热浪不低于36度。当前为\(currentWeather)")
    }
}

private struct MeteoconWebView: NSViewRepresentable {
    let resourceName: String
    let reduceMotion: Bool

    final class Coordinator {
        var loadedKey = ""
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> WeatherIconWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.suppressesIncrementalRendering = false

        let webView = WeatherIconWebView(frame: .zero, configuration: configuration)
        webView.underPageBackgroundColor = .clear
        webView.setValue(false, forKey: "drawsBackground")
        webView.wantsLayer = true
        webView.layer?.backgroundColor = NSColor.clear.cgColor
        webView.allowsMagnification = false
        webView.setAccessibilityElement(false)
        return webView
    }

    func updateNSView(_ webView: WeatherIconWebView, context: Context) {
        let key = "\(resourceName)|\(reduceMotion)"
        guard context.coordinator.loadedKey != key else { return }
        context.coordinator.loadedKey = key

        guard let resourceURL = MeteoconAsset.url(named: resourceName),
              let svg = MeteoconAsset.svg(named: resourceName) else {
            return
        }

        let motionScript = reduceMotion
            ? "root.pauseAnimations(); root.setCurrentTime(0);"
            : "root.unpauseAnimations();"
        let html = """
        <!doctype html>
        <html>
        <head>
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <style>
            html, body { width: 100%; height: 100%; margin: 0; overflow: hidden; background: transparent !important; }
            body { display: flex; align-items: center; justify-content: center; }
            svg { width: 100%; height: 100%; display: block; transform: scale(1.16); }
          </style>
        </head>
        <body>
          \(svg)
          <script>
            const root = document.querySelector('svg');
            if (root) {
              root.setAttribute('preserveAspectRatio', 'xMidYMid meet');
              \(motionScript)
            }
          </script>
        </body>
        </html>
        """
        webView.loadHTMLString(html, baseURL: resourceURL.deletingLastPathComponent())
    }

    static func dismantleNSView(_ webView: WeatherIconWebView, coordinator: Coordinator) {
        webView.stopLoading()
    }
}

private struct MeteoconSpectrumWebView: NSViewRepresentable {
    let currentWeather: String
    let reduceMotion: Bool

    final class Coordinator {
        var loadedKey = ""
    }

    private struct SpectrumItem {
        let name: String
        let temperatureRange: String
        let resourceName: String
    }

    private static let items = [
        SpectrumItem(name: "暴雨", temperatureRange: "≤ 3°", resourceName: "extreme-rain"),
        SpectrumItem(name: "雷雨", temperatureRange: "4–9°", resourceName: "thunderstorms-rain"),
        SpectrumItem(name: "阵雨", temperatureRange: "10–14°", resourceName: "partly-cloudy-day-rain"),
        SpectrumItem(name: "阴", temperatureRange: "15–20°", resourceName: "overcast"),
        SpectrumItem(name: "多云", temperatureRange: "21–23°", resourceName: "cloudy"),
        SpectrumItem(name: "晴间多云", temperatureRange: "24–27°", resourceName: "partly-cloudy-day"),
        SpectrumItem(name: "晴朗", temperatureRange: "28–31°", resourceName: "clear-day"),
        SpectrumItem(name: "烈日", temperatureRange: "32–35°", resourceName: "uv-index-alert"),
        SpectrumItem(name: "热浪", temperatureRange: "≥ 36°", resourceName: "sun-hot")
    ]

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> WeatherIconWebView {
        makeWeatherIconWebView()
    }

    func updateNSView(_ webView: WeatherIconWebView, context: Context) {
        let key = "\(currentWeather)|\(reduceMotion)"
        guard context.coordinator.loadedKey != key else { return }
        context.coordinator.loadedKey = key

        let cells = Self.items.compactMap { item -> String? in
            guard var svg = MeteoconAsset.svg(named: item.resourceName) else { return nil }
            if reduceMotion {
                svg = svg.replacingOccurrences(of: "repeatCount=\"indefinite\"", with: "repeatCount=\"0\"")
            }
            guard let finalData = svg.data(using: .utf8) else { return nil }
            let source = "data:image/svg+xml;base64,\(finalData.base64EncodedString())"
            let selectedClass = item.name == currentWeather ? " selected" : ""
            let currentLabel = item.name == currentWeather ? "<span class=\"current\">当前</span>" : ""
            return """
            <div class="cell\(selectedClass)">
              <img src="\(source)" alt="">
              <div class="copy">
                <div class="name">\(item.name) \(currentLabel)</div>
                <div class="range">\(item.temperatureRange)</div>
              </div>
            </div>
            """
        }.joined()

        let html = """
        <!doctype html>
        <html>
        <head>
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <style>
            :root { color-scheme: dark; }
            html, body { width: 100%; height: 100%; margin: 0; overflow: hidden; background: transparent !important; }
            body { font-family: -apple-system, BlinkMacSystemFont, sans-serif; }
            .grid { width: 100%; height: 100%; display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); grid-template-rows: repeat(3, minmax(0, 1fr)); gap: 7px; }
            .cell { min-width: 0; display: flex; align-items: center; gap: 8px; padding: 5px 10px 5px 6px; box-sizing: border-box; border-radius: 10px; background: rgba(255,255,255,.025); border: 1px solid rgba(255,255,255,.045); }
            .cell.selected { background: rgba(34,211,238,.105); border-color: rgba(103,232,249,.28); }
            img { width: 48px; height: 48px; flex: 0 0 48px; object-fit: contain; transform: scale(1.08); }
            .copy { min-width: 0; flex: 1; }
            .name { color: rgba(255,255,255,.88); font-size: 12px; line-height: 16px; font-weight: 650; white-space: nowrap; }
            .range { color: rgba(255,255,255,.46); font-size: 10px; line-height: 14px; font-variant-numeric: tabular-nums; }
            .current { margin-left: 3px; color: rgb(103,232,249); font-size: 9px; font-weight: 650; }
          </style>
        </head>
        <body><div class="grid">\(cells)</div></body>
        </html>
        """
        webView.loadHTMLString(html, baseURL: nil)
    }

    static func dismantleNSView(_ webView: WeatherIconWebView, coordinator: Coordinator) {
        webView.stopLoading()
    }
}

private func makeWeatherIconWebView() -> WeatherIconWebView {
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    configuration.suppressesIncrementalRendering = false

    let webView = WeatherIconWebView(frame: .zero, configuration: configuration)
    webView.underPageBackgroundColor = .clear
    webView.setValue(false, forKey: "drawsBackground")
    webView.wantsLayer = true
    webView.layer?.backgroundColor = NSColor.clear.cgColor
    webView.allowsMagnification = false
    webView.setAccessibilityElement(false)
    return webView
}

private final class WeatherIconWebView: WKWebView {
    override var isOpaque: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}
