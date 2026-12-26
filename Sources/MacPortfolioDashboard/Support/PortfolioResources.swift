import Foundation

/// Installed apps must never evaluate SwiftPM's fatal build-path fallback.
enum PortfolioResources {
    static let bundle: Bundle = {
        if let url = Bundle.main.resourceURL?
            .appendingPathComponent("MacPortfolioDashboard_MacPortfolioDashboard.bundle"),
           let bundle = Bundle(url: url) {
            return bundle
        }
        if Bundle.main.bundleURL.pathExtension == "app" {
            // A damaged installation should report missing resources, not trap.
            return .main
        }
        return Bundle.module
    }()
}
