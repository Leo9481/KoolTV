import XCTest

final class RemoteTests: XCTestCase {
    func testRemoteChannelRoundTrip() {
        let app = XCUIApplication()
        app.launchArguments = ["-KoolTVRemoteTest"]
        app.launch()
        let remote = XCUIRemote.shared
        let first = app.buttons["channel-test:one"]
        let second = app.buttons["channel-test:two"]
        XCTAssertTrue(first.waitForExistence(timeout: 15))
        if !first.hasFocus {
            remote.press(.right)
            if !first.hasFocus { remote.press(.down) }
        }
        XCTAssertTrue(first.hasFocus)
        remote.press(.down)
        XCTAssertTrue(second.hasFocus)
        remote.press(.select, forDuration: 1.2)
        XCTAssertTrue(app.buttons["Move up"].waitForExistence(timeout: 5))
        remote.press(.menu)
        remote.press(.select)
        XCTAssertTrue(app.buttons["Back to channels"].waitForExistence(timeout: 5))
        remote.press(.menu)
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        let focus = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: second)
        XCTAssertEqual(XCTWaiter.wait(for: [focus], timeout: 5), .completed)
    }
}
