import Foundation
import Security
import LocalAuthentication
import Darwin

enum OpenAIKeychain {
    private static let service = "com.promptinjector.openai"
    static let setupFile = SQLitePromptRepository.defaultURL.deletingLastPathComponent()
        .appendingPathComponent("Setup/openai-api-key.txt")

    static func importFile(_ url: URL) throws {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize, size <= 1024,
              let value = String(data: try Data(contentsOf: url), encoding: .utf8) else { throw GenerationFailure.missingKey }
        try save(value)
        guard try read() == value.trimmingCharacters(in: .whitespacesAndNewlines) else { throw GenerationFailure.missingKey }
        try Data().write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    static func save(_ value: String) throws {
        try APIKeychain.save(value, service: service, missing: GenerationFailure.missingKey)
    }

    static func read() throws -> String {
        try APIKeychain.read(service: service, missing: GenerationFailure.missingKey)
    }

    static func readWithoutInteraction() throws -> String {
        try APIKeychain.read(service: service, missing: GenerationFailure.missingKey, interactive: false)
    }

    static func importSetupFile() throws {
        let info = try setupFile.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize,
              size <= 1_024, let value = String(data: try Data(contentsOf: setupFile), encoding: .utf8) else {
            throw WeeklyDigestFailure.missingKey
        }
        try APIKeychain.save(value, service: service, missing: WeeklyDigestFailure.missingKey)
    }

    static func prepareSetupFile() throws {
        try FileManager.default.createDirectory(at: setupFile.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let descriptor = Darwin.open(setupFile.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        if descriptor >= 0 { Darwin.close(descriptor); return }
        if errno != EEXIST { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}

enum APIKeychain {
    static func addIfAbsent(_ value: Data, service: String) throws {
        var item = query(service: service)
        item[kSecValueData as String] = value
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let context = LAContext()
        context.interactionNotAllowed = true
        item[kSecUseAuthenticationContext as String] = context
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess || status == errSecDuplicateItem else { throw GenerationFailure.keychain(status) }
    }

    private static func query(service: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "api-key"]
    }

    static func read(service: String, missing: Error, interactive: Bool = true) throws -> String {
        var query = query(service: service)
        if !interactive {
            let context = LAContext()
            context.interactionNotAllowed = true
            query[kSecUseAuthenticationContext as String] = context
        }
        query[kSecReturnData as String] = true; query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { throw missing }
        guard status == errSecSuccess, let data = result as? Data, let key = String(data: data, encoding: .utf8), !key.isEmpty else { throw GenerationFailure.keychain(status) }
        return key
    }

    static func save(_ value: String, service: String, missing: Error) throws {
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.utf8.count <= 512, key.unicodeScalars.allSatisfy({ $0.value >= 33 && $0.value <= 126 }) else { throw missing }
        let data = Data(key.utf8)
        let query = query(service: service)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query; item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            let added = SecItemAdd(item as CFDictionary, nil)
            guard added == errSecSuccess else { throw GenerationFailure.keychain(added) }
        } else if status != errSecSuccess { throw GenerationFailure.keychain(status) }
        DiagnosticLog.shared.write(.credentialSaved, fields: .init(stage: "keychain"))
    }
}
