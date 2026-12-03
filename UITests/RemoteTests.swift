import XCTest

final class RemoteTests: XCTestCase {
    func testRemoteChannelRoundTrip() {
        continueAfterFailure = false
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
        remote.press(.right)
        XCTAssertTrue(second.hasFocus)
        remote.press(.select, forDuration: 1.2)
        let action = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Move up")).firstMatch
        XCTAssertTrue(action.waitForExistence(timeout: 5), app.debugDescription)
        remote.press(.menu)
        let returned = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: second)
        XCTAssertEqual(XCTWaiter.wait(for: [returned], timeout: 5), .completed, app.debugDescription)
        remote.press(.select)
        XCTAssertTrue(app.buttons["Back to channels"].waitForExistence(timeout: 5), app.debugDescription)
        remote.press(.menu)
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        let focus = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: second)
        XCTAssertEqual(XCTWaiter.wait(for: [focus], timeout: 5), .completed)
    }
}
