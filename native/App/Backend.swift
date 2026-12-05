import Foundation
import Security

struct Session: Codable {
    struct User: Codable { let id: UUID; let email: String? }
    let access_token: String
    let refresh_token: String
    let expires_at: Double?
    let user: User

    private enum CodingKeys: String, CodingKey {
        case access_token, refresh_token, expires_at, expires_in, user
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy:CodingKeys.self)
        access_token = try c.decode(String.self,forKey:.access_token)
        refresh_token = try c.decode(String.self,forKey:.refresh_token)
        user = try c.decode(User.self,forKey:.user)
        let absolute = try c.decodeIfPresent(Double.self,forKey:.expires_at)
        let duration = try c.decodeIfPresent(Double.self,forKey:.expires_in)
        expires_at = absolute ?? duration.map { Date().timeIntervalSince1970 + $0 }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy:CodingKeys.self)
        try c.encode(access_token,forKey:.access_token)
        try c.encode(refresh_token,forKey:.refresh_token)
        try c.encode(user,forKey:.user)
        try c.encodeIfPresent(expires_at,forKey:.expires_at)
    }
}

struct Entry: Codable, Identifiable {
    let id: UUID
    let kind: String
    let entry_date: String
    let note: String
    let km: Decimal?
    let rate: Decimal?
    let price: Decimal?
    let cents: Int
}

struct PendingEntry: Codable, Identifiable {
    let id: UUID
    let kind: String
    let entry_date: String
    let note: String
    var km: Decimal? = nil
    var rate: Decimal? = nil
    var price: Decimal? = nil
    var payment_cents: Int? = nil
}

enum BackendError: LocalizedError {
    case response(Int, String), wrongFamily, notSignedIn, storage
    var errorDescription: String? {
        switch self {
        case let .response(_, message): return message
        case .wrongFamily: return "This device has a different family ledger selected. Nothing was shared."
        case .notSignedIn: return "Sign in to sync your family ledger."
        case .storage: return "GasTrack couldn’t save to this device. Unlock the phone and try again."
        }
    }
}

enum TokenStore {
    private static let query: [String: Any] = [kSecClass as String:kSecClassGenericPassword,
        kSecAttrService as String:"ca.quick.gastrack.session", kSecAttrAccount as String:"current"]
    static func read() -> Session? {
        var q = query
        q[kSecReturnData as String] = true
        var data: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &data) == errSecSuccess, let bytes = data as? Data else { return nil }
        return try? JSONDecoder().decode(Session.self, from: bytes)
    }
    static func save(_ session: Session) throws {
        let bytes = try JSONEncoder().encode(session)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String:bytes] as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw BackendError.storage }
        var q = query
        q[kSecValueData as String] = bytes
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else { throw BackendError.storage }
    }
    static func clear() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw BackendError.storage }
    }
}

struct Backend {
    private let root = "https://ejgpdayxajghbgzjztut.supabase.co"
    // This is the existing web app’s public client key, not an admin credential.
    private let key = "sb_publishable_JdCIfbnkZaXc4g7dWOB24Q_XQyz7_ot"
    func request(_ path: String, method: String = "GET", token: String? = nil,
                 body: Data? = nil, prefer: String? = nil) async throws -> Data {
        guard let url = URL(string: root + path) else { throw URLError(.badURL) }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.httpMethod = method
        req.setValue(key, forHTTPHeaderField:"apikey")
        req.setValue("application/json", forHTTPHeaderField:"Content-Type")
        if let token { req.setValue("Bearer " + token, forHTTPHeaderField:"Authorization") }
        if let prefer { req.setValue(prefer, forHTTPHeaderField:"Prefer") }
        req.httpBody = body
        let (data,response) = try await URLSession.shared.data(for:req)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200..<300).contains(http.statusCode) else {
            let obj = (try? JSONSerialization.jsonObject(with:data)) as? [String:Any]
            let message = obj?["msg"] as? String ?? obj?["message"] as? String ?? "Server error ($(http.statusCode))."
            throw BackendError.response(http.statusCode, message)
        }
        return data
    }
    func login(_ email: String, _ password: String, signup: Bool) async throws -> Session? {
        let data = try await request(signup ? "/auth/v1/signup" : "/auth/v1/token?grant_type=password",
            method:"POST", body:try JSONEncoder().encode(["email":email,"password":password]))
        if signup, (try? JSONSerialization.jsonObject(with:data) as? [String:Any])?["access_token"] == nil { return nil }
        return try JSONDecoder().decode(Session.self, from:data)
    }
    func refresh(_ session: Session) async throws -> Session {
        let data = try await request("/auth/v1/token?grant_type=refresh_token", method:"POST",
            body:try JSONEncoder().encode(["refresh_token":session.refresh_token]))
        return try JSONDecoder().decode(Session.self, from:data)
    }
    func family(_ action: String, token: String, invite: String? = nil) async throws -> UUID? {
        let data = try await request("/rest/v1/rpc/gastrack_" + action, method:"POST", token:token,
            body:try JSONEncoder().encode(invite.map { ["invite":$0] } ?? [:]))
        return try JSONDecoder().decode(UUID?.self, from:data)
    }
    func entries(token: String, family: UUID) async throws -> [Entry] {
        var rows: [Entry] = []
        while true {
            let data = try await request("/rest/v1/gastrack_entries?family_id=eq.$(family.uuidString)&select=id,kind,entry_date,note,km,rate,price,cents&order=entry_date.desc,id.asc&limit=250&offset=$(rows.count)", token:token)
            let batch = try JSONDecoder().decode([Entry].self, from:data)
            rows += batch
            if batch.count < 250 { return rows }
        }
    }
    func insert(_ item: PendingEntry, token: String, family: UUID) async throws {
        // Include family explicitly; RLS rejects it if membership changed.
        let encoded = try JSONEncoder().encode(item)
        guard var data = try JSONSerialization.jsonObject(with:encoded) as? [String:Any] else { throw BackendError.storage }
        data["family_id"] = family.uuidString
        do {
            _ = try await request("/rest/v1/gastrack_entries", method:"POST", token:token,
                body:try JSONSerialization.data(withJSONObject:data), prefer:"return=minimal")
        } catch BackendError.response(let status, _) where status == 409 {
            // A lost response may cause a retry. Verify the ID is visible in this family first.
            let check = try await request("/rest/v1/gastrack_entries?family_id=eq.$(family.uuidString)&id=eq.$(item.id.uuidString)&select=id",token:token)
            let result = try JSONDecoder().decode([[String:UUID]].self, from:check)
            guard result.first?["id"] == item.id else { throw BackendError.wrongFamily }
        }
    }
}
