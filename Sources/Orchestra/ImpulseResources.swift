import Foundation

private final class OrchestraBundleMarker {}

extension Bundle {
    static let impulseResources: Bundle? = {
        let name = "Cantovellum_Orchestra"
        if let url = Bundle.main.url(forResource: name, withExtension: "bundle") {
            return Bundle(url: url)
        }
        let tests = Bundle(for: OrchestraBundleMarker.self)
        guard tests.bundleURL.pathExtension == "xctest" else { return nil }
        let url = tests.url(forResource: name, withExtension: "bundle") ??
            tests.bundleURL.deletingLastPathComponent().appendingPathComponent(name + ".bundle")
        return Bundle(url: url)
    }()
}
