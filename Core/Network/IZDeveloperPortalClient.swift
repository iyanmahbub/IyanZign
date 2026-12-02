//
//  IZDeveloperPortalClient.swift
//  IyanZignCore
//
//  Apple developer services client. Every call carries the authenticated session
//  cookie, the machine identity headers, and the caller's directory services
//  identifier; responses report failure either as a `resultCode` or an `errors`
//  array, which are mapped onto engine errors so the quota logic can react.
//

import Foundation

/// Authenticated developer account context.
public struct IZPortalCredentials: Sendable, Equatable {
    /// Apple ID used to sign in.
    public var appleID: String
    /// Directory services identifier, also used as the `clientId` query value.
    public var directoryServicesIdentifier: String
    /// Session cookie value for `myacinfo`.
    public var sessionToken: String
    /// Team the client operates on.
    public var teamIdentifier: String
    /// Display name of the team.
    public var teamName: String

    public init(
        appleID: String,
        directoryServicesIdentifier: String,
        sessionToken: String,
        teamIdentifier: String,
        teamName: String
    ) {
        self.appleID = appleID
        self.directoryServicesIdentifier = directoryServicesIdentifier
        self.sessionToken = sessionToken
        self.teamIdentifier = teamIdentifier
        self.teamName = teamName
    }
}

/// One developer team.
public struct IZPortalTeam: Sendable, Equatable, Codable {
    public let identifier: String
    public let name: String
}

/// One registered application identifier.
public struct IZPortalApplicationIdentifier: Sendable, Equatable, Codable {
    /// Server-side identifier used by the delete action.
    public let identifier: String
    /// Display name.
    public let name: String
    /// Bundle identifier without the team prefix.
    public let bundleIdentifier: String
}

/// One registered device.
public struct IZPortalDevice: Sendable, Equatable, Codable {
    public let identifier: String
    public let name: String
    public let deviceIdentifier: String
    public let status: String
}

