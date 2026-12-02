import Foundation
import XCTest

final class RecoveryFixtureTests: XCTestCase {
    func testRecoveryFixtureIsReadableOnlyFromTestBundle() throws {
        #if targetEnvironment(simulator)
        let testBundle = Bundle(for: RecoveryFixtureTests.self)
        XCTAssertEqual(testBundle.bundleURL.pathExtension, "xctest")
        XCTAssertEqual(Bundle.main.bundleURL.pathExtension, "app")
        XCTAssertNil(Bundle.main.url(forResource: "recovery-v1", withExtension: "json"))

        let fixtureURL = try XCTUnwrap(testBundle.url(forResource: "recovery-v1", withExtension: "json"))
        let fixture = try JSONDecoder().decode(RecoveryFixture.self, from: Data(contentsOf: fixtureURL))
        XCTAssertEqual(fixture.expectedAddress, "HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk")
        #else
        throw XCTSkip("This test verifies fixture packaging on an iOS simulator.")
        #endif
    }

    private struct RecoveryFixture: Decodable {
        let expectedAddress: String
    }
}
