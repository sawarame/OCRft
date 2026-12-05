import Foundation
import Observation
import ServiceManagement

/// macOS のログイン項目登録状態を表す列挙型
enum LaunchAtLoginStatus: Equatable, Sendable {
    /// ログイン項目として未登録（OFF）
    case notRegistered
    /// ログイン項目として有効（ON）
    case enabled
    /// 登録済みだが「システム設定 → 一般 → ログイン項目」でユーザーの承認待ち
    case requiresApproval
    /// サービスが見つからない状態
    case notFound

    /// `SMAppService.Status` から `LaunchAtLoginStatus` を生成する
    /// - Parameter smStatus: ServiceManagement が返すサービス登録状態
    init(smStatus: SMAppService.Status) {
        switch smStatus {
        case .notRegistered:
            self = .notRegistered
        case .enabled:
            self = .enabled
        case .requiresApproval:
            self = .requiresApproval
        case .notFound:
            self = .notFound
        @unknown default:
            self = .notFound
        }
    }
}

/// ログイン時自動起動の OS 操作（状態参照・登録・解除・システム設定オープン）を抽象化するプロトコル
protocol LaunchAtLoginServiceProtocol {
    /// 現在のログイン項目登録状態
    var status: LaunchAtLoginStatus { get }

    /// アプリをログイン項目へ登録する
    /// - Throws: 登録に失敗した場合のシステムエラー
    func register() throws

    /// アプリをログイン項目から解除する
    /// - Throws: 解除に失敗した場合のシステムエラー
    func unregister() throws

    /// macOS「システム設定」の「ログイン項目」画面を開く
    func openSystemSettingsLoginItems()
}

/// `SMAppService.mainApp` を用いてログイン時自動起動を制御する本番実装サービス
struct SMAppServiceLaunchAtLoginService: LaunchAtLoginServiceProtocol {
    /// 現在の `SMAppService.mainApp.status` を取得して返す
    /// - Returns: 現在のログイン項目登録状態
    var status: LaunchAtLoginStatus {
        LaunchAtLoginStatus(smStatus: SMAppService.mainApp.status)
    }

    /// `SMAppService.mainApp` をログイン項目へ登録する
    /// - Throws: `SMAppService.mainApp.register()` が送出するエラー
    func register() throws {
        try SMAppService.mainApp.register()
    }

    /// `SMAppService.mainApp` をログイン項目から解除する
    /// - Throws: `SMAppService.mainApp.unregister()` が送出するエラー
    func unregister() throws {
        try SMAppService.mainApp.unregister()
    }

    /// macOS「システム設定」の「一般 → ログイン項目」画面を開く
    func openSystemSettingsLoginItems() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

/// ログイン時自動起動の操作エラー種別（言語切替時に動的再ローカライズするために保持する）
private enum LaunchAtLoginErrorKind: Equatable {
    /// 登録失敗とエラー詳細メッセージ
    case registerFailed(String)
    /// 解除失敗とエラー詳細メッセージ
    case unregisterFailed(String)
}

/// ログイン時自動起動の OS 状態同期・登録／解除・エラーフィードバックを一元管理するマネージャ
@MainActor
@Observable
final class LaunchAtLoginManager {
    /// 最新の OS ログイン項目登録状態（Single Source of Truth）
    private(set) var status: LaunchAtLoginStatus
    /// 直近の登録・解除失敗時に表示するローカライズ済みエラーメッセージ
    private(set) var errorMessage: String?

    /// ログイン項目として現在有効かどうかを返す
    /// - Returns: OS 上の登録状態が `.enabled` の場合は true
    var isEnabled: Bool {
        status == .enabled
    }

    /// macOS のシステム設定でユーザー承認待ちかどうかを返す
    /// - Returns: OS 上の登録状態が `.requiresApproval` の場合は true
    var requiresApproval: Bool {
        status == .requiresApproval
    }

    /// ServiceManagement 操作を委譲するサービス実装
    @ObservationIgnored
    private let service: any LaunchAtLoginServiceProtocol
    /// エラーメッセージの動的ローカライズに使用する言語マネージャ
    @ObservationIgnored
    private let languageManager: AppLanguageManager
    /// 言語変更時に再生成するための直近エラー種別
    @ObservationIgnored
    private var lastErrorKind: LaunchAtLoginErrorKind?
    /// 言語変更リスナーの解除用トークン
    @ObservationIgnored
    private var languageObserverToken: UUID?

    /// LaunchAtLoginManager を初期化する（初回起動時の自動登録は行わず、OS の現在状態のみを同期する）
    /// - Parameter service: ログイン項目の OS 操作を行うサービス（テスト時はモックを注入可能）
    /// - Parameter languageManager: ローカライズ文言解決に使用する言語マネージャ
    init(
        service: any LaunchAtLoginServiceProtocol = SMAppServiceLaunchAtLoginService(),
        languageManager: AppLanguageManager = AppLanguageManager()
    ) {
        self.service = service
        self.languageManager = languageManager
        self.status = service.status
        self.errorMessage = nil

        self.languageObserverToken = languageManager.addLanguageChangeListener { [weak self] _ in
            self?.refreshLocalizedErrorMessage()
        }
    }

    /// 言語変更リスナーを解除してリソースをクリーンアップする
    func cleanup() {
        if let token = languageObserverToken {
            languageManager.removeLanguageChangeListener(token)
            languageObserverToken = nil
        }
    }

    /// OS の実状態（`SMAppService.mainApp.status`）を再取得して UI 表示用状態を最新化する
    /// - Parameter clearError: 再同期時に既存のエラーメッセージをクリアする場合は true
    func refreshStatus(clearError: Bool = false) {
        status = service.status
        if clearError {
            clearErrorFeedback()
        }
    }

    /// ログイン時自動起動の有効／無効を切り替える（失敗時は OS の実状態へロールバックしエラーを表示する）
    /// - Parameter enabled: 有効化する場合は true、解除する場合は false
    func setEnabled(_ enabled: Bool) {
        clearErrorFeedback()

        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
            status = service.status
        } catch {
            // 登録・解除に失敗した場合は OS の実状態を再取得してトグルを元の状態へ復元する
            status = service.status
            let detail = error.localizedDescription
            lastErrorKind = enabled ? .registerFailed(detail) : .unregisterFailed(detail)
            refreshLocalizedErrorMessage()
        }
    }

    /// macOS「システム設定 → 一般 → ログイン項目」画面を開く
    func openSystemSettingsLoginItems() {
        service.openSystemSettingsLoginItems()
    }

    /// 保持しているエラーフィードバックを消去する
    private func clearErrorFeedback() {
        lastErrorKind = nil
        errorMessage = nil
    }

    /// 現在の表示言語でエラーメッセージを再生成する
    private func refreshLocalizedErrorMessage() {
        guard let lastErrorKind else {
            errorMessage = nil
            return
        }

        switch lastErrorKind {
        case .registerFailed(let detail):
            errorMessage = languageManager.localizedString(
                "settings.launch_at_login.error.register_failed",
                detail
            )
        case .unregisterFailed(let detail):
            errorMessage = languageManager.localizedString(
                "settings.launch_at_login.error.unregister_failed",
                detail
            )
        }
    }
}
