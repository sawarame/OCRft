import Foundation

/// グローバルショートカットの設定値（キーコード・修飾キー・無効化状態）を UserDefaults へ永続化するストア
@MainActor
final class HotKeySettingsStore {
    /// 既定の UserDefaults キー接頭辞
    static let defaultKeyPrefix = "ocrft.globalHotKey"

    /// 永続化先の UserDefaults インスタンス
    private let userDefaults: UserDefaults
    /// 設定保存済みかどうかを示すフラグのキー
    private let isConfiguredKey: String
    /// ショートカットが無効化されているかどうかを示すフラグのキー
    private let isDisabledKey: String
    /// 仮想キーコードを保存するキー
    private let keyCodeKey: String
    /// 修飾キーフラグを保存するキー
    private let modifiersKey: String

    /// HotKeySettingsStore を初期化する
    /// - Parameter userDefaults: 保存先として使用する UserDefaults（テスト時は専用スイートを注入可能）
    /// - Parameter keyPrefix: 保存キーの接頭辞
    init(
        userDefaults: UserDefaults = .standard,
        keyPrefix: String = HotKeySettingsStore.defaultKeyPrefix
    ) {
        self.userDefaults = userDefaults
        self.isConfiguredKey = "\(keyPrefix).isConfigured"
        self.isDisabledKey = "\(keyPrefix).isDisabled"
        self.keyCodeKey = "\(keyPrefix).keyCode"
        self.modifiersKey = "\(keyPrefix).modifiers"
    }

    /// 保存済みのグローバルショートカットを読み込む（未保存時は既定値、明示的無効化時は nil を返す）
    /// - Returns: 有効なショートカット設定、または無効化されている場合は nil
    func loadShortcut() -> HotKeyShortcut? {
        // 初回起動など未保存状態の場合は既定ショートカットを返す
        guard userDefaults.bool(forKey: isConfiguredKey) else {
            return .defaultShortcut
        }

        // ユーザーが明示的にクリア（無効化）している場合は nil を返す
        if userDefaults.bool(forKey: isDisabledKey) {
            return nil
        }

        guard
            let rawKeyCode = userDefaults.object(forKey: keyCodeKey) as? Int,
            let rawModifiers = userDefaults.object(forKey: modifiersKey) as? Int,
            rawKeyCode >= 0,
            rawModifiers >= 0
        else {
            // 保存値が欠損または破損している場合は安全に既定値へフォールバックする
            return .defaultShortcut
        }

        let keyCode = UInt32(rawKeyCode)
        let modifiers = HotKeyModifiers(rawValue: UInt32(rawModifiers))
        switch HotKeyShortcut.validate(keyCode: keyCode, modifiers: modifiers) {
        case .success(let shortcut):
            return shortcut
        case .failure:
            return .defaultShortcut
        }
    }

    /// グローバルショートカット設定（または無効化状態）を UserDefaults へ保存する
    /// - Parameter shortcut: 保存するショートカット。nil を渡した場合は無効化状態として保存する
    func saveShortcut(_ shortcut: HotKeyShortcut?) {
        userDefaults.set(true, forKey: isConfiguredKey)

        guard let shortcut else {
            userDefaults.set(true, forKey: isDisabledKey)
            userDefaults.removeObject(forKey: keyCodeKey)
            userDefaults.removeObject(forKey: modifiersKey)
            return
        }

        userDefaults.set(false, forKey: isDisabledKey)
        userDefaults.set(Int(shortcut.keyCode), forKey: keyCodeKey)
        userDefaults.set(Int(shortcut.modifiers.rawValue), forKey: modifiersKey)
    }

    /// 設定を既定のショートカット（⌥⇧O）へ復元して保存する
    /// - Returns: 復元された既定ショートカット
    @discardableResult
    func resetToDefault() -> HotKeyShortcut {
        saveShortcut(.defaultShortcut)
        return .defaultShortcut
    }
}
