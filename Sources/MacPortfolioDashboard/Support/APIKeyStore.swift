import Foundation
import Security

enum APIKeyStore {
    static let service = "com.longwishine.langlicai.api"
    static let names = ["deepSeekAPIKey", "xiaomiMiMoAPIKey", "zhipuGLMAPIKey", "frontierTestModelsAPIKey"]

    static func label(_ name: String) -> String {
        switch name {
        case "deepSeekAPIKey": return "DeepSeek"
        case "xiaomiMiMoAPIKey": return "小米 MiMo"
        case "zhipuGLMAPIKey": return "智谱 GLM"
        case "frontierTestModelsAPIKey": return "PackyAPI"
        default: return name
        }
    }

    static func read(_ name: String) -> String {
        // SwiftPM tests use mocked HTTP sessions and must never access the user's keychain.
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--test-bundle-path") || arguments.contains("--testing-library") {
            return "test"
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: name,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    static func save(_ value: String, name: String) -> OSStatus {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: name
        ]
        let data = Data(value.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        if data.isEmpty { return SecItemDelete(query as CFDictionary) }
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status != errSecItemNotFound { return status }
        var item = query
        item[kSecValueData as String] = data
        return SecItemAdd(item as CFDictionary, nil)
    }
}
