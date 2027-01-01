import Foundation
import Security

/// 紐付けの鍵。キーチェーンに置くので、アプリを入れ直しても同じ席に戻れる
struct Account: Codable, Equatable {
    var token: String
    /// 自分の席の番号
    var me: String

    /// 組の名前。顔写真を取りに行くときに使う
    var couple: String { String(token.prefix(6)) }

    private static let query: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "talku",
        kSecAttrAccount: "account",
    ]

    static func load() -> Account? {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([kSecReturnData: true]) { a, _ in a } as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Account.self, from: data)
    }

    static func save(_ account: Account?) {
        SecItemDelete(query as CFDictionary)
        guard let account, let data = try? JSONEncoder().encode(account) else { return }
        // ロック中のライブアクティビティからも送れるように、最初のロック解除のあとは読めるようにする
        let item = query.merging([kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { a, _ in a }
        SecItemAdd(item as CFDictionary, nil)
    }
}
