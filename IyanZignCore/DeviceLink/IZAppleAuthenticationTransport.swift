//
//  IZAppleAuthenticationTransport.swift
//  IyanZignCore
//
//  Authenticated request construction and proof-of-work for the Apple account
//  sign-in flow. Declared as an extension so the client keeps one storage set.
//

import CryptoKit
import Foundation

extension IZAppleAuthenticationClient {
    private func post(
        path: String,
        body: [String: Any],
        widgetKey: String,
        hashcash: String?,
        state: inout State
    ) async throws -> IZHTTPResponse {
        guard let encoded = try? JSONSerialization.data(withJSONObject: body, options: []) else {
            throw IZError.invalidInput("the sign-in request could not be encoded")
        }
        var headers = try await requestHeaders(widgetKey: widgetKey, state: state)
        if let hashcash {
            headers["X-Apple-HC"] = hashcash
        }
        let request = IZHTTPRequest(
            url: url(path),
            method: "POST",
            headers: headers,
            body: encoded,
            timeout: 45
        )
        let response = try await transport.perform(request)
        absorb(response, into: &state)
        return response
    }

    private func send(
        path: String,
        method: String,
        body: [String: Any]?,
        widgetKey: String,
        state: inout State
    ) async throws -> IZHTTPResponse {
        var headers = try await requestHeaders(widgetKey: widgetKey, state: state)
        var encoded: Data?
        if let body {
            encoded = try JSONSerialization.data(withJSONObject: body, options: [])
            headers["Content-Type"] = "application/json"
        }
        let request = IZHTTPRequest(
            url: url(path),
            method: method,
            headers: headers,
            body: encoded,
            timeout: 45
        )
        let response = try await transport.perform(request)
        absorb(response, into: &state)
        return response
    }

    private func requestHeaders(widgetKey: String, state: State) async throws -> [String: String] {
        let identity = try await anisette.fetch()
        var headers = identity.headers()
        headers["Accept"] = "application/json, text/javascript"
        headers["Content-Type"] = "application/json"
        headers["X-Requested-With"] = "XMLHttpRequest"
        headers["X-Apple-Widget-Key"] = widgetKey
        headers["X-Apple-OAuth-Client-Id"] = widgetKey
        headers["Origin"] = "https://idmsa.apple.com"
        headers["Referer"] = "https://idmsa.apple.com/"
        headers["User-Agent"] = "IyanZign/1.0 (Macintosh; Intel Mac OS X 10_15_7)"
        for (name, value) in state.headers {
            headers[name] = value
        }
        if !state.cookies.isEmpty {
            headers["Cookie"] = state.cookies
                .sorted { $0.key < $1.key }
                .map { "\($0.key)=\($0.value)" }
                .joined(separator: "; ")
        }
        return headers
    }

    private func absorb(_ response: IZHTTPResponse, into state: inout State) {
        absorbHeaders(response, into: &state)
        absorbCookies(response, into: &state)
        absorbBody(response, into: &state)
    }

    /// Keep the session headers the following steps must resend.
    private func absorbHeaders(_ response: IZHTTPResponse, into state: inout State) {
        let carried = [
            "scnt",
            "x-apple-auth-attributes",
            "x-apple-id-session-id",
            "x-apple-session-token",
            "x-apple-id-account-country"
        ]
        for name in carried {
            if let value = response.headers[name], !value.isEmpty {
                state.headers[name] = value
            }
        }
        if let token = response.headers["x-apple-session-token"], !token.isEmpty {
            state.sessionToken = token
        }
        if let trust = response.headers["x-apple-twosv-trust-token"], !trust.isEmpty {
            state.trustToken = trust
        }
        if let country = response.headers["x-apple-id-account-country"] {
            state.accountCountry = country
        }
        if let sessionID = response.headers["x-apple-id-session-id"] {
            state.headers["x-apple-id-session-id"] = sessionID
        }
    }

