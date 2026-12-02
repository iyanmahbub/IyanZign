//
//  IZLaunchUITests.swift
//  IyanZignUITests
//
//  Launch and tab smoke suite. It proves the application starts, that the
//  catalog is the initial destination, and that every tab is reachable.
//

import XCTest

final class IZLaunchUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testLaunchShowsTheCatalog() {
        let app = XCUIApplication()
        app.launch()
        let discoverTab = app.tabBars.buttons["Discover"]
        XCTAssertTrue(discoverTab.waitForExistence(timeout: 60), "the discover tab must appear after launch")
        XCTAssertTrue(
            app.navigationBars["Discover"].waitForExistence(timeout: 30),
            "the catalog must be the initial destination"
        )
    }

    @MainActor
    func testEveryTabIsReachable() {
        let app = XCUIApplication()
        app.launch()
        let tabs = app.tabBars.buttons
        XCTAssertTrue(tabs["Discover"].waitForExistence(timeout: 60), "the tab bar must exist")
        for title in ["Sources", "Library", "Settings"] {
            let button = tabs[title]
            XCTAssertTrue(button.exists, "the \(title) tab must exist")
            button.tap()
            XCTAssertTrue(
                app.navigationBars[title].waitForExistence(timeout: 20),
                "tapping \(title) must open its screen"
            )
        }
    }

    @MainActor
    func testSourcesScreenOffersAnEntryPoint() {
        let app = XCUIApplication()
        app.launch()
        let sourcesTab = app.tabBars.buttons["Sources"]
        XCTAssertTrue(sourcesTab.waitForExistence(timeout: 60), "the tab bar must exist")
        sourcesTab.tap()
        let addButton = app.buttons["Add source"]
        let addAction = app.buttons["Add a source"]
        XCTAssertTrue(
            addButton.waitForExistence(timeout: 20) || addAction.waitForExistence(timeout: 5),
            "the empty catalog must offer a way to add a source"
        )
    }
}
