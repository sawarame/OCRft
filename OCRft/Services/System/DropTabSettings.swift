import Foundation
import Observation

/// 画面端ドロップタブを表示する画面の辺を表す列挙型
enum DropTabEdge: String, CaseIterable, Identifiable, Sendable, Equatable {
    /// 画面左端
    case left
    /// 画面右端（既定値）
    case right

    /// 既定の表示位置（右端）
    static let defaultEdge: DropTabEdge = .right

    /// Identifiable 準拠用の一意 ID
    /// - Returns: rawValue 文字列
    var id: String { rawValue }

    /// 設定画面等で表示する日本語ラベル（後方互換用）
    /// - Returns: 「左端」または「右端」
    var displayName: String {
        switch self {
        case .left:
            return "左端"
        case .right:
            return "右端"
        }
    }

    /// 指定した言語マネージャの現在言語でローカライズされた表示名を返す
    /// - Parameter languageManager: ローカライズ文字列解決に使用する言語マネージャ
    /// - Returns: ローカライズされた表示位置ラベル
    @MainActor
    func displayName(using languageManager: AppLanguageManager) -> String {
        switch self {
        case .left:
            return languageManager.localizedString("drop_tab.edge.left")
        case .right:
            return languageManager.localizedString("drop_tab.edge.right")
        }
    }
}

/// 画面端ドロップタブおよびクリップボード起動タブの設定値を保持する不変モデル
struct DropTabSettings: Equatable, Sendable {
    /// 画面端ドロップタブ機能の有効化フラグ
    var isEnabled: Bool
    /// クリップボード画像検知時の画面端起動タブ機能の有効化フラグ
    var isClipboardTabEnabled: Bool
    /// 画面端タブの表示位置（右端 / 左端）
    var edge: DropTabEdge

    /// DropTabSettings を初期化する
    /// - Parameter isEnabled: 画面端ドロップタブ機能の有効化フラグ
    /// - Parameter isClipboardTabEnabled: クリップボード画像検知時の画面端起動タブ機能の有効化フラグ（既定は true）
    /// - Parameter edge: 画面端タブの表示位置（右端 / 左端）
    init(
        isEnabled: Bool,
        isClipboardTabEnabled: Bool = true,
        edge: DropTabEdge
    ) {
        self.isEnabled = isEnabled
        self.isClipboardTabEnabled = isClipboardTabEnabled
        self.edge = edge
    }

    /// 画面端タブ関連機能のいずれかが有効かどうかを返す
    /// - Returns: ドロップタブまたはクリップボード起動タブのどちらか一方が有効なら true
    var isAnyTabFeatureEnabled: Bool {
        isEnabled || isClipboardTabEnabled
    }

    /// 既定の設定値（ドロップタブ: ON、クリップボード起動タブ: ON、位置: 右端）
    static let defaultSettings = DropTabSettings(
        isEnabled: true,
        isClipboardTabEnabled: true,
        edge: .defaultEdge
    )
}

/// 画面端タブの設定値を UserDefaults へ永続化するストア
@MainActor
final class DropTabSettingsStore {
    /// 既定の UserDefaults キー接頭辞
    static let defaultKeyPrefix = "ocrft.dropTab"

    /// 永続化先の UserDefaults インスタンス
    private let userDefaults: UserDefaults
    /// ドロップタブ有効化フラグの保存キー
    private let isEnabledKey: String
    /// クリップボード起動タブ有効化フラグの保存キー
    private let isClipboardTabEnabledKey: String
    /// 表示位置の保存キー
    private let edgeKey: String

    /// DropTabSettingsStore を初期化する
    /// - Parameter userDefaults: 保存先として使用する UserDefaults（テスト時は専用スイートを注入可能）
    /// - Parameter keyPrefix: 保存キーの接頭辞
    init(
        userDefaults: UserDefaults = .standard,
        keyPrefix: String = DropTabSettingsStore.defaultKeyPrefix
    ) {
        self.userDefaults = userDefaults
        self.isEnabledKey = "\(keyPrefix).isEnabled"
        self.isClipboardTabEnabledKey = "\(keyPrefix).isClipboardTabEnabled"
        self.edgeKey = "\(keyPrefix).edge"
    }

