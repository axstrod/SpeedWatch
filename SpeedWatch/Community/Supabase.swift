import Foundation
import Observation
import Security

/// The test project's public settings. The publishable key is meant to ship
/// inside apps: the database's row-level security does the protecting. The
/// secret key never goes here (or anywhere in this repo).
enum SupabaseConfig {
    static let url = URL(string: "https://fmfqddazhjuqrdtvhekk.supabase.co")!
    static let publishableKey = "sb_publishable_mc_jotBOlj0aae381DHx-A_bb4qsLjZ"
    static let photoBucket = "photos"
    /// Must be listed in Supabase > Authentication > URL Configuration > Redirect URLs.
    static let authRedirect = "speedwatch://auth-callback"
}

/// A signed-in session (Supabase Auth). Stored in the Keychain.
struct AuthSession: Codable, Equatable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: Date
    var userID: String
    var email: String?
    var isAnonymous: Bool

    enum CodingKeys: String, CodingKey { case accessToken, refreshToken, expiresAt, userID, email, isAnonymous }

    /// Parses the auth server's token response.
    static func from(json: [String: Any], now: Date = Date()) -> AuthSession? {
        guard let access = json["access_token"] as? String,
              let refresh = json["refresh_token"] as? String,
              let user = json["user"] as? [String: Any],
              let id = user["id"] as? String else { return nil }
        let expiresIn = (json["expires_in"] as? Double) ?? (json["expires_in"] as? Int).map(Double.init) ?? 3600
        let email = (user["email"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return AuthSession(accessToken: access, refreshToken: refresh, expiresAt: now.addingTimeInterval(expiresIn),
                           userID: id, email: email, isAnonymous: (user["is_anonymous"] as? Bool) ?? (email == nil))
    }
}

enum SupabaseError: LocalizedError {
    case http(Int, String)
    case notSignedIn
    case badResponse
    /// The user said no to sending this to the AI service (AIConsent).
    case aiDeclined
    /// The email belongs to another account, so it can't be added to this one.
    case emailTaken

    var errorDescription: String? {
        switch self {
        case .http(let code, let msg): return msg.isEmpty ? "Server error \(code)" : msg
        case .notSignedIn: return "Not signed in"
        case .badResponse: return "Unexpected server response"
        case .aiDeclined: return "AI answers are off (You › Privacy)"
        case .emailTaken: return "This email already has an account"
        }
    }

    /// The auth server's refusal to add an email that another account uses.
    var isEmailTaken: Bool {
        if case .http(let code, let msg) = self { return code == 422 && msg.lowercased().contains("already been registered") }
        return false
    }

    /// The friendliest message in a Supabase error body.
    static func message(from data: Data) -> String {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return String(data: data, encoding: .utf8) ?? ""
        }
        for k in ["msg", "message", "error_description", "error"] { if let s = j[k] as? String { return s } }
        return ""
    }
}

/// Minimal Supabase client over URLSession (no third-party SDK): Auth
/// (anonymous, email code, refresh), PostgREST, Storage and RPC.
@MainActor
@Observable
final class Supabase {
    static let shared = Supabase()

    private(set) var session: AuthSession?
    private(set) var isWorking = false
    var isSignedIn: Bool { session != nil }

    private let http: URLSession
    private static let keychainAccount = "supabase.session"

    init(http: URLSession = .shared) {
        self.http = http
        session = Keychain.load(Self.keychainAccount).flatMap { try? JSONDecoder().decode(AuthSession.self, from: $0) }
    }

    // MARK: Auth

    /// Creates an account with no email (needs "Allow anonymous sign-ins").
    func signInAnonymously() async throws {
        let json = try await auth("signup", body: ["data": [String: String]()])
        try store(json)
    }

    /// What the last emailed code is for, so it's checked the right way.
    enum EmailCode: String { case signIn = "email", addEmail = "email_change" }
    @ObservationIgnored private var emailCode: EmailCode?

    /// Emails a sign-in code. When already signed in anonymously, the email is
    /// added to that account instead, so posts are kept; if the email has its
    /// own account this throws `.emailTaken`, and `toExistingAccount: true`
    /// then signs in to that one. The current session stays until the code is
    /// verified.
    func sendEmailCode(_ email: String, toExistingAccount: Bool = false) async throws {
        if !toExistingAccount {
            try? await refreshUser()
            if let s = session, s.isAnonymous {
                do {
                    _ = try await request("auth/v1/user?redirect_to=\(Self.redirectParam)", method: "PUT", json: ["email": email],
                                          token: try await validToken())
                } catch let e as SupabaseError where e.isEmailTaken {
                    throw SupabaseError.emailTaken
                }
                emailCode = .addEmail
                return
            }
        }
        _ = try await auth("otp?redirect_to=\(Self.redirectParam)", body: ["email": email, "create_user": !toExistingAccount])
        emailCode = .signIn
    }

