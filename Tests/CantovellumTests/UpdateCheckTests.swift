import AppKit
import XCTest
@testable import Cantovellum

final class UpdateCheckTests: XCTestCase {
    func testComparesNumericVersionsIncludingPreviews() {
        let data = Data(#"{"version":"0.10.2","build":14,"commit":"0123456789ab"}"#.utf8)
        XCTAssertEqual(UpdateCheck.compare(installed: "0.9.11", data: data), .available("0.10.2"))
        XCTAssertEqual(UpdateCheck.compare(installed: "0.10.1", data: data), .available("0.10.2"))
        XCTAssertEqual(UpdateCheck.compare(installed: "0.10.2", data: data), .current)
        XCTAssertEqual(UpdateCheck.compare(installed: "1.0.0", data: data), .current)
        XCTAssertEqual(UpdateCheck.compare(installed: "", data: data), .unavailable)
    }

    func testInvalidReleasesNeverOfferAnUpdate() {
        for body in ["{}", "Not found", #"{"version":"2.0"}"#, #"{"version":"0.0.2/../other"}"#,
                     #"{"version":"01.2.3"}"#, #"{"version":"1.2..3"}"#, #"{"version":123}"#] {
            XCTAssertEqual(UpdateCheck.compare(installed: "0.1.0", data: Data(body.utf8)), .unavailable)
        }
        XCTAssertEqual(UpdateCheck.endpoint.absoluteString, "https://cantovellum.mcclendo.net/version.json")
    }

    @MainActor
    func testManualUpdateAndSupportCommands() throws {
        _ = NSApplication.shared
        let controller = ApplicationController(workspace: Workspace())
        let app = try XCTUnwrap(controller.makeMenu().root.item(withTitle: "Cantovellum")?.submenu)
        for title in ["About Cantovellum", "Check for Updates…", "Support Cantovellum…"] {
            XCTAssertNotNil(app.item(withTitle: title))
        }
        XCTAssertEqual(ApplicationController.tipURL.absoluteString,
                       "https://github.com/sponsors/karl-mcclendon?frequency=one-time&amount=20")
    }
}
