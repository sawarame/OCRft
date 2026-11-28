import AppKit
import Foundation
import Observation

/// グローバルショートカットの登録・解除・録音状態・永続化・エラーロールバックを一元管理するマネージャ
@MainActor
@Observable
final class HotKeyManager {
    /// 言語切替時にも現在言語で再描画できるよう保持するフィードバック種別
    private enum FeedbackState: Equatable {
        /// ショートカット入力バリデーションエラー
        case validationError(HotKeyShortcut.ValidationError)
        /// OS へのショートカット登録失敗（対象ショートカット表記）
        case registrationFailed(String)
    }

    /// 現在設定されているショートカット（無効化されている場合は nil）
    private(set) var currentShortcut: HotKeyShortcut?
    /// キーレコーダーが録音待機中かどうか
    private(set) var isRecording: Bool = false
    /// OS へホットキーが正常に登録されているかどうか
    private(set) var isRegistered: Bool = false
    /// 内部保持中のフィードバック状態
    private var feedbackState: FeedbackState?
    /// フィードバックメッセージがエラー（警告）かどうか
    private(set) var isErrorFeedback: Bool = false

    /// グローバルショートカット押下時に実行されるコールバック
    @ObservationIgnored
    var onHotKeyPressed: (@MainActor () -> Void)?

    /// 設定永続化ストア
    @ObservationIgnored
    private let store: HotKeySettingsStore
    /// OS 側ホットキー登録サービス
    @ObservationIgnored
    private let hotKeyService: any GlobalHotKeyManaging
    /// 多言語表示を解決するための言語マネージャ
    let languageManager: AppLanguageManager

    /// HotKeyManager を初期化する
    /// - Parameter store: ショートカット設定永続化ストア
    /// - Parameter hotKeyService: グローバルホットキー登録サービス
    /// - Parameter languageManager: 表示言語を管理する AppLanguageManager
    init(
        store: HotKeySettingsStore = HotKeySettingsStore(),
        hotKeyService: any GlobalHotKeyManaging = CarbonGlobalHotKeyService(),
        languageManager: AppLanguageManager = AppLanguageManager()
    ) {
        self.store = store
        self.hotKeyService = hotKeyService
        self.languageManager = languageManager
        self.currentShortcut = store.loadShortcut()

        self.hotKeyService.onHotKeyPressed = { [weak self] in
            self?.handleGlobalHotKeyTriggered()
        }
    }

    /// 設定画面へ表示するバリデーション案内や登録エラーメッセージを現在言語で返す
    /// - Returns: ローカライズされたフィードバックメッセージ（なしの場合は nil）
    var feedbackMessage: String? {
        guard let feedbackState else { return nil }
        switch feedbackState {
        case .validationError(let error):
            return languageManager.localizedString(error.localizationKey)
        case .registrationFailed(let shortcutDisplay):
            return languageManager.localizedString("settings.hotkey.error.registration_failed", shortcutDisplay)
        }
    }

    /// 現在設定されているショートカットの表示用文字列（「未設定」相当の現在言語表記を含む）を返す
    /// - Returns: 修飾記号付きショートカット文字列、または無効化時はローカライズ済み未設定表記
    var shortcutDisplayText: String {
        currentShortcut?.displayString ?? languageManager.localizedString("settings.hotkey.unset")
    }

    /// 現在の設定が既定ショートカット（⌥⇧O）と一致しているかどうかを返す
    /// - Returns: 既定ショートカットが設定されていれば true
    var isDefaultShortcut: Bool {
        currentShortcut == .defaultShortcut
    }

    /// アプリ起動時に保存済みショートカット（未保存時は既定値）を読み込んで OS へ登録する
    func activateOnLaunch() {
        let saved = store.loadShortcut()
        currentShortcut = saved
        feedbackState = nil
        isErrorFeedback = false

        guard let saved else {
            hotKeyService.unregister()
            isRegistered = false
            return
        }

        do {
            try hotKeyService.register(saved)
            isRegistered = true
        } catch {
            isRegistered = false
            feedbackState = .registrationFailed(saved.displayString)
            isErrorFeedback = true
        }
    }

    /// アプリ終了時にグローバルホットキー登録を確実に解除する
    func deactivateOnTerminate() {
        isRecording = false
        if let carbonService = hotKeyService as? CarbonGlobalHotKeyService {
            carbonService.invalidate()
        } else {
            hotKeyService.unregister()
        }
        isRegistered = false
    }