    /// 保存済みの画面端タブ設定を読み込む（未保存・不正値時は安全に既定値へフォールバックする）
    /// - Returns: 読み込まれた DropTabSettings
    func loadSettings() -> DropTabSettings {
        let isEnabled: Bool
        if let storedEnabled = userDefaults.object(forKey: isEnabledKey) as? Bool {
            isEnabled = storedEnabled
        } else {
            isEnabled = DropTabSettings.defaultSettings.isEnabled
        }

        let isClipboardTabEnabled: Bool
        if let storedClipboardEnabled = userDefaults.object(forKey: isClipboardTabEnabledKey) as? Bool {
            isClipboardTabEnabled = storedClipboardEnabled
        } else {
            isClipboardTabEnabled = DropTabSettings.defaultSettings.isClipboardTabEnabled
        }

        let edge: DropTabEdge
        if let rawEdge = userDefaults.string(forKey: edgeKey),
           let parsedEdge = DropTabEdge(rawValue: rawEdge) {
            edge = parsedEdge
        } else {
            edge = DropTabSettings.defaultSettings.edge
        }

        return DropTabSettings(
            isEnabled: isEnabled,
            isClipboardTabEnabled: isClipboardTabEnabled,
            edge: edge
        )
    }

    /// 画面端タブ設定を UserDefaults へ保存する
    /// - Parameter settings: 保存する設定値
    func saveSettings(_ settings: DropTabSettings) {
        userDefaults.set(settings.isEnabled, forKey: isEnabledKey)
        userDefaults.set(settings.isClipboardTabEnabled, forKey: isClipboardTabEnabledKey)
        userDefaults.set(settings.edge.rawValue, forKey: edgeKey)
    }
}

/// 画面端ドロップタブおよびクリップボード起動タブの設定状態を監視・永続化し、変更を即時通知するマネージャ
@MainActor
@Observable
final class DropTabSettingsManager {
    /// 画面端ドロップタブ機能が有効かどうか
    var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            persistAndNotify()
        }
    }

    /// クリップボード画像検知時の画面端起動タブ機能が有効かどうか
    var isClipboardTabEnabled: Bool {
        didSet {
            guard isClipboardTabEnabled != oldValue else { return }
            persistAndNotify()
        }
    }

    /// 画面端タブを表示する画面端（右端 / 左端）
    var edge: DropTabEdge {
        didSet {
            guard edge != oldValue else { return }
            persistAndNotify()
        }
    }

    /// 設定変更時に即時反映を行うためのコールバック
    @ObservationIgnored
    var onSettingsChanged: (@MainActor (DropTabSettings) -> Void)?

    /// 設定永続化ストア
    @ObservationIgnored
    private let store: DropTabSettingsStore

    /// DropTabSettingsManager を初期化する
    /// - Parameter store: 設定永続化ストア
    init(store: DropTabSettingsStore = DropTabSettingsStore()) {
        self.store = store
        let loaded = store.loadSettings()
        self.isEnabled = loaded.isEnabled
        self.isClipboardTabEnabled = loaded.isClipboardTabEnabled
        self.edge = loaded.edge
    }

    /// ドロップタブまたはクリップボード起動タブのいずれかが有効かどうかを返す
    /// - Returns: 少なくとも一方が有効であれば true
    var isAnyTabFeatureEnabled: Bool {
        isEnabled || isClipboardTabEnabled
    }

    /// 現在の設定値をスナップショットとして返す
    /// - Returns: 現在の DropTabSettings
    var currentSettings: DropTabSettings {
        DropTabSettings(
            isEnabled: isEnabled,
            isClipboardTabEnabled: isClipboardTabEnabled,
            edge: edge
        )
    }

    /// 現在の設定値を永続化し、リスナーへ変更を通知する
    private func persistAndNotify() {
        let snapshot = currentSettings
        store.saveSettings(snapshot)
        onSettingsChanged?(snapshot)
    }
}
