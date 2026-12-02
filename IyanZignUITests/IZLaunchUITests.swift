//
//  IZLaunchUITests.swift
//  IyanZignUITests
//
//  Launch and tab smoke suite. It proves the application starts, that the
//  library is the initial destination, and that every tab is reachable.
//

import XCTest

final class IZLaunchUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testLaunchShowsTheLibrary() {
        let app = XCUIApplication()
        app.launch()
        let libraryTab = app.tabBars.buttons["Library"]
        XCTAssertTrue(libraryTab.waitForExistence(timeout: 60), "the library tab must appear after launch")
        XCTAssertTrue(app.navigationBars["Library"].exists, "the library must be the initial destination")
    }

    @MainActor
    func testEveryTabIsReachable() {
        let app = XCUIApplication()
        app.launch()
        let tabs = app.tabBars.buttons
        XCTAssertTrue(tabs["Library"].waitForExistence(timeout: 60), "the tab bar must exist")
        for title in ["Device", "Backup", "Settings"] {
            let button = tabs[title]
            XCTAssertTrue(button.exists, "the \(title) tab must exist")
            button.tap()
            XCTAssertTrue(
                app.navigationBars[title].waitForExistence(timeout: 15),
                "tapping \(title) must open its screen"
            )
        }
    }
}