/// Client for the developer services API.
public actor IZDeveloperPortalClient {
    /// Base path of the developer services API.
    public static let serviceBase = URL(string: "https://developerservices2.apple.com/services/QH65B2/")

    private var credentials: IZPortalCredentials
    private let anisette: IZAnisetteClient
    private let transport: any IZHTTPTransport

    /// Create a client bound to one authenticated session.
    public init(
        credentials: IZPortalCredentials,
        anisette: IZAnisetteClient,
        transport: any IZHTTPTransport = IZURLSessionTransport()
    ) {
        self.credentials = credentials
        self.anisette = anisette
        self.transport = transport
    }

    /// Replace the session after a fresh sign-in.
    public func update(credentials: IZPortalCredentials) {
        self.credentials = credentials
    }

    // MARK: - Teams

    /// Every team the account belongs to.
    public func listTeams() async throws -> [IZPortalTeam] {
        let reply = try await perform("ios/listTeams.action", body: [:])
        let teams = reply["teams"] as? [[String: Any]] ?? []
        return teams.compactMap { entry in
            guard let identifier = entry["teamId"] as? String else { return nil }
            return IZPortalTeam(identifier: identifier, name: entry["name"] as? String ?? identifier)
        }
    }

    // MARK: - Application identifiers

    /// Every application identifier owned by the team.
    public func listApplicationIdentifiers() async throws -> [IZPortalApplicationIdentifier] {
        let reply = try await perform("ios/listAppIds.action", body: [:])
        let entries = reply["appIds"] as? [[String: Any]] ?? []
        return entries.compactMap(parseApplicationIdentifier)
    }

    /// Register a new application identifier.
    public func addApplicationIdentifier(
        name: String,
        bundleIdentifier: String
    ) async throws -> IZPortalApplicationIdentifier {
        let body: [String: Any] = [
            "name": name,
            "identifier": bundleIdentifier,
            "entitlements": [
                "application-identifier": "\(credentials.teamIdentifier).\(bundleIdentifier)",
                "com.apple.developer.team-identifier": credentials.teamIdentifier
            ]
        ]
        let reply = try await perform("ios/addAppId.action", body: body)
        guard let entry = reply["appId"] as? [String: Any],
              let parsed = parseApplicationIdentifier(entry) else {
            throw IZError.protocolViolation("portal did not return the created application identifier")
        }
        return parsed
    }

    /// Delete an application identifier by its server-side identifier.
    public func deleteApplicationIdentifier(identifier: String) async throws {
        _ = try await perform("ios/deleteAppID.action", body: ["appIdId": identifier])
    }

    // MARK: - Devices

    /// Every device registered to the team.
    public func listDevices() async throws -> [IZPortalDevice] {
        let reply = try await perform("ios/listDevices.action", body: [:])
        let entries = reply["devices"] as? [[String: Any]] ?? []
        return entries.compactMap { entry in
            guard let identifier = entry["deviceId"] as? String,
                  let hardware = entry["deviceNumber"] as? String else { return nil }
            return IZPortalDevice(
                identifier: identifier,
                name: entry["name"] as? String ?? hardware,
                deviceIdentifier: hardware,
                status: entry["status"] as? String ?? "ENABLED"
            )
        }
    }

    /// Register a device, returning the existing entry when it is already known.
    public func registerDevice(name: String, udid: String) async throws -> IZPortalDevice {
        if let existing = try await listDevices().first(where: { $0.deviceIdentifier == udid }) {
            return existing
        }
        let body: [String: Any] = ["devices": [["deviceNumber": udid, "name": name]]]
        let reply = try await perform("ios/addDevice.action", body: body)
        let entries = reply["devices"] as? [[String: Any]] ?? []
        guard let entry = entries.first,
              let identifier = entry["deviceId"] as? String else {
            throw IZError.protocolViolation("portal did not return the registered device")
        }
        return IZPortalDevice(
            identifier: identifier,
            name: name,
            deviceIdentifier: udid,
            status: entry["status"] as? String ?? "ENABLED"
        )
    }

    // MARK: - Certificates and profiles

    /// Submit a certificate signing request and return the issued certificate.
    public func submitDevelopmentCertificate(csr: String) async throws -> Data {
        let body: [String: Any] = [
            "csrContent": csr,
            "machineId": credentials.directoryServicesIdentifier,
            "machineName": "IyanZign"
        ]
        let reply = try await perform("ios/addDevCert.action", body: body)
        for key in ["certificate", "certContent", "encodedCertificate"] {
            if let value = reply[key] as? String, let decoded = Data(base64Encoded: value) {
                return decoded
            }
        }
        throw IZError.protocolViolation("portal did not return an issued certificate")
    }

    /// Download a development provisioning profile for a bundle identifier.
    public func downloadProvisioningProfile(
        bundleIdentifier: String,
        deviceIdentifiers: [String]
    ) async throws -> Data {
        let body: [String: Any] = [
            "appIdId": bundleIdentifier,
            "deviceIds": deviceIdentifiers,
            "subPlatforms": ["iOS"]
        ]
        let reply = try await perform("ios/downloadTeamProvisioningProfile.action", body: body)
        guard let profile = reply["provisioningProfile"] as? [String: Any],
              let encoded = profile["encodedProfile"] as? String,
              let decoded = Data(base64Encoded: encoded) else {
            throw IZError.protocolViolation("portal did not return a provisioning profile")
        }
        return decoded
    }

    // MARK: - Transport

    private func parseApplicationIdentifier(_ entry: [String: Any]) -> IZPortalApplicationIdentifier? {
        guard let identifier = entry["appIdId"] as? String else { return nil }
        let prefixed = entry["identifier"] as? String ?? ""
        let bundle = prefixed.hasPrefix("\(credentials.teamIdentifier).")
            ? String(prefixed.dropFirst(credentials.teamIdentifier.count + 1))
            : prefixed
        return IZPortalApplicationIdentifier(
            identifier: identifier,
            name: entry["name"] as? String ?? bundle,
            bundleIdentifier: bundle
        )
    }

    private func perform(_ action: String, body: [String: Any]) async throws -> [String: Any] {
        guard let base = Self.serviceBase,
              var components = URLComponents(
                url: base.appendingPathComponent(action),
                resolvingAgainstBaseURL: false
            ) else {
            throw IZError.unsupported("developer services endpoint is unavailable")
        }
        components.queryItems = [
            URLQueryItem(name: "clientId", value: credentials.directoryServicesIdentifier)
        ]
        guard let url = components.url else {
            throw IZError.unsupported("developer services endpoint is unavailable")
        }
        let identity = try await anisette.fetch()
        var headers = identity.headers()
        headers["Accept"] = "application/json"
        headers["Content-Type"] = "application/json"
        headers["Connection"] = "close"
        headers["User-Agent"] = "IyanZign/1.0 (Macintosh; Intel Mac OS X 10_15_7)"
        headers["X-Apple-I-FD-Client-Info"] = clientInfoHeader()
        headers["Cookie"] = "myacinfo=\(credentials.sessionToken)"
        var payload = body
        payload["teamId"] = credentials.teamIdentifier
        let encoded = try JSONSerialization.data(withJSONObject: payload, options: [])
        let response = try await transport.perform(
            IZHTTPRequest(url: url, method: "POST", headers: headers, body: encoded, timeout: 45)
        )
        guard let object = try JSONSerialization.jsonObject(with: response.body) as? [String: Any] else {
            throw IZError.protocolViolation("portal answered HTTP \(response.status) without JSON")
        }
        try validate(response: response, object: object)
        return object
    }

    private func validate(response: IZHTTPResponse, object: [String: Any]) throws {
        if let errors = object["errors"] as? [[String: Any]], let first = errors.first {
            let code = first["code"] as? String ?? ""
            let message = first["message"] as? String ?? "unspecified failure"
            throw IZDeveloperPortalErrorMapper.error(
                code: Int(code) ?? response.status,
                message: message
            )
        }
        if let result = object["resultCode"] as? Int, result != 0 {
            let message = object["userString"] as? String ?? object["resultString"] as? String ?? "unspecified failure"
            throw IZDeveloperPortalErrorMapper.error(code: result, message: message)
        }
        if response.status == 401 || response.status == 403 {
            throw IZError.authentication("developer services rejected the session (HTTP \(response.status))")
        }
    }

    private func clientInfoHeader() -> String {
        let info: [String: String] = [
            "app-name": "IyanZign",
            "app-version": "1.0",
            "os-version": ProcessInfo.processInfo.operatingSystemVersionString,
            "device": "Macintosh"
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: info, options: []) else {
            return "{}"
        }
        return String(data: data, encoding: .utf8) ?? "{}"
    }
}

/// Maps developer services result codes onto engine errors.
public enum IZDeveloperPortalErrorMapper {
    /// Weekly application identifier limit for a free account.
    public static let weeklyIdentifierLimit = 9120
    /// Absolute application identifier limit for a free account.
    public static let identifierCeiling = 7460
    /// Device ceiling for a free account.
    public static let deviceCeiling = 9401

    /// Map a portal result code and message onto an engine error.
    public static func error(code: Int, message: String) -> IZError {
        switch code {
        case weeklyIdentifierLimit:
            return .quota("the account reached its weekly application identifier limit: \(message)")
        case identifierCeiling:
            return .quota("the account reached its application identifier limit: \(message)")
        case deviceCeiling:
            return .quota("the account reached its device limit: \(message)")
        default:
            return .authentication("portal error \(code): \(message)")
        }
    }
}
