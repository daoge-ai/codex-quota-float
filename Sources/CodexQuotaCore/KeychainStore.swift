import Foundation
import LocalAuthentication
import Security

public protocol SecretStore: Sendable {
    func set(_ value: String, account: String) throws
    func get(account: String) throws -> String?
    func get(account: String, allowsUserInteraction: Bool) throws -> String?
    func delete(account: String) throws
}

public enum KeychainError: Error, LocalizedError {
    case unexpectedStatus(OSStatus)
    case userInteractionRequired

    public var errorDescription: String? {
        switch self {
        case .unexpectedStatus(let status):
            return "Keychain returned status \(status)."
        case .userInteractionRequired:
            return "Keychain requires user approval."
        }
    }
}

public extension SecretStore {
    func get(account: String, allowsUserInteraction: Bool) throws -> String? {
        try get(account: account)
    }
}

public final class KeychainSecretStore: SecretStore, @unchecked Sendable {
    private let service: String

    public init(service: String = "io.github.daoge-ai.codex-quota-float.secrets") {
        self.service = service
    }

    public func set(_ value: String, account: String) throws {
        try setInProcess(Data(value.utf8), query: baseQuery(account: account))
    }

    public func get(account: String) throws -> String? {
        try get(account: account, allowsUserInteraction: true)
    }

    public func get(account: String, allowsUserInteraction: Bool) throws -> String? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        if !allowsUserInteraction {
            let context = LAContext()
            context.interactionNotAllowed = true
            query[kSecUseAuthenticationContext as String] = context
        }
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        if !allowsUserInteraction && (status == errSecInteractionNotAllowed || status == errSecAuthFailed) {
            throw KeychainError.userInteractionRequired
        }
        guard status == errSecSuccess else { throw KeychainError.unexpectedStatus(status) }
        guard let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func delete(account: String) throws {
        let status = SecItemDelete(baseQuery(account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }

    private func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    private func setInProcess(_ data: Data, query: [String: Any]) throws {
        var addQuery = query
        addQuery[kSecValueData as String] = data
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        if addStatus == errSecSuccess { return }
        if addStatus == errSecDuplicateItem {
            let updateStatus = SecItemUpdate(
                query as CFDictionary,
                [kSecValueData as String: data] as CFDictionary
            )
            guard updateStatus == errSecSuccess else { throw KeychainError.unexpectedStatus(updateStatus) }
            return
        }
        throw KeychainError.unexpectedStatus(addStatus)
    }
}
