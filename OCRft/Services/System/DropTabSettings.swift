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

    /// 設定画面等で表示する日本語ラベル
    /// - Returns: 「左端」または「右端」
    var displayName: String {
        switch self {
        case .left:
            return "左端"
        case .right:
            return "右端"
        }
    }
}

/// 画面端ドロップタブの設定値を保持する不変モデル
struct DropTabSettings: Equatable, Sendable {
    /// 画面端ドロップタブ機能の有効化フラグ
    var isEnabled: Bool
    /// ドロップタブの表示位置（右端 / 左端）
    var edge: DropTabEdge

    /// 既定の設定値（有効: ON、位置: 右端）
    static let defaultSettings = DropTabSettings(
        isEnabled: true,
        edge: .defaultEdge
    )
}

/// 画面端ドロップタブの設定値を UserDefaults へ永続化するストア
@MainActor
final class DropTabSettingsStore {
    /// 既定の UserDefaults キー接頭辞
    static let defaultKeyPrefix = "ocrft.dropTab"

    /// 永続化先の UserDefaults インスタンス
    private let userDefaults: UserDefaults
    /// 有効化フラグの保存キー
    private let isEnabledKey: String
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
        self.edgeKey = "\(keyPrefix).edge"
    }

    /// 保存済みのドロップタブ設定を読み込む（未保存・不正値時は安全に既定値へフォールバックする）
    /// - Returns: 読み込まれた DropTabSettings
    func loadSettings() -> DropTabSettings {
        let isEnabled: Bool
        if let storedEnabled = userDefaults.object(forKey: isEnabledKey) as? Bool {
            isEnabled = storedEnabled
        } else {
            isEnabled = DropTabSettings.defaultSettings.isEnabled
        }

        let edge: DropTabEdge
        if let rawEdge = userDefaults.string(forKey: edgeKey),
           let parsedEdge = DropTabEdge(rawValue: rawEdge) {
            edge = parsedEdge
        } else {
            edge = DropTabSettings.defaultSettings.edge
        }

        return DropTabSettings(isEnabled: isEnabled, edge: edge)
    }

    /// ドロップタブ設定を UserDefaults へ保存する
    /// - Parameter settings: 保存する設定値
    func saveSettings(_ settings: DropTabSettings) {
        userDefaults.set(settings.isEnabled, forKey: isEnabledKey)
        userDefaults.set(settings.edge.rawValue, forKey: edgeKey)
    }
}

/// 画面端ドロップタブの設定状態を監視・永続化し、変更を即時通知するマネージャ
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

    /// ドロップタブを表示する画面端（右端 / 左端）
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
        self.edge = loaded.edge
    }

    /// 現在の設定値をスナップショットとして返す
    /// - Returns: 現在の DropTabSettings
    var currentSettings: DropTabSettings {
        DropTabSettings(isEnabled: isEnabled, edge: edge)
    }

    /// 現在の設定値を永続化し、リスナーへ変更を通知する
    private func persistAndNotify() {
        let snapshot = currentSettings
        store.saveSettings(snapshot)
        onSettingsChanged?(snapshot)
    }
}
