import Foundation
import CryptoKit

enum ThinQError: LocalizedError {
    case http(Int, String)
    case api(code: String, message: String)
    case badResponse(String)
    case deviceNotFound
    case tokenRefreshFailed(String)

    var errorDescription: String? {
        switch self {
        case .http(let code, let where_): return "LG server error \(code) (\(where_))."
        case .api(let code, let message):
            switch code {
            case "0106": return "The AC isn't connected to LG's servers right now."
            case "0111": return "The AC took too long to answer. Try again."
            default: return message.isEmpty ? "LG returned error \(code)." : "LG error \(code): \(message)"
            }
        case .badResponse(let what): return "Unexpected reply from LG (\(what))."
        case .deviceNotFound: return "Couldn't find the air conditioner on this LG account."
        case .tokenRefreshFailed(let detail): return "LG sign-in expired or failed (\(detail)). Run the LG login helper again."
        }
    }
}

/// Request signing used by LG's account (EMP/OAuth) servers.
enum LGSigning {
    static func hmacSHA1Base64(_ message: String, secret: String) -> String {
        let mac = HMAC<Insecure.SHA1>.authenticationCode(for: Data(message.utf8), using: SymmetricKey(data: Data(secret.utf8)))
        return Data(mac).base64EncodedString()
    }

    static func rfc2822(_ date: Date = .now) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss '+0000'"
        return f.string(from: date)
    }

    static func formEncode(_ pairs: [(String, String)]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s }
        return pairs.map { "\(enc($0.0))=\(enc($0.1))" }.joined(separator: "&")
    }
}

