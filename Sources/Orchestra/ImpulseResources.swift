import Foundation

private final class OrchestraBundleMarker {}

extension Bundle {
    static let impulseResources = Bundle(for: OrchestraBundleMarker.self)
        .url(forResource: "Cantovellum_Orchestra", withExtension: "bundle")
        .flatMap(Bundle.init(url:))
}
