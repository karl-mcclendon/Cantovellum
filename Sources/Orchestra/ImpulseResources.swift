import Foundation

private final class OrchestraBundleMarker {}

extension Bundle {
    static let impulseResources: Bundle? = {
        if let url = Bundle.main.url(forResource: "Cantovellum_Orchestra", withExtension: "bundle") {
            return Bundle(url: url)
        }
        #if SWIFT_PACKAGE
        if Bundle(for: OrchestraBundleMarker.self).bundleURL.pathExtension == "xctest" {
            return Bundle.module
        }
        #endif
        return nil
    }()
}
