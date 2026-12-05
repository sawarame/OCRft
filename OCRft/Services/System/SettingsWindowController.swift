import AppKit
import SwiftUI

/// 一般設定（表示言語・ログイン時自動起動）・グローバルショートカット・画面端ドロップタブを設定するための専用設定ウィンドウコントローラ
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    /// 設定ウィンドウの標準サイズ（多言語テキストが見切れない余裕を持たせたサイズ）
    private static let windowSize = NSSize(width: 480, height: 600)

    /// グローバルショートカット管理マネージャ
    private let hotKeyManager: HotKeyManager
    /// 画面端ドロップタブ設定管理マネージャ
    private let dropTabSettingsManager: DropTabSettingsManager
    /// 表示言語管理マネージャ
    private let languageManager: AppLanguageManager
    /// ログイン時自動起動管理マネージャ
    private let launchAtLoginManager: LaunchAtLoginManager
    /// 言語変更リスナー解除用トークン
    private var languageObserverToken: UUID?
    /// 設定表示用の NSWindow インスタンス
    private var window: NSWindow?
    /// 録音中およびウィンドウ閉じるショートカットを処理するローカルイベントモニター
    private var keyEventMonitor: Any?

    /// SettingsWindowController を初期化する
    /// - Parameter hotKeyManager: 共有する HotKeyManager インスタンス
    /// - Parameter dropTabSettingsManager: 共有する DropTabSettingsManager インスタンス
    /// - Parameter languageManager: 共有する AppLanguageManager インスタンス
    /// - Parameter launchAtLoginManager: 共有する LaunchAtLoginManager インスタンス（省略時は言語マネージャを共有して新規生成）
    init(
        hotKeyManager: HotKeyManager,
        dropTabSettingsManager: DropTabSettingsManager = DropTabSettingsManager(),
        languageManager: AppLanguageManager = AppLanguageManager(),
        launchAtLoginManager: LaunchAtLoginManager? = nil
    ) {
        self.hotKeyManager = hotKeyManager
        self.dropTabSettingsManager = dropTabSettingsManager
        self.languageManager = languageManager
        self.launchAtLoginManager = launchAtLoginManager ?? LaunchAtLoginManager(languageManager: languageManager)
        super.init()
        self.languageObserverToken = self.languageManager.addLanguageChangeListener { [weak self] _ in
            self?.updateLocalizedWindowTitle()
        }
    }

    /// 設定ウィンドウのタイトルを現在言語へ即時更新する
    func updateLocalizedWindowTitle() {
        window?.title = languageManager.localizedString("settings.window_title")
    }

    /// 設定ウィンドウを他アプリおよびフローティングドロワーより確実に前面表示し、キーフォーカスを取得する
    func showSettings() {
        if window == nil {
            setupWindow()
        }
        guard let window else { return }

        updateLocalizedWindowTitle()
        // 外部のシステム設定で変更されたログイン項目状態を最新化する
        launchAtLoginManager.refreshStatus(clearError: true)

        if !window.isVisible {
            positionWindowCentered(window)
        }

        // LSUIElement = true（.accessory）環境でも前面化・フォーカス取得を確実に行う
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    /// 設定ウィンドウとローカルキーボードモニターおよび言語変更リスナーを明示的にクリーンアップする
    func cleanup() {
        if let token = languageObserverToken {
            languageManager.removeLanguageChangeListener(token)
            languageObserverToken = nil
        }
        if hotKeyManager.isRecording {
            hotKeyManager.cancelRecording()
        }
        if let monitor = keyEventMonitor {
            NSEvent.removeMonitor(monitor)
            keyEventMonitor = nil
        }
        window?.close()
    }

    /// 設定ウィンドウが閉じられる直前に、録音待機中であれば解除して既存ホットキーを復帰する
    /// - Parameter notification: ウィンドウクローズ通知
    func windowWillClose(_ notification: Notification) {
        if hotKeyManager.isRecording {
            hotKeyManager.cancelRecording()
        }
    }

    /// 設定ウィンドウがキーフォーカスを再取得した際、外部のシステム設定で変更されたログイン項目状態を再同期する
    /// - Parameter notification: フォーカス取得通知
    func windowDidBecomeKey(_ notification: Notification) {
        launchAtLoginManager.refreshStatus()
    }

    /// 設定ウィンドウがキーフォーカスを失った際、録音待機中であればキャンセルして既存ホットキーを復帰する
    /// - Parameter notification: フォーカス喪失通知
    func windowDidResignKey(_ notification: Notification) {
        if hotKeyManager.isRecording {
            hotKeyManager.cancelRecording()
        }
    }

    /// 設定ウィンドウ本体とホストする SettingsView を初期化する
    private func setupWindow() {
        let contentRect = NSRect(origin: .zero, size: Self.windowSize)
        let settingsWindow = NSWindow(
            contentRect: contentRect,
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        settingsWindow.title = languageManager.localizedString("settings.window_title")
        // フローティングドロワー（.floating）の背後に隠れないよう同レベルに設定する
        settingsWindow.level = .floating
        settingsWindow.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        settingsWindow.isReleasedWhenClosed = false
        settingsWindow.hidesOnDeactivate = false
        settingsWindow.delegate = self

        let rootView = SettingsView(
            hotKeyManager: hotKeyManager,
            dropTabSettingsManager: dropTabSettingsManager,
            languageManager: languageManager,
            launchAtLoginManager: launchAtLoginManager
        )
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.frame = contentRect
        settingsWindow.contentView = hostingView

        self.window = settingsWindow
        installKeyEventMonitor()
    }

    /// アクティブディスプレイの中央付近へ設定ウィンドウを配置する
    /// - Parameter window: 配置対象の NSWindow
    private func positionWindowCentered(_ window: NSWindow) {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = Self.windowSize
        let originX = visibleFrame.midX - size.width / 2.0
        let originY = visibleFrame.midY - size.height / 2.0
        window.setFrame(NSRect(origin: NSPoint(x: originX, y: originY), size: size), display: true)
    }

    /// 設定ウィンドウがキー状態のときに録音用キー入力および Cmd+W を捕捉するモニターを登録する
    private func installKeyEventMonitor() {
        guard keyEventMonitor == nil else { return }

        keyEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let windowNumber = event.windowNumber
            let keyCode = event.keyCode
            let modifierFlags = event.modifierFlags
            let characters = event.charactersIgnoringModifiers

            let shouldConsume = MainActor.assumeIsolated {
                self?.handleKeyDown(
                    windowNumber: windowNumber,
                    keyCode: keyCode,
                    modifierFlags: modifierFlags,
                    charactersIgnoringModifiers: characters
                ) ?? false
            }
            return shouldConsume ? nil : event
        }
    }

    /// 設定ウィンドウのキーダウンイベントを処理する
    /// - Parameter windowNumber: イベント発生元のウィンドウ番号
    /// - Parameter keyCode: 押下されたキーコード
    /// - Parameter modifierFlags: 修飾キーフラグ
    /// - Parameter charactersIgnoringModifiers: 修飾キーを除いた文字
    /// - Returns: イベントを消費する場合は true
    private func handleKeyDown(
        windowNumber: Int,
        keyCode: UInt16,
        modifierFlags: NSEvent.ModifierFlags,
        charactersIgnoringModifiers: String?
    ) -> Bool {
        guard let window, window.isVisible, windowNumber == window.windowNumber else {
            return false
        }

        // 録音待機中はすべてのキー入力を HotKeyManager へ委譲し、ビープ音や他コマンドの誤発火を防ぐ
        if hotKeyManager.isRecording {
            return hotKeyManager.handleRecordedKeyDown(
                keyCode: UInt32(keyCode),
                modifierFlags: modifierFlags
            )
        }

        // 非録音時の Cmd+W で設定ウィンドウを閉じる
        let flags = modifierFlags.intersection(.deviceIndependentFlagsMask)
        let commandOnly = flags.intersection([.command, .option, .control, .shift]) == .command
        if commandOnly && charactersIgnoringModifiers?.lowercased() == "w" {
            window.close()
            return true
        }

        return false
    }
}
