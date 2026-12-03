//
//  IZAnisetteClient.swift
//  IyanZignCore
//
//  Machine identity provider. Apple's authentication services reject a request
//  that arrives without a machine identifier and a matching one-time password,
//  and they answer a stale or reused identity with error -80045. The identifiers
//  are produced by a provisioning service; this client keeps a pool of servers,
//  rotates the entry point, quarantines a server that answers -80045, and opens a
//  brand-new TLS connection for every attempt so that throttling (HTTP 429)
//  never follows a pooled connection.
//

import Foundation

/// Machine identity headers required by Apple's authentication services.
public struct IZAnisetteData: Sendable, Equatable {
    /// `X-Apple-I-MD-M`, the machine identifier.
    public let machineIdentifier: String
    /// `X-Apple-I-MD`, the one-time password for the current request.
    public let oneTimePassword: String
    /// `X-Apple-I-MD-RINFO`, the routing information integer.
    public let routingInfo: Int
    /// `X-Apple-I-MD-LU`, the local user identifier.
    public let localUserIdentifier: String
    /// `X-Apple-I-Client-Time`, an ISO 8601 timestamp.
    public let clientTime: String
    /// `X-Apple-I-TimeZone`, the IANA zone identifier.
    public let timeZone: String
    /// `X-Apple-Locale`, the locale identifier.
    public let locale: String

    /// Render the identity as request headers.
    public func headers() -> [String: String] {
        [
            "X-Apple-I-MD": oneTimePassword,
            "X-Apple-I-MD-M": machineIdentifier,
            "X-Apple-I-MD-RINFO": String(routingInfo),
            "X-Apple-I-MD-LU": localUserIdentifier,
            "X-Apple-I-Client-Time": clientTime,
            "X-Apple-I-TimeZone": timeZone,
            "X-Apple-Locale": locale
        ]
    }

    /// Whether the identity is complete enough to authenticate a request.
    public var isUsable: Bool {
        !machineIdentifier.isEmpty && !oneTimePassword.isEmpty
    }
}

/// One endpoint's measured health.
public struct IZAnisetteBenchmark: Sendable, Equatable, Identifiable {
    /// Endpoint URL string.
    public var id: String { server.absoluteString }
    /// Benchmarked endpoint.
    public let server: URL
    /// Round trip in seconds, nil when the endpoint failed.
    public let latency: TimeInterval?
    /// Whether this endpoint produced a usable identity.
    public let isHealthy: Bool
    /// Failure detail, empty on success.
    public let detail: String

    public init(server: URL, latency: TimeInterval?, isHealthy: Bool, detail: String) {
        self.server = server
        self.latency = latency
        self.isHealthy = isHealthy
        self.detail = detail
    }
}

