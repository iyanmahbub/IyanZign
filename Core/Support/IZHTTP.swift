//
//  IZHTTP.swift
//  IyanZignCore
//
//  HTTP boundary for the network engines. Every request uses an ephemeral
//  session with `Connection: close`, so a rate-limited or rejected conversation
//  never reuses a pooled TLS connection: a fresh handshake is what clears the
//  throttling that otherwise answers with HTTP 429.
//

import Foundation

/// One outbound HTTP request.
public struct IZHTTPRequest: Sendable {
    public var url: URL
    public var method: String
    public var headers: [String: String]
    public var body: Data?
    public var timeout: TimeInterval

    public init(
        url: URL,
        method: String = "GET",
        headers: [String: String] = [:],
        body: Data? = nil,
        timeout: TimeInterval = 30
    ) {
        self.url = url
        self.method = method
        self.headers = headers
        self.body = body
        self.timeout = timeout
    }
}

/// One inbound HTTP response.
public struct IZHTTPResponse: Sendable {
    public let status: Int
    public let headers: [String: String]
    public let body: Data

    public init(status: Int, headers: [String: String], body: Data) {
        self.status = status
        self.headers = headers
        self.body = body
    }

    /// Whether the status code is in the successful range.
    public var isSuccess: Bool {
        (200..<300).contains(status)
    }

    /// Decode the body as UTF-8 text for diagnostics.
    public var text: String {
        String(data: body, encoding: .utf8) ?? ""
    }
}

/// Transport abstraction so engines can be exercised without a network.
public protocol IZHTTPTransport: Sendable {
    func perform(_ request: IZHTTPRequest) async throws -> IZHTTPResponse
}

/// `URLSession` transport that never reuses a connection across attempts.
public struct IZURLSessionTransport: IZHTTPTransport {
    /// Optional client identity presented during the TLS handshake.
    private let p12Identity: IZTLSIdentity?

    public init(identity: IZTLSIdentity? = nil) {
        self.p12Identity = identity
    }

    public func perform(_ request: IZHTTPRequest) async throws -> IZHTTPResponse {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldUsePipelining = false
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = request.timeout
        configuration.timeoutIntervalForResource = max(request.timeout, 60)
        configuration.httpAdditionalHeaders = ["Connection": "close"]
        let delegate = p12Identity.map { IZSessionDelegate(identity: $0) }
        defer { delegate?.invalidate() }
        let session = URLSession(
            configuration: configuration,
            delegate: delegate,
            delegateQueue: nil
        )
        defer { session.invalidateAndCancel() }

        var urlRequest = URLRequest(url: request.url, timeoutInterval: request.timeout)
        urlRequest.httpMethod = request.method
        urlRequest.httpBody = request.body
        urlRequest.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        for (field, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: field)
        }
        if urlRequest.value(forHTTPHeaderField: "Connection") == nil {
            urlRequest.setValue("close", forHTTPHeaderField: "Connection")
        }

        do {
            let (data, response) = try await session.data(for: urlRequest)
            guard let http = response as? HTTPURLResponse else {
                throw IZError.transport("response is not HTTP for \(request.url.host ?? "unknown host")")
            }
            var fields: [String: String] = [:]
            for (key, value) in http.allHeaderFields {
                if let name = key as? String, let text = value as? String {
                    fields[name.lowercased()] = text
                }
            }
            return IZHTTPResponse(status: http.statusCode, headers: fields, body: data)
        } catch let error as IZError {
            throw error
        } catch {
            throw IZError.transport("\(request.method) \(request.url.absoluteString): \(error.localizedDescription)")
        }
    }
}

/// Client identity used by endpoints that require mutual TLS.
public struct IZTLSIdentity: @unchecked Sendable {
    /// Retained so the underlying `SecIdentity` stays alive for the session.
    public let identity: SecIdentity

    public init(identity: SecIdentity) {
        self.identity = identity
    }
}

private final class IZSessionDelegate: NSObject, URLSessionDelegate, @unchecked Sendable {
    private let identity: IZTLSIdentity

    init(identity: IZTLSIdentity) {
        self.identity = identity
    }

    func invalidate() {
        // Nothing is retained beyond the session lifetime.
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodClientCertificate else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        let credential = URLCredential(identity: identity.identity, certificates: nil, persistence: .none)
        completionHandler(.useCredential, credential)
    }
}

/// Retry policy shared by the network engines.
public struct IZRetryPolicy: Sendable {
    /// Maximum number of attempts, including the first one.
    public var attempts: Int
    /// Base delay between attempts, doubled on each failure.
    public var baseDelay: Duration

    public init(attempts: Int = 3, baseDelay: Duration = .milliseconds(400)) {
        self.attempts = attempts
        self.baseDelay = baseDelay
    }

    /// Execute an operation with exponential backoff on retryable failures.
    public func execute<T: Sendable>(_ operation: @Sendable () async throws -> T) async throws -> T {
        var delay = baseDelay
        var lastError: Error = IZError.transport("no attempt was made")
        for attempt in 1...max(1, attempts) {
            do {
                return try await operation()
            } catch let error as IZError where error.isRetryable && attempt < attempts {
                lastError = error
                try? await Task.sleep(for: delay)
                delay *= 2
            } catch {
                throw error
            }
        }
        throw lastError
    }
}