    func verifyEmailCode(_ email: String, code: String) async throws {
        let type = emailCode ?? ((session?.isAnonymous ?? false) ? .addEmail : .signIn)
        let json = try await auth("verify", body: ["type": type.rawValue, "email": email, "token": code])
        if json["access_token"] != nil { try store(json) } else { try await refresh() }
        emailCode = nil
    }

    private static var redirectParam: String {
        SupabaseConfig.authRedirect.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
    }

    /// Signs in from an email link: speedwatch://auth-callback#access_token=…&refresh_token=…
    func handleAuthCallback(_ url: URL) async {
        guard url.scheme == "speedwatch", let fragment = url.fragment ?? url.query else { return }
        var f: [String: String] = [:]
        for pair in fragment.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2 { f[kv[0]] = kv[1].removingPercentEncoding ?? kv[1] }
        }
        guard let access = f["access_token"], let refresh = f["refresh_token"] else { return }
        let expiresIn = Double(f["expires_in"] ?? "") ?? 3600
        session = AuthSession(accessToken: access, refreshToken: refresh, expiresAt: Date().addingTimeInterval(expiresIn),
                              userID: Self.subject(of: access) ?? session?.userID ?? "", email: nil, isAnonymous: false)
        try? await refreshUser()
        if let s = session, let d = try? JSONEncoder().encode(s) { Keychain.save(d, Self.keychainAccount) }
        print("SpeedWatch AUTH callback signed in"); fflush(stdout)
    }

    /// The user id ("sub") inside a JWT access token.
    nonisolated static func subject(of jwt: String) -> String? {
        let parts = jwt.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var b64 = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64 += "=" }
        guard let data = Data(base64Encoded: b64),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return json["sub"] as? String
    }

    /// Re-reads the account from the server (an email may have been confirmed
    /// by a link outside the app since the session was issued).
    func refreshUser() async throws {
        guard var s = session else { return }
        let data = try await request("auth/v1/user", method: "GET", json: nil, token: try await validToken())
        guard let user = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        let email = (user["email"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        s.email = email
        s.isAnonymous = (user["is_anonymous"] as? Bool) ?? (email == nil)
        if s != session {
            session = s
            if let d = try? JSONEncoder().encode(s) { Keychain.save(d, Self.keychainAccount) }
        }
    }

    func signOut() {
        session = nil
        emailCode = nil
        Keychain.delete(Self.keychainAccount)
    }

    /// Deletes photos, then the account (cascades to everything else).
    func deleteAccount(photoKeys: [String]) async throws {
        let token = try await validToken()
        // Everything in your photo folder too, not just photos still on a post
        // (an upload whose post failed, or a post deleted earlier).
        var keys = Set(photoKeys)
        if let uid = session?.userID.lowercased() { keys.formUnion(await listPhotoFolder(uid, token: token)) }
        for batch in Array(keys).sorted().chunked(100) {
            _ = try await request("storage/v1/object/\(SupabaseConfig.photoBucket)", method: "DELETE",
                                  json: ["prefixes": batch], token: token)
        }
        _ = try await request("rest/v1/rpc/delete_my_account", method: "POST", json: [String: String](), token: token)
        signOut()
    }

    /// Every object key in one of your folders ("<user id>/…"), paged.
    private func listPhotoFolder(_ folder: String, token: String) async -> [String] {
        var out: [String] = []
        var offset = 0
        while offset < 20_000 {
            let body: [String: Any] = ["prefix": folder, "limit": 1000, "offset": offset]
            guard let data = try? await request("storage/v1/object/list/\(SupabaseConfig.photoBucket)", method: "POST",
                                                json: body, token: token),
                  let rows = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { break }
            // Files have an id; sub-folders come back with a null id.
            out += rows.compactMap { r in (r["id"] is String) ? (r["name"] as? String).map { "\(folder)/\($0)" } : nil }
            if rows.count < 1000 { break }
            offset += 1000
        }
        return out
    }

    func validToken() async throws -> String {
        guard let s = session else { throw SupabaseError.notSignedIn }
        if s.expiresAt.timeIntervalSinceNow < 60 { try await refresh() }
        guard let t = session?.accessToken else { throw SupabaseError.notSignedIn }
        return t
    }

    private func refresh() async throws {
        guard let s = session else { throw SupabaseError.notSignedIn }
        let json = try await auth("token?grant_type=refresh_token", body: ["refresh_token": s.refreshToken])
        try store(json)
    }

    private func auth(_ path: String, body: [String: Any]) async throws -> [String: Any] {
        let data = try await request("auth/v1/\(path)", method: "POST", json: body, token: nil)
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    private func store(_ json: [String: Any]) throws {
        guard let s = AuthSession.from(json: json) else { throw SupabaseError.badResponse }
        session = s
        if let data = try? JSONEncoder().encode(s) { Keychain.save(data, Self.keychainAccount) }
    }

    // MARK: Data

    /// PostgREST: `path` like "posts?select=*&spot_id=eq.x".
    func rest(_ path: String, method: String = "GET", json: Any? = nil, prefer: String? = nil) async throws -> Data {
        try await request("rest/v1/\(path)", method: method, json: json, token: try await validToken(), prefer: prefer)
    }

    /// Calls an Edge Function (`functions/v1/<name>`) as the signed-in user.
    @discardableResult
    func function(_ name: String, json: [String: Any]) async throws -> Data {
        try await AgeCheck.shared.check("functions/v1/\(name)", method: "POST")
        guard await AIConsent.ensure(for: name) else { throw SupabaseError.aiDeclined }
        if !isSignedIn { try await signInAnonymously() }
        return try await request("functions/v1/\(name)", method: "POST", json: json, token: try await validToken())
    }

    /// Asks for the nationwide road squares near the driver (migration 0020).
    /// Uses an account with no email if there isn't one yet.
    func roadSquares(_ names: [String]) async throws -> Data {
        if !isSignedIn { try await signInAnonymously() }
        return try await rest("rpc/road_squares", method: "POST", json: ["p_names": names])
    }

    func downloadRoadSquare(_ name: String) async throws -> Data {
        try await AgeCheck.shared.check("storage/v1/object/", method: "GET")
        var req = URLRequest(url: SupabaseConfig.url.appendingPathComponent("storage/v1/object/authenticated/\(USRoads.bucket)/\(name).json"))
        req.setValue(SupabaseConfig.publishableKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(try await validToken())", forHTTPHeaderField: "Authorization")
        return try await send(req)
    }

    /// Removes your own photos from storage (shared spots and builds).
    func deletePhotos(_ keys: [String]) async throws {
        guard !keys.isEmpty else { return }
        _ = try await request("storage/v1/object/\(SupabaseConfig.photoBucket)", method: "DELETE",
                              json: ["prefixes": keys], token: try await validToken())
    }

    func uploadPhoto(_ jpeg: Data, key: String) async throws {
        try await AgeCheck.shared.check("storage/v1/object/", method: "POST")
        var req = URLRequest(url: SupabaseConfig.url.appendingPathComponent("storage/v1/object/\(SupabaseConfig.photoBucket)/\(key)"))
        req.httpMethod = "POST"
        req.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        req.setValue(SupabaseConfig.publishableKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(try await validToken())", forHTTPHeaderField: "Authorization")
        req.httpBody = jpeg
        try await send(req)
    }

    func downloadPhoto(_ key: String) async throws -> Data {
        try await AgeCheck.shared.check("storage/v1/object/", method: "GET")
        var req = URLRequest(url: SupabaseConfig.url.appendingPathComponent("storage/v1/object/authenticated/\(SupabaseConfig.photoBucket)/\(key)"))
        req.setValue(SupabaseConfig.publishableKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(try await validToken())", forHTTPHeaderField: "Authorization")
        return try await send(req)
    }

    @discardableResult
    private func request(_ path: String, method: String, json: Any?, token: String?, prefer: String? = nil) async throws -> Data {
        try await AgeCheck.shared.check(path, method: method)   // every call passes the age rules
        var req = URLRequest(url: URL(string: path, relativeTo: SupabaseConfig.url)!)
        req.httpMethod = method
        req.setValue(SupabaseConfig.publishableKey, forHTTPHeaderField: "apikey")
        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let prefer { req.setValue(prefer, forHTTPHeaderField: "Prefer") }
        if let json {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        return try await send(req)
    }

    @discardableResult
    private func send(_ req: URLRequest) async throws -> Data {
        isWorking = true
        defer { isWorking = false }
        let (data, resp) = try await http.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw SupabaseError.http(code, SupabaseError.message(from: data)) }
        return data
    }
}

/// Generic-password Keychain storage for the session.
enum Keychain {
    private static let service = "com.axstrod.SpeedWatch"

    static func save(_ data: Data, _ account: String) {
        delete(account)
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecValueData as String: data,
                                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        SecItemAdd(q as CFDictionary, nil)
    }

    static func load(_ account: String) -> Data? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }

    static func delete(_ account: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
    }
}

private extension Array {
    func chunked(_ size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}