/// The ThinQ v2 API used by LG's own ThinQ app. Unofficial, but it's the only one that can switch Jet on.
actor ThinQV2Client {
    private static let gatewayURL = URL(string: "https://route.lgthinq.com:46030/v1/service/application/gateway-uri")!
    private static let apiKey = "VGhpblEyLjAgU0VSVklDRQ=="
    private static let defaultClientID = "c713ea8e50f657534ff8b9d373dfebfc2ed70b88285c26b8ade49868c0b164d9"
    private static let oauthClientID = "LGAO221A02"
    private static let oauthSecret = "c053c2a6ddeb7ad97cb0eed0dcb31cf8"
    private static let applicationKey = "6V1V8H2BN5P9ZQGOI5DAQ92YZBDO3EK9"
    private static var oauthBase: String { "https://\(AppConfig.country.lowercased()).lgeapi.com/" }

    struct Snapshot: Sendable {
        var values: [String: Double]
        var online: Bool
        var alias: String?
    }

    private let store = SharedStore.shared
    private let session: URLSession
    private var accessToken: String?
    private var tokenExpiry = Date.distantPast

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.httpCookieAcceptPolicy = .never
        session = URLSession(configuration: config)
    }

    // MARK: Public

    func snapshot() async throws -> Snapshot {
        let id = try await deviceID()
        let result = try await call("GET", "service/devices/\(id)")
        guard let snap = result["snapshot"] as? [String: Any] else { throw ThinQError.badResponse("no snapshot") }
        var values: [String: Double] = [:]
        for (key, value) in snap {
            if let n = value as? NSNumber { values[key] = n.doubleValue }
        }
        return Snapshot(values: values, online: result["online"] as? Bool ?? true, alias: result["alias"] as? String)
    }

    /// Sends one `basicCtrl` command, e.g. ("airState.wMode.jet", 1).
    func control(_ dataKey: String, _ value: Double, command: String = "Set") async throws {
        let id = try await deviceID()
        let dataValue: Any = value == value.rounded() ? Int(value) : value
        let body: [String: Any] = ["ctrlKey": "basicCtrl", "command": command, "dataKey": dataKey, "dataValue": dataValue]
        _ = try await call("POST", "service/devices/\(id)/control-sync", body: body)
    }

    // MARK: Auth

    private func baseURL() async throws -> String {
        if let cached = store.v2BaseURL { return cached }
        var req = URLRequest(url: Self.gatewayURL)
        for (k, v) in headers(authenticated: false) { req.setValue(v, forHTTPHeaderField: k) }
        let json = try await fetchJSON(req, label: "gateway")
        guard let result = json["result"] as? [String: Any], let uri = result["thinq2Uri"] as? String else {
            throw ThinQError.badResponse("gateway \(json["resultCode"] as? String ?? "")")
        }
        store.v2BaseURL = uri
        return uri
    }

    private func ensureToken() async throws {
        if accessToken != nil, tokenExpiry > Date().addingTimeInterval(60), store.v2UserNumber != nil { return }
        let refresh = try CredentialStore.read(.refreshToken)
        let body = LGSigning.formEncode([("grant_type", "refresh_token"), ("refresh_token", refresh)])
        let ts = LGSigning.rfc2822()
        var req = URLRequest(url: URL(string: Self.oauthBase + "oauth/1.0/oauth2/token")!)
        req.httpMethod = "POST"
        req.httpBody = Data(body.utf8)
        req.setValue("ADR", forHTTPHeaderField: "x-lge-app-os")
        req.setValue(Self.oauthClientID, forHTTPHeaderField: "x-lge-appkey")
        req.setValue(LGSigning.hmacSHA1Base64("/oauth/1.0/oauth2/token?\(body)\n\(ts)", secret: Self.oauthSecret), forHTTPHeaderField: "x-lge-oauth-signature")
        req.setValue(ts, forHTTPHeaderField: "x-lge-oauth-date")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let json: [String: Any]
        do { json = try await fetchJSON(req, label: "token") } catch { throw ThinQError.tokenRefreshFailed(error.localizedDescription) }
        guard let token = json["access_token"] as? String else {
            let detail = (json["error"] as? [String: Any])?["message"] as? String ?? json["message"] as? String ?? "no access token"
            throw ThinQError.tokenRefreshFailed(detail)
        }
        let expiresIn = (json["expires_in"] as? NSNumber)?.doubleValue ?? Double(json["expires_in"] as? String ?? "") ?? 3600
        accessToken = token
        tokenExpiry = Date().addingTimeInterval(expiresIn)
        if store.v2UserNumber == nil { store.v2UserNumber = try await userNumber(token: token) }
    }

    private func userNumber(token: String) async throws -> String {
        let ts = LGSigning.rfc2822()
        var req = URLRequest(url: URL(string: Self.oauthBase + "users/profile")!)
        let h: [String: String] = [
            "Accept": "application/json", "Authorization": "Bearer \(token)", "X-Lge-Svccode": "SVC202",
            "X-Application-Key": Self.applicationKey, "lgemp-x-app-key": Self.oauthClientID, "X-Device-Type": "M01",
            "X-Device-Platform": "ADR", "x-lge-oauth-date": ts,
            "x-lge-oauth-signature": LGSigning.hmacSHA1Base64("/users/profile\n\(ts)", secret: Self.oauthSecret),
        ]
        for (k, v) in h { req.setValue(v, forHTTPHeaderField: k) }
        let json = try await fetchJSON(req, label: "profile")
        guard let account = json["account"] as? [String: Any], let number = account["userNo"] as? String else {
            throw ThinQError.badResponse("profile")
        }
        return number
    }

    private func deviceID() async throws -> String {
        if let cached = store.v2DeviceID { return cached }
        let homes = try await call("GET", "service/homes")
        let items = homes["item"] as? [[String: Any]] ?? []
        for home in items {
            guard let homeID = home["homeId"] as? String else { continue }
            let detail = try await call("GET", "service/homes/\(homeID)")
            for device in detail["devices"] as? [[String: Any]] ?? [] {
                let type = (device["deviceType"] as? NSNumber)?.intValue
                let model = device["modelName"] as? String ?? ""
                if type == 401 || model.hasPrefix("RAC_") , let id = device["deviceId"] as? String {
                    store.v2DeviceID = id
                    return id
                }
            }
        }
        throw ThinQError.deviceNotFound
    }

    // MARK: Transport

    private func headers(authenticated: Bool) -> [String: String] {
        var h: [String: String] = [
            "Accept": "application/json", "Content-Type": "application/json;charset=UTF-8", "x-api-key": Self.apiKey,
            "x-client-id": Self.defaultClientID, "x-country-code": AppConfig.country, "x-language-code": AppConfig.language,
            "x-message-id": UUID().uuidString.lowercased(), "x-service-code": "SVC202", "x-service-phase": "OP",
            "x-thinq-app-level": "PRD", "x-thinq-app-os": "ANDROID", "x-thinq-app-type": "NUTS", "x-thinq-app-ver": "5.0.1200",
        ]
        if authenticated, let token = accessToken, let user = store.v2UserNumber {
            h["x-emp-token"] = token
            h["x-user-no"] = user
            let digest = SHA256.hash(data: Data("ac-widget-\(user)".utf8))
            h["x-client-id"] = digest.map { String(format: "%02x", $0) }.joined()
        }
        return h
    }

    /// Authenticated call to the thinq2 service; returns `result`. Re-authenticates once on auth errors.
    private func call(_ method: String, _ path: String, body: [String: Any]? = nil, retried: Bool = false) async throws -> [String: Any] {
        try await ensureToken()
        let base = try await baseURL()
        var req = URLRequest(url: URL(string: base + "/" + path)!)
        req.httpMethod = method
        for (k, v) in headers(authenticated: true) { req.setValue(v, forHTTPHeaderField: k) }
        if let body { req.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let json = try await fetchJSON(req, label: path)
        let code = json["resultCode"] as? String ?? "?"
        if code == "0000" { return json["result"] as? [String: Any] ?? [:] }
        if ["0102", "0110", "0103"].contains(code), !retried {
            accessToken = nil
            if code == "0110" { store.v2UserNumber = nil }
            return try await call(method, path, body: body, retried: true)
        }
        if code == "0101", !retried, path.contains("devices/") {   // device id changed
            store.v2DeviceID = nil
            let newID = try await deviceID()
            let fixedPath = path.replacingOccurrences(of: #"devices/[^/]+"#, with: "devices/\(newID)", options: .regularExpression)
            return try await call(method, fixedPath, body: body, retried: true)
        }
        throw ThinQError.api(code: code, message: json["message"] as? String ?? "")
    }

    private func fetchJSON(_ req: URLRequest, label: String) async throws -> [String: Any] {
        let (data, response) = try await session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let object = try? JSONSerialization.jsonObject(with: data)
        guard let json = object as? [String: Any] else { throw ThinQError.http(status, label) }
        if status >= 500 { throw ThinQError.http(status, label) }
        return json
    }
}