    /// キーレコーダーを録音待機状態にし、既存ホットキーを一時停止して誤発火を防ぐ
    func beginRecording() {
        guard !isRecording else { return }
        isRecording = true
        feedbackState = nil
        isErrorFeedback = false

        // 録音待機中に同じショートカットを押してもドロワーが開かないよう一時停止する
        hotKeyService.unregister()
        isRegistered = false
    }

    /// 録音をキャンセルし、直前の有効なショートカットがあれば再登録して復帰する
    func cancelRecording() {
        guard isRecording else { return }
        isRecording = false
        feedbackState = nil
        isErrorFeedback = false
        restoreCurrentShortcutRegistration()
    }

    /// 録音待機中に押下されたキーイベントを評価し、キャンセル・クリア・新規登録・バリデーション案内を行う
    /// - Parameter keyCode: 押下されたキーの仮想キーコード
    /// - Parameter modifierFlags: 押下された修飾キーフラグ
    /// - Returns: イベントを消費した場合は true
    @discardableResult
    func handleRecordedKeyDown(
        keyCode: UInt32,
        modifierFlags: NSEvent.ModifierFlags
    ) -> Bool {
        guard isRecording else { return false }

        let modifiers = HotKeyModifiers(eventModifierFlags: modifierFlags)

        // 修飾キー単体の押下では確定せず録音待機を継続する
        if HotKeyShortcut.isModifierOnlyKeyCode(keyCode) {
            return true
        }

        // Esc 単独押下で録音をキャンセルし、直前の設定を復元する
        if HotKeyShortcut.isEscapeKeyCode(keyCode) && modifiers.isEmpty {
            cancelRecording()
            return true
        }

        // Delete / Backspace 単独押下でショートカットをクリア（無効化）する
        if HotKeyShortcut.isDeleteKeyCode(keyCode) && modifiers.isEmpty {
            clearShortcut()
            return true
        }

        switch HotKeyShortcut.validate(keyCode: keyCode, modifiers: modifiers) {
        case .failure(let validationError):
            // 要件に従い拒否メッセージを表示し、そのまま押し直せるよう録音待機を継続する
            feedbackState = .validationError(validationError)
            isErrorFeedback = true
            return true
        case .success(let validatedShortcut):
            _ = applyShortcut(validatedShortcut)
            return true
        }
    }

    /// 新しいショートカットを OS へ登録・永続化する（失敗時は直前の有効な設定へロールバックする）
    /// - Parameter newShortcut: 適用するショートカット
    /// - Returns: 登録・保存に成功した場合は true、失敗した場合は false
    @discardableResult
    func applyShortcut(_ newShortcut: HotKeyShortcut) -> Bool {
        let previousShortcut = currentShortcut

        do {
            try hotKeyService.register(newShortcut)
            currentShortcut = newShortcut
            store.saveShortcut(newShortcut)
            isRecording = false
            isRegistered = true
            feedbackState = nil
            isErrorFeedback = false
            return true
        } catch {
            // 登録に失敗した場合は直前の有効な設定（または未登録状態）を維持・復元する
            isRecording = false
            currentShortcut = previousShortcut
            restoreCurrentShortcutRegistration()
            feedbackState = .registrationFailed(newShortcut.displayString)
            isErrorFeedback = true
            return false
        }
    }

    /// 既定ショートカット（⌥⇧O）へ戻し、即時登録・保存する
    /// - Returns: 既定値の登録に成功した場合は true
    @discardableResult
    func resetToDefault() -> Bool {
        applyShortcut(.defaultShortcut)
    }

    /// グローバルショートカットを解除・無効化して永続化する
    func clearShortcut() {
        hotKeyService.unregister()
        currentShortcut = nil
        store.saveShortcut(nil)
        isRecording = false
        isRegistered = false
        feedbackState = nil
        isErrorFeedback = false
    }

    /// 録音キャンセルや登録失敗後に、現在保持している有効なショートカットの再登録を試みる
    private func restoreCurrentShortcutRegistration() {
        guard let currentShortcut else {
            hotKeyService.unregister()
            isRegistered = false
            return
        }

        do {
            try hotKeyService.register(currentShortcut)
            isRegistered = true
        } catch {
            isRegistered = false
        }
    }

    /// OS からグローバルホットキー押下が通知された際のハンドラ
    private func handleGlobalHotKeyTriggered() {
        // 念のため録音待機中はドロワー表示を行わない
        guard !isRecording else { return }
        onHotKeyPressed?()
    }
}
