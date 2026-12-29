import Foundation
import XCTest
@testable import AIDocuments

class RunnerTests: XCTestCase {
  func testSettingsOriginIncludesOnlyTheSameSchemeHostAndPort() throws {
    let origin = try XCTUnwrap(AdminSettingsOrigin(URL(string: "https://server.example.test/settings")!))

    XCTAssertTrue(origin.contains(URL(string: "https://SERVER.example.test:443/api/auth/status")))
    XCTAssertFalse(origin.contains(URL(string: "http://server.example.test/api/auth/status")))
    XCTAssertFalse(origin.contains(URL(string: "https://server.example.test:444/api/auth/status")))
    XCTAssertFalse(origin.contains(URL(string: "https://server.example.test.other.test/api/auth/status")))
  }

  func testSettingsCookiesKeepTheirPathAndProtectionFlags() throws {
    let request = try XCTUnwrap(AdminSettingsRequest(arguments: [
      "url": "https://server.example.test/settings/mailboxes",
      "cookies": [
        ["name": "JSESSIONID", "value": "fixture-session", "path": "/", "secure": true, "httpOnly": true],
        ["name": "XSRF-TOKEN", "value": "fixture%2Btoken", "path": "/settings", "secure": true, "httpOnly": false],
      ],
    ]))
    let session = try XCTUnwrap(request.cookies.first { $0.name == "JSESSIONID" })
    XCTAssertEqual(session.domain, "server.example.test")
    XCTAssertEqual(session.path, "/")
    XCTAssertTrue(session.isSecure)
    XCTAssertTrue(session.isHTTPOnly)

    let csrf = try XCTUnwrap(request.cookies.first { $0.name == "XSRF-TOKEN" })
    XCTAssertEqual(csrf.domain, "server.example.test")
    XCTAssertEqual(csrf.path, "/settings")
    XCTAssertEqual(csrf.value, "fixture%2Btoken")
    XCTAssertTrue(csrf.isSecure)
    XCTAssertFalse(csrf.isHTTPOnly)
  }
}
