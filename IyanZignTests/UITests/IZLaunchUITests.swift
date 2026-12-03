//
//  IZLaunchUITests.swift
//  IyanZignUITests
//
//  Launch and tab smoke suite. It proves the application starts on the Home
//  command center, that every default tab is reachable, that Settings opens from
//  the toolbar, and that the tab bar can be customized.
//

import XCTest

final class IZLaunchUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private static func launchApplication() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "-IZOnboardingComplete", "YES"]
        app.launch()
        return app
    }

    @MainActor
    func testLaunchShowsTheCommandCenter() {
        let app = Self.launchApplication()
        let homeTab = app.tabBars.buttons["Home"]
        XCTAssertTrue(homeTab.waitForExistence(timeout: 60), "the home tab must appear after launch")
        XCTAssertTrue(
            app.navigationBars["Home"].waitForExistence(timeout: 30),
            "the command center must be the initial destination"
        )
    }

    @MainActor
    func testEveryDefaultTabIsReachable() {
        let app = Self.launchApplication()
        let tabs = app.tabBars.buttons
        XCTAssertTrue(tabs["Home"].waitForExistence(timeout: 60), "the tab bar must exist")
        for title in ["Discover", "Sources", "Library", "Certificates"] {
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
    func testCertificatesScreenOffersImport() {
        let app = Self.launchApplication()
        let certificatesTab = app.tabBars.buttons["Certificates"]
        XCTAssertTrue(certificatesTab.waitForExistence(timeout: 60), "the tab bar must exist")
        certificatesTab.tap()
        XCTAssertTrue(
            app.buttons["Import PKCS #12 archive"].waitForExistence(timeout: 20),
            "the certificate pass must offer an import"
        )
    }

    @MainActor
    func testSettingsOpensFromTheToolbarAndListsTabs() {
        let app = Self.launchApplication()
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 60), "the tab bar must exist")
        let gear = app.buttons["Settings"]
        XCTAssertTrue(gear.waitForExistence(timeout: 20), "the toolbar must offer settings")
        gear.tap()
        XCTAssertTrue(
            app.navigationBars["Settings"].waitForExistence(timeout: 20),
            "the settings hub must open"
        )
        let tabsRow = app.buttons["Tabs"]
        XCTAssertTrue(tabsRow.waitForExistence(timeout: 20), "settings must offer tab customization")
        tabsRow.tap()
        XCTAssertTrue(
            app.navigationBars["Tabs"].waitForExistence(timeout: 20),
            "the customization screen must open"
        )
        for title in ["Home", "Discover", "Sources", "Library", "Certificates"] {
            XCTAssertTrue(app.staticTexts[title].exists, "\(title) must be listed")
        }
    }

    @MainActor
    func testSourcesScreenOffersAnEntryPoint() {
        let app = Self.launchApplication()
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

    @MainActor
    func testSearchReachesTheWholeCatalog() {
        let app = Self.launchApplication()
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 60), "the tab bar must exist")
        let search = app.buttons["Search All"]
        XCTAssertTrue(search.waitForExistence(timeout: 20), "search must be one tap away")
        search.tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20), "the search sheet must offer a field")
        field.tap()
        field.typeText("sample")
        XCTAssertTrue(
            app.navigationBars["Search All"].waitForExistence(timeout: 20),
            "the search sheet must stay open while filtering"
        )
    }
}
