import AppKit

enum UpdateCheck: Equatable {
    case available(String)
    case current
    case unavailable

    static let endpoint = URL(string: "https://cantovellum.mcclendo.net/version.json")!

    private struct Release: Decodable {
        let version: String
    }

    private static func components(_ version: String) -> [UInt]? {
        let fields = version.split(separator: ".", omittingEmptySubsequences: false)
        let parts = fields.compactMap { UInt($0) }
        guard parts.count == 3, parts.map(String.init).joined(separator: ".") == version else { return nil }
        return parts
    }

    static func compare(installed: String, data: Data) -> Self {
        guard let local = components(installed),
              let release = try? JSONDecoder().decode(Release.self, from: data),
              let latest = components(release.version) else { return .unavailable }
        return local.lexicographicallyPrecedes(latest) ? .available(release.version) : .current
    }

    static func fetch(installed: String) async -> Self {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForResource = 12
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        do {
            let (bytes, response) = try await session.bytes(from: endpoint, delegate: NoRedirects())
            guard response.url == endpoint, (response as? HTTPURLResponse)?.statusCode == 200 else { return .unavailable }
            var data = Data()
            for try await byte in bytes {
                guard data.count < 1024 else { return .unavailable }
                data.append(byte)
            }
            return compare(installed: installed, data: data)
        } catch {
            return .unavailable
        }
    }

    @MainActor
    func present(installed: String, in window: NSWindow) {
        let alert = NSAlert()
        let releases = "https://github.com/karl-mcclendon/Cantovellum/releases"
        let link: URL?
        switch self {
        case .available(let version):
            alert.messageText = "Cantovellum \(version) is available"
            alert.informativeText = "You’re using \(installed). View the release notes and download the new version on GitHub."
            alert.addButton(withTitle: "View Release")
            alert.addButton(withTitle: "Cancel")
            link = URL(string: "\(releases)/tag/v\(version)")
        case .current:
            alert.messageText = "Cantovellum is up to date"
            alert.informativeText = "You’re using version \(installed)."
            link = nil
        case .unavailable:
            alert.messageText = "Couldn’t check for updates"
            alert.informativeText = "Try again later or check the releases on GitHub."
            alert.addButton(withTitle: "View Releases")
            alert.addButton(withTitle: "Cancel")
            link = URL(string: releases)
        }
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn, let link { NSWorkspace.shared.open(link) }
        }
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}
