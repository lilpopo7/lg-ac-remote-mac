import Foundation

/// LG's official ThinQ Connect API (personal access token). Used for swing and timers,
/// and as a fallback for basic controls if the v2 API is unavailable. It cannot do Jet.
actor ThinQConnectClient {
    private static var base: String { "https://api-\(AppConfig.thinqConnectRegion).lgthinq.com/" }
    private static let apiKey = "v6GFvkweNo7DK7yD3ylIZ9w52aKBU0eJ7wLXkSR3"

    private let store = SharedStore.shared
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.httpCookieAcceptPolicy = .never
        session = URLSession(configuration: config)
    }

    func state() async throws -> [String: Any] {
        let id = try await deviceID()
        return try await call("GET", "devices/\(id)/state")
    }

    /// e.g. ["windDirection": ["rotateUpDown": true]]
    func control(_ body: [String: Any]) async throws {
        let id = try await deviceID()
        _ = try await call("POST", "devices/\(id)/control", body: body)
    }

    private func deviceID() async throws -> String {
        if let cached = store.officialDeviceID { return cached }
        let list = try await callAny("GET", "devices")
        guard let devices = list as? [[String: Any]] else { throw ThinQError.badResponse("device list") }
        let ac = devices.first { ($0["deviceInfo"] as? [String: Any])?["deviceType"] as? String == "DEVICE_AIR_CONDITIONER" } ?? devices.first
        guard let id = ac?["deviceId"] as? String else { throw ThinQError.deviceNotFound }
        store.officialDeviceID = id
        return id
    }

    private func call(_ method: String, _ path: String, body: [String: Any]? = nil) async throws -> [String: Any] {
        try await callAny(method, path, body: body) as? [String: Any] ?? [:]
    }

    private func callAny(_ method: String, _ path: String, body: [String: Any]? = nil) async throws -> Any {
        let pat = try CredentialStore.read(.pat)
        var req = URLRequest(url: URL(string: Self.base + path)!)
        req.httpMethod = method
        req.setValue("Bearer \(pat)", forHTTPHeaderField: "Authorization")
        req.setValue(AppConfig.country, forHTTPHeaderField: "x-country")
        req.setValue(Self.messageID(), forHTTPHeaderField: "x-message-id")
        req.setValue("ac-remote-mac", forHTTPHeaderField: "x-client-id")
        req.setValue(Self.apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue("OP", forHTTPHeaderField: "x-service-phase")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if method == "POST" { req.setValue("true", forHTTPHeaderField: "x-conditional-control") }
        if let body { req.httpBody = try JSONSerialization.data(withJSONObject: body) }

        let (data, response) = try await session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        if let error = json?["error"] as? [String: Any] {
            throw ThinQError.api(code: "\(error["code"] ?? status)", message: error["message"] as? String ?? "")
        }
        guard (200..<300).contains(status), let json else { throw ThinQError.http(status, "official \(path)") }
        return json["response"] ?? [:]
    }

    /// base64url of 16 random bytes without padding (22 characters).
    private static func messageID() -> String {
        let u = UUID().uuid
        let bytes = [u.0, u.1, u.2, u.3, u.4, u.5, u.6, u.7, u.8, u.9, u.10, u.11, u.12, u.13, u.14, u.15]
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
