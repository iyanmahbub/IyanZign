//
//  IZVirtualRuntime.swift
//  IyanZignCore
//
//  Virtual application runtime. An application installed here keeps its own
//  bundle, its own data container, its own keychain access group, and its own
//  defaults suite, so two copies of the same identifier (or a second account of
//  the same service) run side by side without touching each other. The runtime
//  never needs a system-wide installation slot, which is what lets a free account
//  run more than three applications.
//

import Darwin
import Foundation

/// One application managed by the virtual runtime.
public struct IZVirtualApp: Codable, Sendable, Equatable, Identifiable {
    /// Stable identifier of the virtual installation.
    public var id: UUID
    /// Identifier declared by the package.
    public var sourceBundleIdentifier: String
    /// Identifier the runtime presents for this installation.
    public var bundleIdentifier: String
    /// Display name shown in the library.
    public var displayName: String
    /// Directory that holds the application bundle, relative to the runtime root.
    public var bundlePath: String
    /// Directory that holds the data container, relative to the runtime root.
    public var containerPath: String
    /// Payload library loaded before the application starts, when one is installed.
    public var payloadLibrary: String?
    /// Moment the installation completed.
    public var installedAt: Date

    /// Create a runtime record.
    public init(
        id: UUID = UUID(),
        sourceBundleIdentifier: String,
        bundleIdentifier: String,
        displayName: String,
        bundlePath: String,
        containerPath: String,
        payloadLibrary: String? = nil,
        installedAt: Date = Date()
    ) {
        self.id = id
        self.sourceBundleIdentifier = sourceBundleIdentifier
        self.bundleIdentifier = bundleIdentifier
        self.displayName = displayName
        self.bundlePath = bundlePath
        self.containerPath = containerPath
        self.payloadLibrary = payloadLibrary
        self.installedAt = installedAt
    }
}

/// Plan describing how to start an application inside the runtime.
public struct IZVirtualLaunchPlan: Sendable, Equatable {
    /// Bundle directory.
    public let bundleURL: URL
    /// Data container directory.
    public let containerURL: URL
    /// Defaults suite that isolates the installation.
    public let defaultsSuite: String
    /// Keychain access group that isolates the installation.
    public let keychainAccessGroup: String
    /// Payload library opened before the bundle loads, when one is installed.
    public let payloadURL: URL?
    /// Environment additions handed to the loader.
    public let environment: [String: String]
}

