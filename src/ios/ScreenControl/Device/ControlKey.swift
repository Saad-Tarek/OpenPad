import Foundation
import Security

/// The pairing key that lets this app control this iPad. Whoever holds it can control the iPad,
/// so it lives in the Keychain on this device only: never in a file, a backup or iCloud, and out of
/// reach of the AI's shell and file tools.
enum ControlKey {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.ipadagent.screencontrol",
        kSecAttrAccount as String: "pairing-key",
    ]

    /// Where the Mac puts the key over the cable. It is moved to the Keychain and deleted at once.
    private static let dropOff = URL.libraryDirectory.appendingPathComponent("ControlSetup/pairingFile.plist")

    static var isSetUp: Bool { stored() != nil }

    /// A key that was just made on this iPad and is being tried once. Kept in memory only until it has worked.
    nonisolated(unsafe) static var trying: Data?

    static func load() -> Data? { trying ?? stored() }

    /// Replaces the stored key. Only for a key that has just been used successfully.
    static func save(_ data: Data) -> Bool {
        let item: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let previous = stored()
        SecItemDelete(query as CFDictionary)
        if SecItemAdd(query.merging(item) { $1 } as CFDictionary, nil) == errSecSuccess, stored() == data { return true }
        // Put the old key back rather than leave none.
        if let previous {
            SecItemDelete(query as CFDictionary)
            SecItemAdd(query.merging(item.merging([kSecValueData as String: previous]) { $1 }) { $1 } as CFDictionary, nil)
        }
        return false
    }

    private static func stored() -> Data? {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([kSecReturnData as String: true]) { $1 } as CFDictionary, &result)
        return status == errSecSuccess ? result as? Data : nil
    }

    /// Moves a key the Mac just delivered into the Keychain. Safe to call at every start.
    static func importIfDelivered() {
        guard let data = try? Data(contentsOf: dropOff), !data.isEmpty else { return }
        SecItemDelete(query as CFDictionary)
        let item: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let status = SecItemAdd(query.merging(item) { $1 } as CFDictionary, nil)
        // Kept only if the Keychain refused it, so the next start can try again.
        if status == errSecSuccess, stored() == data { try? FileManager.default.removeItem(at: dropOff) }
    }

    static func remove() { SecItemDelete(query as CFDictionary) }
}
