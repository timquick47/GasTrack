import Foundation
import Security
import SwiftUI
import GasTrackCore

@MainActor
final class Model: ObservableObject {
    @Published private(set) var session = TokenStore.read()
    @Published private(set) var family: UUID?
    @Published private(set) var rows: [Entry] = []
    @Published private(set) var pendingCount = 0
    @Published private(set) var busy = false
    @Published var message = ""
    @Published var invite = ""
    private let api = Backend()

    init() {
        if let uid = session?.user.id,
           let f = UserDefaults.standard.string(forKey:"family." + uid.uuidString) {
            family = UUID(uuidString:f)
        }
    }
    private func doWork(_ task: () async throws -> Void) async {
        guard !busy else { return }
        busy = true
        message = ""
        defer { busy = false }
        do { try await task() } catch { message = error.localizedDescription }
    }
    private func token() async throws -> String {
        guard let s = session else { throw BackendError.notSignedIn }
        if let expiry = s.expires_at, expiry > Date().timeIntervalSince1970 + 90 { return s.access_token }
        let next = try await api.refresh(s)
        try TokenStore.save(next)
        session = next
        return next.access_token
    }
    func access(email: String, password: String, signup: Bool) async {
        await doWork {
            if let s = try await api.login(email.trimmingCharacters(in:.whitespacesAndNewlines),password,signup:signup) {
                try TokenStore.save(s)
                session = s
                try await load()
            } else { message = "Check your email for the confirmation link, then sign in here." }
        }
    }
    func signOut() {
        guard !busy else { return }
        do { try TokenStore.clear() } catch { message = error.localizedDescription; return }
        Tracking.shared.bind(nil,family:nil)
        session = nil; family = nil; rows = []; invite = ""; message = ""; pendingCount = 0
    }
    func familyAction(create: Bool, code: String = "") async {
        await doWork {
            let t = try await token()
            var key = code.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
            if create {
                key = try newCode()
            }
            guard key.count == 64, key.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
                message = "Enter the full 64-character family code."; return
            }
            _ = try await api.family(create ? "create_family" : "join_family", token:t, invite:key)
            try await load()
            if create { invite = key }
        }
    }
    private func newCode() throws -> String {
        var bytes = [UInt8](repeating:0,count:32)
        let result = bytes.withUnsafeMutableBytes { p -> Int32 in
            guard let start = p.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, p.count, start)
        }
        guard result == errSecSuccess else { throw BackendError.storage }
        return bytes.map { String(format:"%02x",$0) }.joined()
    }
    func rotateInvite() async {
        await doWork {
            guard family != nil else { throw BackendError.notSignedIn }
            let t = try await token()
            let code = try newCode()
            _ = try await api.request("/rest/v1/rpc/gastrack_new_invite", method:"POST", token:t,
                body:try JSONEncoder().encode(["invite":code]))
            invite = code
        }
    }
    func refresh() async {
        guard session != nil else { return }
        await doWork { try await load() }
    }
    private func load() async throws {
        let t = try await token()
        guard let uid = session?.user.id else { throw BackendError.notSignedIn }
        let current = try await api.family("family_status",token:t)
        if current != family { rows = []; pendingCount = 0 }
        family = current
        UserDefaults.standard.set(current?.uuidString,forKey:"family." + uid.uuidString)
        Tracking.shared.bind(uid,family:current)
        if current == nil { invite = "" }
        guard let current else { return }
        let key = queueKey(uid,current)
        let queue = readQueue(key)
        pendingCount = queue.count
        for entry in queue {
            try await api.insert(entry,token:t,family:current)
            try saveQueue(readQueue(key).filter { $0.id != entry.id }, key:key)
            pendingCount -= 1
        }
        rows = try await api.entries(token:t,family:current)
    }
    func add(_ entry: PendingEntry, draftID: UUID? = nil) async {
        await doWork {
            guard let uid = session?.user.id, let family else { throw BackendError.notSignedIn }
            let key = queueKey(uid,family)
            var queue = readQueue(key)
            if !queue.contains(where: { $0.id == entry.id }) {
                queue.append(entry)
                try saveQueue(queue,key:key)
            }
            pendingCount = queue.count
            if let draftID { Tracking.shared.remove(draftID) }
            do { try await load() } catch {
                if readQueue(key).contains(where: { $0.id == entry.id }) {
                    message = "Saved on this phone. GasTrack will retry when you open or refresh the app. \(error.localizedDescription)"
                } else { message = "Saved to the ledger. Refresh to reload it." }
            }
        }
    }
    private func queueKey(_ uid: UUID, _ fam: UUID) -> String { "queue." + uid.uuidString + "." + fam.uuidString }
    private func readQueue(_ key: String) -> [PendingEntry] {
        guard let data = UserDefaults.standard.data(forKey:key) else { return [] }
        return (try? JSONDecoder().decode([PendingEntry].self, from:data)) ?? []
    }
    private func saveQueue(_ q: [PendingEntry], key: String) throws {
        UserDefaults.standard.set(try JSONEncoder().encode(q),forKey:key)
    }
}