/// Installs, isolates, and launches applications without a system slot.
public actor IZVirtualRuntime {
    /// Runtime layout.
    public struct Configuration: Sendable {
        /// Root directory that holds applications and containers.
        public var root: URL
        /// Prefix of the virtual bundle identifiers.
        public var identifierPrefix: String
        /// Suffix used for keychain access groups.
        public var keychainGroupSuffix: String

        public init(
            root: URL,
            identifierPrefix: String = "com.iyanzign.virtual",
            keychainGroupSuffix: String = "com.iyanzign.virtual"
        ) {
            self.root = root
            self.identifierPrefix = identifierPrefix
            self.keychainGroupSuffix = keychainGroupSuffix
        }
    }

    private let configuration: Configuration
    private let fileManager: FileManager
    private var ledger: [IZVirtualApp]

    /// Create a runtime rooted at `configuration.root`.
    public init(configuration: Configuration, fileManager: FileManager = .default) {
        self.configuration = configuration
        self.fileManager = fileManager
        self.ledger = []
    }

    /// Applications currently installed in the runtime.
    public func installedApplications() -> [IZVirtualApp] {
        ledger.sorted { $0.installedAt > $1.installedAt }
    }

    /// Install a package and return its virtual record.
    public func install(
        package: URL,
        payloadLibrary: URL? = nil,
        displayName: String? = nil
    ) throws -> IZVirtualApp {
        let unpacked = try unpack(package)
        defer { try? fileManager.removeItem(at: unpacked.staging) }
        let facts = try IZBundleFacts(bundle: unpacked.bundle)
        let copyNumber = ledger.filter { $0.sourceBundleIdentifier == facts.bundleIdentifier }.count + 1
        let virtualIdentifier = Self.virtualIdentifier(
            for: facts.bundleIdentifier,
            copy: copyNumber,
            prefix: configuration.identifierPrefix
        )
        let applicationDirectory = configuration.root
            .appendingPathComponent("Applications")
            .appendingPathComponent(virtualIdentifier)
        let bundlePath = applicationDirectory.appendingPathComponent("Payload/\(facts.executable).app")
        let container = configuration.root
            .appendingPathComponent("Containers/Data/Application")
            .appendingPathComponent(UUID().uuidString)

        try fileManager.createDirectory(at: container, withIntermediateDirectories: true)
        try fileManager.createDirectory(
            at: bundlePath.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try fileManager.moveItem(at: unpacked.bundle, to: bundlePath)
        let name = displayName ?? facts.displayName + (copyNumber > 1 ? " (\(copyNumber))" : "")
        try IZBundleRewriter.rewrite(
            bundle: bundlePath,
            bundleIdentifier: virtualIdentifier,
            displayName: name
        )
        var payloadName: String?
        if let payloadLibrary {
            let frameworks = bundlePath.appendingPathComponent(IZTweakInjector.frameworksDirectory)
            try fileManager.createDirectory(at: frameworks, withIntermediateDirectories: true)
            let destination = frameworks.appendingPathComponent(payloadLibrary.lastPathComponent)
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.copyItem(at: payloadLibrary, to: destination)
            payloadName = destination.lastPathComponent
        }
        let app = IZVirtualApp(
            id: UUID(),
            sourceBundleIdentifier: facts.bundleIdentifier,
            bundleIdentifier: virtualIdentifier,
            displayName: name,
            bundlePath: relative(bundlePath),
            containerPath: relative(container),
            payloadLibrary: payloadName,
            installedAt: Date()
        )
        ledger.append(app)
        try persistLedger()
        return app
    }

    /// Clone an installed application into a fresh identifier and data container.
    public func clone(
        _ app: IZVirtualApp,
        displayName: String? = nil,
        copyContainer: Bool = false
    ) throws -> IZVirtualApp {
        let sourceBundle = configuration.root.appendingPathComponent(app.bundlePath)
        guard fileManager.fileExists(atPath: sourceBundle.path) else {
            throw IZError.notFound("bundle for \(app.displayName) is gone")
        }
        let copyNumber = ledger.filter {
            $0.sourceBundleIdentifier == app.sourceBundleIdentifier
        }.count + 1
        let virtualIdentifier = Self.virtualIdentifier(
            for: app.sourceBundleIdentifier,
            copy: copyNumber,
            prefix: configuration.identifierPrefix
        )
        let applicationDirectory = configuration.root
            .appendingPathComponent("Applications")
            .appendingPathComponent(virtualIdentifier)
        let destinationBundle = applicationDirectory
            .appendingPathComponent("Payload")
            .appendingPathComponent(sourceBundle.lastPathComponent)
        let destinationContainer = configuration.root
            .appendingPathComponent("Containers/Data/Application")
            .appendingPathComponent(UUID().uuidString)
        try fileManager.createDirectory(
            at: destinationBundle.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try fileManager.copyItem(at: sourceBundle, to: destinationBundle)
        try copyContainerData(
            from: app,
            copying: copyContainer,
            into: destinationContainer
        )
        let name = displayName ?? app.displayName + " (\(copyNumber))"
        try IZBundleRewriter.rewrite(
            bundle: destinationBundle,
            bundleIdentifier: virtualIdentifier,
            displayName: name
        )
        let clone = IZVirtualApp(
            id: UUID(),
            sourceBundleIdentifier: app.sourceBundleIdentifier,
            bundleIdentifier: virtualIdentifier,
            displayName: name,
            bundlePath: relative(destinationBundle),
            containerPath: relative(destinationContainer),
            payloadLibrary: app.payloadLibrary,
            installedAt: Date()
        )
        ledger.append(clone)
        try persistLedger()
        return clone
    }

    /// Give a clone its own data container, optionally seeded with the original.
    private func copyContainerData(
        from app: IZVirtualApp,
        copying: Bool,
        into destination: URL
    ) throws {
        guard copying else {
            try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
            return
        }
        let source = configuration.root.appendingPathComponent(app.containerPath)
        guard fileManager.fileExists(atPath: source.path) else {
            try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
            return
        }
        try fileManager.copyItem(at: source, to: destination)
    }

    /// Remove an application and its data container.
    public func remove(_ app: IZVirtualApp) throws {
        let bundle = configuration.root.appendingPathComponent(app.bundlePath)
        let container = configuration.root.appendingPathComponent(app.containerPath)
        let directories = [bundle.deletingLastPathComponent(), container]
        for directory in directories where fileManager.fileExists(atPath: directory.path) {
            try fileManager.removeItem(at: directory)
        }
        ledger.removeAll { $0.id == app.id }
        try persistLedger()
    }

    /// Describe how the runtime starts `app`.
    public func launchPlan(for app: IZVirtualApp) throws -> IZVirtualLaunchPlan {
        let bundle = configuration.root.appendingPathComponent(app.bundlePath)
        guard fileManager.fileExists(atPath: bundle.path) else {
            throw IZError.notFound("bundle for \(app.displayName) is gone")
        }
        let container = configuration.root.appendingPathComponent(app.containerPath)
        try fileManager.createDirectory(at: container, withIntermediateDirectories: true)
        var environment = [
            "HOME": container.path,
            "TMPDIR": container.appendingPathComponent("tmp").path,
            "CFFIXED_USER_HOME": container.path
        ]
        var payloadURL: URL?
        if let payload = app.payloadLibrary {
            let candidate = bundle
                .appendingPathComponent(IZTweakInjector.frameworksDirectory)
                .appendingPathComponent(payload)
            if fileManager.fileExists(atPath: candidate.path) {
                payloadURL = candidate
                environment["DYLD_INSERT_LIBRARIES"] = candidate.path
            }
        }
        try fileManager.createDirectory(
            at: container.appendingPathComponent("tmp"),
            withIntermediateDirectories: true
        )
        return IZVirtualLaunchPlan(
            bundleURL: bundle,
            containerURL: container,
            defaultsSuite: IZDefaultsSandbox.suiteName(for: app),
            keychainAccessGroup: IZKeychainSandbox.accessGroup(
                for: app,
                suffix: configuration.keychainGroupSuffix
            ),
            payloadURL: payloadURL,
            environment: environment
        )
    }

    /// Open the payload library of `app` inside the running process.
    ///
    /// The runtime refuses to load a library whose bundle is missing, so a failed
    /// launch never leaves a partially mapped image behind.
    public func loadPayload(of app: IZVirtualApp) throws -> String? {
        let plan = try launchPlan(for: app)
        guard let payloadURL = plan.payloadURL else { return nil }
        guard dlopen(payloadURL.path, RTLD_NOW | RTLD_GLOBAL) != nil else {
            var reason = "the dynamic loader reported no reason"
            if let message = dlerror() {
                reason = String(cString: message)
            }
            throw IZError.runtime("payload of \(app.displayName) could not be loaded: \(reason)")
        }
        return payloadURL.path
    }

    // MARK: - Private

    private struct Unpacked {
        let staging: URL
        let bundle: URL
    }

    private func unpack(_ package: URL) throws -> Unpacked {
        let staging = configuration.root
            .appendingPathComponent("Staging")
            .appendingPathComponent(UUID().uuidString)
        let data: Data
        do {
            data = try Data(contentsOf: package)
        } catch {
            throw IZError.io("package \(package.lastPathComponent) could not be read")
        }
        try IZArchive.extractAll(data, to: staging)
        let payload = staging.appendingPathComponent("Payload")
        let entries = try fileManager.contentsOfDirectory(at: payload, includingPropertiesForKeys: nil)
        guard let bundle = entries.first(where: { $0.pathExtension == "app" }) else {
            throw IZError.runtime("package has no application bundle")
        }
        return Unpacked(staging: staging, bundle: bundle)
    }

    private func relative(_ url: URL) -> String {
        url.standardizedFileURL.path.replacingOccurrences(
            of: configuration.root.standardizedFileURL.path + "/",
            with: ""
        )
    }

    private func persistLedger() throws {
        let ledgerURL = configuration.root.appendingPathComponent("runtime-ledger.json")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try fileManager.createDirectory(at: configuration.root, withIntermediateDirectories: true)
            try encoder.encode(ledger).write(to: ledgerURL, options: .atomic)
        } catch {
            throw IZError.io("runtime ledger could not be written")
        }
    }

    /// Build a reverse-domain identifier that stays inside the product namespace.
    static func virtualIdentifier(for identifier: String, copy: Int, prefix: String) -> String {
        let slug = identifier.map { character -> Character in
            character.isLetter || character.isNumber ? character : "-"
        }
        let trimmed = String(slug).lowercased()
        return copy <= 1 ? "\(prefix).\(trimmed)" : "\(prefix).\(trimmed).\(copy)"
    }
}