    /// Apply the cookie header, treating an empty value as a deletion.
    private func absorbCookies(_ response: IZHTTPResponse, into state: inout State) {
        let fields = ["Set-Cookie": response.headers["set-cookie"] ?? ""]
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: fields, for: url(""))
        for cookie in cookies {
            if cookie.value.isEmpty {
                state.cookies.removeValue(forKey: cookie.name)
            } else {
                state.cookies[cookie.name] = cookie.value
            }
        }
    }

    /// Read the identifiers a JSON body may report, in string or numeric form.
    private func absorbBody(_ response: IZHTTPResponse, into state: inout State) {
        guard let object = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any] else {
            return
        }
        if let dsid = object["dsid"] as? String, !dsid.isEmpty {
            state.dsid = dsid
        } else if let dsid = object["dsid"] as? Int {
            state.dsid = String(dsid)
        } else if let dsid = object["directoryServicesIdentifier"] as? String {
            state.dsid = dsid
        }
        if let token = object["myacinfo"] as? String, !token.isEmpty {
            state.cookies["myacinfo"] = token
        }
    }

    private func makeSession(appleID: String, state: State) throws -> IZAppleSession {
        let token = state.sessionToken
            ?? state.cookies["myacinfo"]
            ?? ""
        guard !token.isEmpty else {
            throw IZError.authentication("the service did not return a session token")
        }
        return IZAppleSession(
            appleID: appleID,
            sessionToken: token,
            directoryServicesIdentifier: state.dsid ?? "",
            accountCountry: state.accountCountry,
            trustToken: state.trustToken,
            cookies: state.cookies,
            authHeaders: state.headers
        )
    }

    private func trustedPhones(
        pendingState: inout PendingState,
        widgetKey: String
    ) async throws -> [IZTrustedPhone]? {
        let response = try await send(
            path: "",
            method: "GET",
            body: nil,
            widgetKey: widgetKey,
            state: &pendingState.state
        )
        guard response.isSuccess else {
            return nil
        }
        guard let object = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any] else {
            return nil
        }
        return Self.findPhones(in: object)
    }

    private static func findPhones(in object: [String: Any]) -> [IZTrustedPhone]? {
        if let phones = object["trustedPhoneNumbers"] as? [[String: Any]] {
            return phones.compactMap(phone(from:))
        }
        if let verification = object["phoneNumberVerification"] as? [String: Any],
           let phones = verification["trustedPhoneNumbers"] as? [[String: Any]] {
            return phones.compactMap(phone(from:))
        }
        for value in object.values {
            if let nested = value as? [String: Any], let phones = findPhones(in: nested) {
                return phones
            }
        }
        return nil
    }

    private static func phone(from object: [String: Any]) -> IZTrustedPhone? {
        guard let id = object["id"] as? Int else {
            return nil
        }
        return IZTrustedPhone(
            id: id,
            numberWithDialCode: object["numberWithDialCode"] as? String
                ?? object["obfuscatedNumber"] as? String
                ?? "Phone \(id)",
            obfuscatedNumber: object["obfuscatedNumber"] as? String,
            pushMode: object["pushMode"] as? String,
            nonFTEU: object["nonFTEU"] as? Bool ?? false
        )
    }

    private func serverProof(in data: Data) -> Data? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let text = object["m2"] as? String else {
            return nil
        }
        return Data(base64Encoded: text)
    }

    private func serviceError(in object: [String: Any]) -> String? {
        for key in ["serviceErrors", "service_errors"] {
            if let errors = object[key] as? [[String: Any]], let first = errors.first {
                return first["message"] as? String
            }
        }
        return nil
    }

    private func failure(from response: IZHTTPResponse, fallback: String) -> IZError {
        let object = (try? JSONSerialization.jsonObject(with: response.body) as? [String: Any]) ?? [:]
        if let errors = object["serviceErrors"] as? [[String: Any]],
           let first = errors.first,
           let code = first["code"] as? Int,
           code == -20_209 {
            return .authentication("this Apple Account is locked; reset it before signing in")
        }
        return .authentication(serviceError(in: object) ?? fallback)
    }

    private func url(_ path: String) -> URL {
        guard let root = Self.serviceRoot else {
            return URL(fileURLWithPath: "/")
        }
        guard !path.isEmpty else {
            return root
        }
        if let query = path.firstIndex(of: "?") {
            let base = String(path[..<query])
            let suffix = String(path[query...])
            return URL(string: root.appendingPathComponent(base).absoluteString + suffix) ?? root
        }
        return root.appendingPathComponent(path)
    }

    // MARK: - Widget key and hashcash

    private func resolveWidgetKey() async throws -> String {
        if let widgetKey {
            return widgetKey
        }
        if let discovered = try? await discoverWidgetKey(), !discovered.isEmpty {
            widgetKey = discovered
            return discovered
        }
        let fallback = "auth-"
            + Data(SHA256.hash(data: Data(UUID().uuidString.utf8)))
            .prefix(16)
            .map { String(format: "%02x", $0) }
            .joined()
        widgetKey = fallback
        return fallback
    }

    private func discoverWidgetKey() async throws -> String? {
        guard let url = URL(string: "https://appstoreconnect.apple.com/logout") else {
            return nil
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        let delegate = IZRedirectBlocker()
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            return nil
        }
        let location = http.value(forHTTPHeaderField: "Location") ?? ""
        guard let components = URLComponents(string: location) else {
            return nil
        }
        return components.queryItems?.first { $0.name == "widgetKey" }?.value
    }

    private func fetchHashcash(widgetKey: String, state: inout State) async throws -> String? {
        let base = url("signin")
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            return nil
        }
        components.queryItems = [URLQueryItem(name: "widgetKey", value: widgetKey)]
        guard let challengeURL = components.url else {
            return nil
        }
        var headers = try await requestHeaders(widgetKey: widgetKey, state: state)
        headers["Accept"] = "text/html,application/xhtml+xml"
        let response = try await transport.perform(
            IZHTTPRequest(url: challengeURL, method: "GET", headers: headers, timeout: 30)
        )
        absorb(response, into: &state)
        guard let bitsText = response.headers["x-apple-hc-bits"],
              let bits = Int(bitsText),
              let challenge = response.headers["x-apple-hc-challenge"],
              bits > 0, bits <= 32 else {
            return nil
        }
        return Self.makeHashcash(bits: bits, challenge: challenge)
    }

    static func makeHashcash(bits: Int, challenge: String, date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMddHHmmss"
        let stamp = formatter.string(from: date)
        var counter = 0
        while counter < 50_000_000 {
            let candidate = "1:\(bits):\(stamp):\(challenge)::\(counter)"
            let digest = Data(Insecure.SHA1.hash(data: Data(candidate.utf8)))
            if leadingZeroBits(digest) >= bits {
                return candidate
            }
            counter += 1
        }
        return "1:\(bits):\(stamp):\(challenge)::0"
    }

    private static func leadingZeroBits(_ data: Data) -> Int {
        var count = 0
        for byte in data {
            if byte == 0 {
                count += 8
                continue
            }
            count += byte.leadingZeroBitCount
            break
        }
        return count
    }
}