/// Multi-server machine identity provider.
public actor IZAnisetteClient {
    /// User agent Apple's daemon presents; services treat it as a native client.
    public static let userAgent = "com.apple.akd/1.0"
    /// Error code the authentication services return for a rejected identity.
    public static let invalidIdentityCode = "-80045"

    private struct ServerHealth: Sendable {
        var consecutiveFailures = 0
        var blockedUntil: Date?
    }

    private var servers: [URL]
    private var health: [String: ServerHealth] = [:]
    private var cursor = 0
    private var cached: IZAnisetteData?
    private var cacheExpiry: Date?
    private let transport: any IZHTTPTransport
    private let retry: IZRetryPolicy
    private let now: @Sendable () -> Date

    /// Create a client for the configured provisioning servers.
    public init(
        servers: [URL],
        transport: any IZHTTPTransport = IZURLSessionTransport(),
        retry: IZRetryPolicy = IZRetryPolicy(attempts: 2, baseDelay: .milliseconds(250)),
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.servers = servers
        self.transport = transport
        self.retry = retry
        self.now = clock
    }

    /// Replace the server pool, for example after the operator edits settings.
    public func update(servers: [URL]) {
        self.servers = servers
        health.removeAll()
        cursor = 0
        cached = nil
        cacheExpiry = nil
    }

    /// Fetch a complete machine identity, reusing a fresh cached copy.
    public func fetch() async throws -> IZAnisetteData {
        if let cached, let cacheExpiry, cacheExpiry > now() {
            return cached
        }
        guard !servers.isEmpty else {
            throw IZError.unsupported("no machine identity provisioner is configured")
        }
        let ordered = rotation()
        var lastError: Error = IZError.unsupported("no machine identity provisioner is configured")
        for server in ordered {
            do {
                let data = try await requestIdentity(from: server)
                guard data.isUsable else {
                    throw IZError.protocolViolation("provisioner returned an incomplete identity")
                }
                cached = data
                cacheExpiry = now().addingTimeInterval(90)
                markHealthy(server)
                return data
            } catch let error as IZError {
                lastError = error
                record(failure: error, on: server)
            } catch {
                lastError = IZError.transport(error.localizedDescription)
                record(failure: IZError.wrap(lastError, as: IZError.transport), on: server)
            }
        }
        throw IZError.wrap(lastError, as: IZError.authentication)
    }

    /// Fetch a machine identity over a dedicated WebSocket connection.
    ///
    /// A separate session per server prevents cookies, throttling, and challenge
    /// state from leaking across the pool. The request body and response schema
    /// match the HTTP endpoint.
    public func fetchOverWebSocket() async throws -> IZAnisetteData {
        if let cached, let cacheExpiry, cacheExpiry > now() {
            return cached
        }
        for server in rotation() {
            do {
                let data = try await requestIdentitySocket(from: server)
                guard data.isUsable else {
                    throw IZError.protocolViolation("provisioner returned an incomplete identity")
                }
                cached = data
                cacheExpiry = now().addingTimeInterval(90)
                markHealthy(server)
                return data
            } catch let error as IZError {
                record(failure: error, on: server)
            } catch {
                record(failure: .transport(error.localizedDescription), on: server)
            }
        }
        throw IZError.authentication("no WebSocket provisioner is reachable")
    }

    /// Measure every configured endpoint without sharing cached state.
    public func benchmark() async -> [IZAnisetteBenchmark] {
        var results: [IZAnisetteBenchmark] = []
        for server in servers {
            let clock = ContinuousClock()
            let start = clock.now
            do {
                let identity = try await requestIdentity(from: server)
                let elapsed = start.duration(to: clock.now)
                let seconds = Double(elapsed.components.seconds)
                    + Double(elapsed.components.attoseconds) / 1e18
                markHealthy(server)
                results.append(
                    IZAnisetteBenchmark(
                        server: server,
                        latency: seconds,
                        isHealthy: identity.isUsable,
                        detail: identity.isUsable ? "" : "incomplete identity"
                    )
                )
            } catch {
                let elapsed = start.duration(to: clock.now)
                let seconds = Double(elapsed.components.seconds)
                    + Double(elapsed.components.attoseconds) / 1e18
                let detail = IZDiagnostics.describe(error)
                record(failure: IZError.wrap(error, as: IZError.transport), on: server)
                results.append(
                    IZAnisetteBenchmark(
                        server: server,
                        latency: seconds,
                        isHealthy: false,
                        detail: detail
                    )
                )
            }
        }
        return results.sorted {
            switch ($0.latency, $1.latency) {
            case let (left?, right?): return left < right
            case (_?, nil): return true
            case (nil, _?): return false
            default: return $0.id < $1.id
            }
        }
    }

    /// Provision a session on the active server, as required by newer accounts.
    public func provision(organization: String, session: String) async throws {
        guard let server = rotation().first else {
            throw IZError.unsupported("no machine identity provisioner is configured")
        }
        let url = server.appendingPathComponent("v3").appendingPathComponent("provisioning_session")
        let body: [String: Any] = ["org_id": organization, "provisioning_session": session]
        let payload = try JSONSerialization.data(withJSONObject: body, options: [])
        // The request is built on the actor; the retry closure only carries the
        // immutable value and the sendable transport.
        let request = IZHTTPRequest(
            url: url,
            method: "POST",
            headers: requestHeaders(additional: ["Content-Type": "application/json"]),
            body: payload,
            timeout: 20
        )
        let transport = self.transport
        let response = try await retry.execute {
            try await transport.perform(request)
        }
        guard response.isSuccess else {
            throw error(for: response, server: server)
        }
    }

    // MARK: - Private

    private func requestIdentity(from server: URL) async throws -> IZAnisetteData {
        let url = server.appendingPathComponent("v3").appendingPathComponent("client_info")
        let request = IZHTTPRequest(
            url: url,
            method: "POST",
            headers: requestHeaders(additional: [
                "Content-Type": "application/json",
                "X-Apple-I-Request-Context": "akd"
            ]),
            body: Data("{}".utf8),
            timeout: 20
        )
        let transport = self.transport
        let response = try await retry.execute {
            try await transport.perform(request)
        }
        if response.status == 429 {
            throw IZError.transport("provisioner throttled the request with HTTP 429")
        }
        guard response.isSuccess else {
            throw error(for: response, server: server)
        }
        guard let object = try JSONSerialization.jsonObject(with: response.body) as? [String: Any] else {
            throw IZError.protocolViolation("provisioner returned a non-object payload")
        }
        return try identity(from: object)
    }

    private func requestIdentitySocket(from server: URL) async throws -> IZAnisetteData {
        guard var components = URLComponents(url: server, resolvingAgainstBaseURL: false) else {
            throw IZError.invalidInput("provisioner URL is malformed")
        }
        components.scheme = components.scheme == "https" ? "wss" : "ws"
        components.path = "/v3/client_info"
        guard let url = components.url else {
            throw IZError.invalidInput("provisioner WebSocket URL is malformed")
        }
        var request = URLRequest(url: url)
        for (field, value) in requestHeaders(additional: [
            "X-Apple-I-Request-Context": "akd"
        ]) {
            request.setValue(value, forHTTPHeaderField: field)
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        let session = URLSession(configuration: configuration)
        let socket = session.webSocketTask(with: request)
        socket.resume()
        defer {
            socket.cancel(with: .normalClosure, reason: nil)
            session.invalidateAndCancel()
        }
        try await socket.send(.string("{}"))
        let message = try await withThrowingTaskGroup(
            of: URLSessionWebSocketTask.Message.self
        ) { group -> URLSessionWebSocketTask.Message in
            group.addTask {
                try await socket.receive()
            }
            group.addTask {
                try await Task.sleep(for: .seconds(20))
                throw IZError.transport("provisioner WebSocket timed out")
            }
            guard let message = try await group.next() else {
                throw IZError.transport("provisioner WebSocket closed")
            }
            group.cancelAll()
            return message
        }
        let body: Data
        switch message {
        case .string(let text):
            body = Data(text.utf8)
        case .data(let data):
            body = data
        @unknown default:
            throw IZError.protocolViolation("provisioner WebSocket returned an unknown message")
        }
        guard let object = try JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            throw IZError.protocolViolation("provisioner returned a non-object payload")
        }
        return try identity(from: object)
    }

    private func identity(from object: [String: Any]) throws -> IZAnisetteData {
        func text(_ keys: [String]) -> String? {
            for key in keys {
                if let value = object[key] as? String, !value.isEmpty {
                    return value
                }
                if let value = object[key] as? NSNumber {
                    return value.stringValue
                }
            }
            return nil
        }
        guard let machine = text(["X-Apple-I-MD-M", "machineIdentifier", "machine_identifier"]) else {
            throw IZError.protocolViolation("provisioner response is missing the machine identifier")
        }
        guard let password = text(["X-Apple-I-MD", "oneTimePassword", "otp"]) else {
            throw IZError.protocolViolation("provisioner response is missing the one-time password")
        }
        let routing = Int(text(["X-Apple-I-MD-RINFO", "routingInfo"]) ?? "0") ?? 0
        let localUser = text(["X-Apple-I-MD-LU", "localUserID"]) ?? machine
        return IZAnisetteData(
            machineIdentifier: machine,
            oneTimePassword: password,
            routingInfo: routing,
            localUserIdentifier: localUser,
            clientTime: IZAnisetteClient.timestamp(now()),
            timeZone: TimeZone.current.identifier,
            locale: Locale.current.identifier
        )
    }

    private func requestHeaders(additional: [String: String]) -> [String: String] {
        var headers: [String: String] = [
            "User-Agent": Self.userAgent,
            "Accept": "application/json",
            "Connection": "close",
            "X-Apple-I-Client-Time": Self.timestamp(now()),
            "X-Apple-I-TimeZone": TimeZone.current.identifier,
            "X-Apple-Locale": Locale.current.identifier,
            "X-Apple-Client-App-Name": "IyanZign"
        ]
        for (key, value) in additional {
            headers[key] = value
        }
        return headers
    }

    private func error(for response: IZHTTPResponse, server: URL) -> IZError {
        let text = response.text
        if response.status == 429 {
            return .transport("provisioner \(server.host ?? "unknown") throttled the request")
        }
        if text.contains(Self.invalidIdentityCode) {
            return .authentication("provisioner rejected the identity with \(Self.invalidIdentityCode)")
        }
        return .authentication("provisioner answered HTTP \(response.status)")
    }

    private func rotation() -> [URL] {
        guard !servers.isEmpty else { return [] }
        let ordered = (0..<servers.count).map { servers[(cursor + $0) % servers.count] }
        cursor = (cursor + 1) % servers.count
        let reference = now()
        let usable = ordered.filter { server in
            guard let blocked = health[key(server)]?.blockedUntil else { return true }
            return blocked <= reference
        }
        return usable.isEmpty ? ordered : usable
    }

    private func record(failure: IZError, on server: URL) {
        var entry = health[key(server)] ?? ServerHealth()
        entry.consecutiveFailures += 1
        let isIdentityRejection = failure.detail.contains(Self.invalidIdentityCode)
        let isThrottling = failure.detail.contains("429")
        if isIdentityRejection || isThrottling || entry.consecutiveFailures >= 2 {
            let cooldown = min(900, 60 * entry.consecutiveFailures)
            entry.blockedUntil = now().addingTimeInterval(TimeInterval(cooldown))
        }
        health[key(server)] = entry
        IZDiagnostics.warning(
            "provisioner \(server.host ?? "unknown") failed (\(entry.consecutiveFailures) in a row)",
            category: .network
        )
    }

    private func markHealthy(_ server: URL) {
        health[key(server)] = ServerHealth()
    }

    private func key(_ server: URL) -> String {
        server.absoluteString
    }

    private static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }
}
