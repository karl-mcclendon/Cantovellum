import Foundation

private final class OrchestraBundleMarker {}

extension Bundle {
    static let impulseResources: Bundle? = {
        if let url = Bundle.main.url(forResource: "Cantovellum_Orchestra", withExtension: "bundle") {
            return Bundle(url: url)
        }
        guard Bundle(for: OrchestraBundleMarker.self).bundleURL.pathExtension == "xctest" else { return nil }
        return Bundle.module
    }()
}
