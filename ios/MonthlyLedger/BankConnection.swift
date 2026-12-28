import Foundation
import Security

struct BankConnection: Codable {
    let origin: URL
    let key: String

    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "MonthlyLedger.private-connector",
        kSecAttrAccount as String: "pairing",
        kSecAttrSynchronizable as String: false
    ]

    static func load() -> Self? {
        var query = query
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    static func forget() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.storage }
    }

    static func pair(_ address: String, key: String) throws -> Self {
        guard let url = URL(string: address), url.scheme == "https", url.host?.isEmpty == false,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              ["", "/"].contains(url.path), key.range(of: "^[a-zA-Z0-9_-]{43}$", options: .regularExpression) != nil
        else { throw Failure.setup }
        let value = Self(origin: url, key: key)
        var item = query
        item[kSecValueData as String] = try JSONEncoder().encode(value)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw Failure.storage }
        return value
    }

    enum Failure: String, LocalizedError {
        case setup = "Enter the private HTTPS origin and 43-character pairing key."
        case storage = "Could not update the device Keychain."
        case session = "Check pairing and reconnect in Openfeed."
        case consent = "Check bank sharing permissions in Openfeed."
        case credits = "Check Openfeed credits."
        case busy = "Connector busy or rate limited. Try later."
        case unavailable = "Sync unavailable. Check the private connector and account data."
        var errorDescription: String? { rawValue }
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }

    private func send(_ method: String, _ path: String) async throws -> Data {
        let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: origin.appendingPathComponent(path))
        request.httpMethod = method
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200..<300: return data
        case 401: throw Failure.session
        case 402: throw Failure.credits
        case 403: throw Failure.consent
        case 409, 429: throw Failure.busy
        default: throw Failure.unavailable
        }
    }

    func connect() async throws -> URL {
        struct Link: Decodable { let url: URL }
        let link = try JSONDecoder().decode(Link.self, from: await send("POST", "connect"))
        guard link.url.scheme == "https", link.url.host == "auth.openfeed.au",
              link.url.user == nil, link.url.password == nil, link.url.port == nil
        else { throw Failure.unavailable }
        return link.url
    }

    func sync() async throws -> BankFeed {
        try JSONDecoder().decode(BankFeed.self, from: await send("GET", "sync"))
    }

    func disconnect() async throws {
        _ = try await send("DELETE", "connection")
        try Self.forget()
    }
}
