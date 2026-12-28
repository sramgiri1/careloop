import XCTest
import Security
@testable import CareLoop

final class KeychainStoreTests: XCTestCase {
    func test_readMigratesLegacyAccessibility() throws {
        let key = "test.legacy.\(UUID().uuidString)"
        defer { KeychainStore.remove(key) }
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.careloop.ios",
            kSecAttrAccount as String: key,
        ]
        var legacy = query
        legacy[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        legacy[kSecValueData as String] = Data("synthetic".utf8)
        XCTAssertEqual(SecItemAdd(legacy as CFDictionary, nil), errSecSuccess)
        XCTAssertEqual(KeychainStore.get(key), "synthetic")
        query[kSecReturnAttributes as String] = true
        var result: CFTypeRef?
        XCTAssertEqual(SecItemCopyMatching(query as CFDictionary, &result), errSecSuccess)
        let attributes = try XCTUnwrap(result as? [String: Any])
        XCTAssertEqual(attributes[kSecAttrAccessible as String] as? String,
                       kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
    }

    func test_setGetAndRemove_roundTripsValue() {
        let key = "test.token.\(UUID().uuidString)"

        KeychainStore.set("token-123", for: key)
        XCTAssertEqual(KeychainStore.get(key), "token-123")

        KeychainStore.remove(key)
        XCTAssertNil(KeychainStore.get(key))
    }
}
