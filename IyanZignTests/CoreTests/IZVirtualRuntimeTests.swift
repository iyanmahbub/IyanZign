//
//  IZVirtualRuntimeTests.swift
//  IyanZignTests
//
//  Virtual runtime behaviour: identifier rewriting, side-by-side copies of one
//  application, isolated containers and defaults, and removal.
//

import Foundation
import IyanZignCore
import XCTest

final class IZVirtualRuntimeTests: XCTestCase {
    func testInstallRewritesIdentityAndIsolatesContainer() async throws {
        let root = try IZTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let package = try IZTestSupport.makePackage(in: root)
        let runtime = IZVirtualRuntime(configuration: IZVirtualRuntime.Configuration(root: root))
        let app = try await runtime.install(package: package)
        XCTAssertEqual(app.sourceBundleIdentifier, "com.iyanzign.sample", "the source identifier must be kept")
        XCTAssertEqual(
            app.bundleIdentifier,
            "com.iyanzign.virtual.com-iyanzign-sample",
            "the virtual identifier must be namespaced"
        )
        let bundle = root.appendingPathComponent(app.bundlePath)
        let facts = try IZBundleFacts(bundle: bundle)
        XCTAssertEqual(facts.bundleIdentifier, app.bundleIdentifier, "the bundle must present the virtual identifier")
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: root.appendingPathComponent(app.containerPath).path),
            "a data container must be created"
        )
        let plan = try await runtime.launchPlan(for: app)
        XCTAssertEqual(plan.bundleURL.standardizedFileURL, bundle.standardizedFileURL, "the plan must use the bundle")
        XCTAssertTrue(plan.defaultsSuite.hasPrefix("com.iyanzign.virtual.defaults."), "the suite must be isolated")
        XCTAssertTrue(plan.keychainAccessGroup.contains("com.iyanzign"), "the access group must be namespaced")
        XCTAssertEqual(plan.environment["HOME"], plan.containerURL.path, "the container must become the home directory")
    }

    func testSecondCopyReceivesItsOwnIdentifierAndName() async throws {
        let root = try IZTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let package = try IZTestSupport.makePackage(in: root)
        let runtime = IZVirtualRuntime(configuration: IZVirtualRuntime.Configuration(root: root))
        let first = try await runtime.install(package: package)
        let second = try await runtime.install(package: package)
        XCTAssertNotEqual(first.bundleIdentifier, second.bundleIdentifier, "copies must have distinct identifiers")
        XCTAssertEqual(
            second.bundleIdentifier,
            "com.iyanzign.virtual.com-iyanzign-sample.2",
            "the copy index must be appended"
        )
        XCTAssertTrue(second.displayName.contains("(2)"), "the second copy must be labelled")
        let installed = await runtime.installedApplications()
        XCTAssertEqual(installed.count, 2, "both copies must be listed")
    }

    func testCloneCreatesAnIsolatedCopyAndKeepsTheOriginal() async throws {
        let root = try IZTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let package = try IZTestSupport.makePackage(in: root)
        let runtime = IZVirtualRuntime(configuration: IZVirtualRuntime.Configuration(root: root))
        let original = try await runtime.install(package: package)
        let clone = try await runtime.clone(original, displayName: "Work Copy", copyContainer: false)
        XCTAssertNotEqual(clone.id, original.id, "a clone is its own record")
        XCTAssertNotEqual(
            clone.bundleIdentifier,
            original.bundleIdentifier,
            "a clone must not share the identifier of the application it came from"
        )
        XCTAssertEqual(clone.displayName, "Work Copy", "the requested name is kept")
        XCTAssertEqual(
            clone.sourceBundleIdentifier,
            original.sourceBundleIdentifier,
            "both copies point at the same source identity"
        )
        XCTAssertNotEqual(
            clone.bundlePath,
            original.bundlePath,
            "a clone must live in its own bundle directory"
        )
        let cloneBundle = root.appendingPathComponent(clone.bundlePath)
        let facts = try IZBundleFacts(bundle: cloneBundle)
        XCTAssertEqual(facts.bundleIdentifier, clone.bundleIdentifier, "the copy must present its own identifier")
        XCTAssertEqual(facts.displayName, "Work Copy", "the copy must present the requested name")
        let installed = await runtime.installedApplications()
        XCTAssertEqual(installed.count, 2, "the original stays installed next to its clone")
    }

    func testRemoveDeletesBundleAndContainer() async throws {
        let root = try IZTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let package = try IZTestSupport.makePackage(in: root)
        let runtime = IZVirtualRuntime(configuration: IZVirtualRuntime.Configuration(root: root))
        let app = try await runtime.install(package: package)
        try await runtime.remove(app)
        let installed = await runtime.installedApplications()
        XCTAssertTrue(installed.isEmpty, "the library must be empty after removal")
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: root.appendingPathComponent(app.containerPath).path),
            "the container must be removed"
        )
    }

    func testBundleRewriterPrefixesURLSchemes() throws {
        let root = try IZTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let bundle = try IZTestSupport.makeBundle(in: root)
        try IZBundleRewriter.rewrite(
            bundle: bundle,
            bundleIdentifier: "com.iyanzign.virtual.sample",
            displayName: "Sample (2)"
        )
        let facts = try IZBundleFacts(bundle: bundle)
        XCTAssertEqual(facts.displayName, "Sample (2)", "the display name must be rewritten")
        XCTAssertEqual(facts.urlSchemes, ["iyanzign-virtual-sample"], "the scheme must be namespaced")
    }

    func testDefaultsMigrationSkipsExistingValues() throws {
        let app = IZVirtualApp(
            id: UUID(),
            sourceBundleIdentifier: "com.iyanzign.sample",
            bundleIdentifier: "com.iyanzign.virtual.sample",
            displayName: "Sample",
            bundlePath: "Applications/sample",
            containerPath: "Containers/sample",
            payloadLibrary: nil,
            installedAt: Date()
        )
        let suite = IZDefaultsSandbox.suiteName(for: app)
        UserDefaults.standard.removePersistentDomain(forName: suite)
        defer { IZDefaultsSandbox.purge(app) }
        let source = try unwrap(UserDefaults(suiteName: "com.iyanzign.tests.source"), "the source suite must exist")
        source.set("first", forKey: "IZTestValue")
        _ = IZDefaultsSandbox.migrate(domain: "com.iyanzign.tests.source", to: app, defaults: source)
        let destination = try unwrap(UserDefaults(suiteName: suite), "the destination suite must exist")
        XCTAssertEqual(destination.string(forKey: "IZTestValue"), "first", "a value must be migrated")
        source.set("second", forKey: "IZTestValue")
        _ = IZDefaultsSandbox.migrate(domain: "com.iyanzign.tests.source", to: app, defaults: source)
        XCTAssertEqual(destination.string(forKey: "IZTestValue"), "first", "an existing value must be kept")
        UserDefaults.standard.removePersistentDomain(forName: "com.iyanzign.tests.source")
    }

    func testKeychainSandboxNamespacesAccessGroups() {
        let app = IZVirtualApp(
            id: UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE") ?? UUID(),
            sourceBundleIdentifier: "com.iyanzign.sample",
            bundleIdentifier: "com.iyanzign.virtual.sample",
            displayName: "Sample",
            bundlePath: "Applications/sample",
            containerPath: "Containers/sample",
            payloadLibrary: nil,
            installedAt: Date()
        )
        let group = IZKeychainSandbox.accessGroup(for: app, suffix: "com.iyanzign.virtual")
        XCTAssertEqual(
            group,
            "com.iyanzign.virtual.aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee",
            "the group must use the installation identifier"
        )
        let entitlements = IZKeychainSandbox.isolatedEntitlements(
            ["keychain-access-groups": ["TEAM.com.iyanzign.sample"]],
            app: app,
            suffix: "com.iyanzign.virtual"
        )
        let groups = entitlements["keychain-access-groups"] as? [String] ?? []
        XCTAssertEqual(groups.first, group, "the isolated group must come first")
        XCTAssertTrue(groups.contains("TEAM.com.iyanzign.sample"), "the original group must be preserved")
    }
}
