import Foundation

#if canImport(Security)
import Security

protocol KeychainBackend: Sendable {
    func copyMatching(_ query: CFDictionary, result: UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus
    func update(_ query: CFDictionary, attributesToUpdate: CFDictionary) -> OSStatus
    func add(_ attributes: CFDictionary, result: UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus
    func delete(_ query: CFDictionary) -> OSStatus
}

private struct SystemKeychainBackend: KeychainBackend {
    func copyMatching(_ query: CFDictionary, result: UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus {
        SecItemCopyMatching(query, result)
    }

    func update(_ query: CFDictionary, attributesToUpdate: CFDictionary) -> OSStatus {
        SecItemUpdate(query, attributesToUpdate)
    }

    func add(_ attributes: CFDictionary, result: UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus {
        SecItemAdd(attributes, result)
    }

    func delete(_ query: CFDictionary) -> OSStatus {
        SecItemDelete(query)
    }
}

public struct KeychainSecretStore: SecretStore {
    private let service: String
    private let backend: any KeychainBackend

    public init(service: String = "KnowType") {
        self.service = service
        self.backend = SystemKeychainBackend()
    }

    init(service: String = "KnowType", backend: any KeychainBackend) {
        self.service = service
        self.backend = backend
    }

    public func secret(named name: String) throws -> String? {
        var query = baseQuery(name: name)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = backend.copyMatching(query as CFDictionary, result: &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw KeychainError.osStatus(status)
        }
        guard let data = item as? Data,
              let string = String(data: data, encoding: .utf8) else {
            throw KeychainError.invalidUTF8Data
        }
        return string
    }

    public func setSecret(_ value: String, named name: String) throws {
        let data = Data(value.utf8)
        let lookupQuery = baseQuery(name: name)
        let attributes = [kSecValueData as String: data]
        let status = backend.update(
            lookupQuery as CFDictionary,
            attributesToUpdate: attributes as CFDictionary
        )
        if status == errSecSuccess {
            return
        }
        if status == errSecAuthFailed || status == errSecInteractionNotAllowed {
            // Refresh stale ACL from a prior ad-hoc build by deleting and re-adding the item.
            let deleteStatus = backend.delete(lookupQuery as CFDictionary)
            guard deleteStatus == errSecSuccess || deleteStatus == errSecItemNotFound else {
                throw KeychainError.osStatus(deleteStatus)
            }
        } else if status != errSecItemNotFound {
            throw KeychainError.osStatus(status)
        }

        var addQuery = lookupQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = backend.add(addQuery as CFDictionary, result: nil)
        if addStatus == errSecSuccess {
            return
        }
        if addStatus == errSecDuplicateItem {
            let retryStatus = backend.update(
                lookupQuery as CFDictionary,
                attributesToUpdate: attributes as CFDictionary
            )
            guard retryStatus == errSecSuccess else {
                throw KeychainError.osStatus(retryStatus)
            }
            return
        }
        throw KeychainError.osStatus(addStatus)
    }

    public func deleteSecret(named name: String) throws {
        let status = backend.delete(baseQuery(name: name) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.osStatus(status)
        }
    }

    private func baseQuery(name: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: name
        ]
    }
}

public enum KeychainError: Error, Equatable, CustomStringConvertible, LocalizedError {
    case osStatus(OSStatus)
    case invalidUTF8Data

    public init(status: OSStatus) {
        self = .osStatus(status)
    }

    public var status: OSStatus? {
        switch self {
        case .osStatus(let status):
            return status
        case .invalidUTF8Data:
            return nil
        }
    }

    public var description: String {
        switch self {
        case .osStatus(let status):
            if let message = SecCopyErrorMessageString(status, nil) as String? {
                return "Keychain operation failed with status \(status): \(message)"
            }
            return "Keychain operation failed with status \(status)"
        case .invalidUTF8Data:
            return "Keychain item data is not valid UTF-8"
        }
    }

    public var errorDescription: String? {
        description
    }
}
#endif
