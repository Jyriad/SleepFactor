import Auth
import Foundation
import SleepFactorKit

/// Talks to Supabase. Every request runs as the signed-in person, and the database's own rules limit it to their rows.
struct Backend: Sendable {
    enum Failure: Error {
        /// Try again later: no connection, or the server is busy.
        case unreachable
        case signedOut
        /// The server understood and refused. Trying again would not help.
        case refused(String)
    }

    static let callback = URL(string: "sleepfactor://signed-in")!
    static let resetCallback = URL(string: "sleepfactor://reset-password")!

    let auth: AuthClient
    private let base: URL
    private let key: String

    /// Nil when the app was built without its Supabase settings.
    init?(bundle: Bundle = .main) {
        guard let host = bundle.object(forInfoDictionaryKey: "SupabaseHost") as? String, !host.isEmpty,
              let key = bundle.object(forInfoDictionaryKey: "SupabaseKey") as? String, !key.isEmpty,
              let base = URL(string: "https://\(host)")
        else { return nil }
        self.base = base
        self.key = key
        auth = AuthClient(
            url: base.appending(path: "auth/v1"),
            headers: ["apikey": key, "Authorization": "Bearer \(key)"],
            redirectToURL: Self.callback,
            localStorage: KeychainLocalStorage(service: "com.sleepfactor.auth"),
            emitLocalSessionAsInitialSession: true
        )
    }

    // MARK: Requests

    func send(_ call: DatabaseCall) async throws {
        let filters = call.match.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: "eq.\($0.value)") }
        let path = "rest/v1/\(call.table)"
        switch call.kind {
        case .upsert(let columns):
            _ = try await request("POST", path, query: [URLQueryItem(name: "on_conflict", value: columns)],
                                  body: JSONEncoder().encode(call.rows), prefer: "resolution=merge-duplicates,return=minimal")
        case .insertMissing(let columns):
            _ = try await request("POST", path, query: [URLQueryItem(name: "on_conflict", value: columns)],
                                  body: JSONEncoder().encode(call.rows), prefer: "resolution=ignore-duplicates,return=minimal")
        case .update:
            _ = try await request("PATCH", path, query: filters, body: JSONEncoder().encode(call.rows[0]), prefer: "return=minimal")
        case .delete:
            _ = try await request("DELETE", path, query: filters, prefer: "return=minimal")
        }
    }

    func read<Row: Decodable>(_ read: DatabaseRead, userID: UUID, since: Day? = nil, until: Day? = nil) async throws -> [Row] {
        var query = [
            URLQueryItem(name: "select", value: read.columns),
            URLQueryItem(name: "order", value: read.order.joined(separator: ",")),
        ]
        if let owner = read.owner { query.append(URLQueryItem(name: owner, value: "eq.\(userID.uuidString.lowercased())")) }
        if let column = read.since {
            if let since { query.append(URLQueryItem(name: column, value: "gte.\(since)")) }
            if let until { query.append(URLQueryItem(name: column, value: "lte.\(until)")) }
        }
        var rows: [Row] = []
        while true {
            let page = query + [
                URLQueryItem(name: "limit", value: String(DatabaseRead.pageSize)), URLQueryItem(name: "offset", value: String(rows.count)),
            ]
            let data = try await request("GET", "rest/v1/\(read.table)", query: page)
            let next = try KitCoding.decoder().decode([Row].self, from: data)
            rows += next
            if next.count < DatabaseRead.pageSize { return rows }
        }
    }

    /// Permanently deletes the account and everything in it.
    func deleteAccount() async throws {
        _ = try await request("POST", "functions/v1/delete-account", body: Data("{}".utf8))
    }

    private func request(
        _ method: String, _ path: String, query: [URLQueryItem] = [], body: Data? = nil, prefer: String? = nil
    ) async throws -> Data {
        let token: String
        do {
            token = try await auth.session.accessToken
        } catch AuthError.sessionMissing {
            throw Failure.signedOut
        } catch {
            throw auth.currentSession == nil ? Failure.signedOut : Failure.unreachable
        }

        var components = URLComponents(url: base.appending(path: path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            components.queryItems = query
            // A plus sign would be read as a space.
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        var request = URLRequest(url: components.url!, timeoutInterval: 30)
        request.httpMethod = method
        request.httpBody = body
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if let prefer { request.setValue(prefer, forHTTPHeaderField: "Prefer") }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch is URLError {
            throw Failure.unreachable
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200..<300:
            return data
        case 401, 408, 429, 500...:
            throw Failure.unreachable
        default:
            struct Problem: Decodable { let message: String? }
            throw Failure.refused((try? JSONDecoder().decode(Problem.self, from: data))?.message ?? "The server answered \(status).")
        }
    }
}
