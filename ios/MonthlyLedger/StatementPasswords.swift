import Foundation
import LocalAuthentication
import Security

enum StatementPasswords {
    struct Entry: Identifiable {
        let id: String
        let label: String
    }

    enum Problem: LocalizedError {
        case keychain, authentication
        var errorDescription: String? {
            switch self {
            case .authentication: "Unlock with Face ID, Touch ID or your device passcode to manage PDF passwords."
            case .keychain: "The Keychain could not be accessed. Unlock your iPhone and retry."
            }
        }
    }

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.bankstatementdashboard.monthlyledger.statement-passwords",
         kSecAttrSynchronizable as String: false]
    }

    private static func items(includeSecrets: Bool) throws -> [[String: Any]] {
        var request = query
        request[kSecMatchLimit as String] = kSecMatchLimitAll
        request[kSecReturnAttributes as String] = true
        if includeSecrets { request[kSecReturnData as String] = true }
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let rows = result as? [[String: Any]] else { throw Problem.keychain }
        return rows
    }

    // Issuer and account are inside the locked PDF. Try only this app's
    // statement items, on-device, and only when PDFKit reports it is locked.
    static func candidates() throws -> [String] {
        var seen = Set<String>()
        return try items(includeSecrets: true).compactMap { object in
            guard let data = object[kSecValueData as String] as? Data,
                  let value = String(data: data, encoding: .utf8), seen.insert(value).inserted else { return nil }
            return value
        }
    }

    static func remember(_ password: String, for entry: Entry) throws {
        guard !password.isEmpty else { throw Problem.keychain }
        var match = query
        match[kSecAttrAccount as String] = entry.id
        let attributes: [String: Any] = [
            kSecValueData as String: Data(password.utf8),
            kSecAttrLabel as String: entry.label,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        var code = SecItemUpdate(match as CFDictionary, attributes as CFDictionary)
        if code == errSecItemNotFound {
            code = SecItemAdd(match.merging(attributes) { _, value in value } as CFDictionary, nil)
        }
        guard code == errSecSuccess else { throw Problem.keychain }
    }

    @MainActor
    final class Management: ObservableObject {
        @Published private(set) var entries: [Entry] = []
        @Published private(set) var authorised = false
        @Published var message: String?
        private var context: LAContext?

        func authenticate() async {
            let attempt = LAContext()
            context = attempt
            message = nil
            do {
                guard try await attempt.evaluatePolicy(.deviceOwnerAuthentication,
                    localizedReason: "Manage PDF passwords saved on this iPhone."), context === attempt else { return }
                try reload()
                authorised = true
            } catch { message = Problem.authentication.localizedDescription }
        }

        func lock() {
            context?.invalidate()
            context = nil
            authorised = false
            entries = []
        }

        func change(_ entry: Entry, to password: String?) {
            guard authorised, entries.contains(where: { $0.id == entry.id }) else { return }
            do {
                if let password { try StatementPasswords.remember(password, for: entry) }
                else {
                    var match = StatementPasswords.query
                    match[kSecAttrAccount as String] = entry.id
                    guard SecItemDelete(match as CFDictionary) == errSecSuccess else { throw Problem.keychain }
                }
                try reload()
                message = password == nil ? "Password removed." : "Password updated."
            } catch { message = Problem.keychain.localizedDescription }
        }

        private func reload() throws {
            entries = try StatementPasswords.items(includeSecrets: false).compactMap { attributes in
                guard let id = attributes[kSecAttrAccount as String] as? String,
                      let label = attributes[kSecAttrLabel as String] as? String else { return nil }
                return Entry(id: id, label: label)
            }.sorted { $0.label < $1.label }
        }
    }
}
