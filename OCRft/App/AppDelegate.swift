import AppKit

/// メニューバー常駐ライフサイクルと標準編集メニュー・パネル・グローバルホットキー・設定画面を管理する AppDelegate
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// グローバルショートカットの登録・録音・永続化を管理するマネージャ
    private var hotKeyManager: HotKeyManager?
    /// 設定ウィンドウ制御コントローラ
    private var settingsWindowController: SettingsWindowController?
    /// メニューバーおよびフローティングパネル制御コントローラ
    private var panelWindowController: PanelWindowController?

    /// アプリ起動完了時に Dock 非表示設定・編集メニュー・グローバルホットキー・設定画面・メニューバー常駐パネルを初期化する
    /// - Parameter notification: 起動完了通知
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Dock にアイコンを表示しないメニューバー専用アプリとして動作させる
        NSApp.setActivationPolicy(.accessory)
        setupMinimalEditMenu()

        let hotKeyManager = HotKeyManager()
        let settingsController = SettingsWindowController(hotKeyManager: hotKeyManager)
        let panelController = PanelWindowController(
            onOpenSettings: { [weak settingsController] in
                settingsController?.showSettings()
            }
        )

        hotKeyManager.onHotKeyPressed = { [weak panelController] in
            panelController?.showPanel()
        }

        self.hotKeyManager = hotKeyManager
        self.settingsWindowController = settingsController
        self.panelWindowController = panelController

        // 保存済みショートカット（未保存時は既定値 ⌥⇧O、無効化時は未登録）を起動時に反映する
        hotKeyManager.activateOnLaunch()
    }

    /// アプリ終了時にグローバルホットキー登録およびイベントモニターを確実に解除する
    /// - Parameter notification: 終了通知
    func applicationWillTerminate(_ notification: Notification) {
        hotKeyManager?.deactivateOnTerminate()
        settingsWindowController?.cleanup()
        panelWindowController?.cleanup()
    }

    /// 設定ウィンドウを前面表示するアクション
    @objc private func openSettingsAction() {
        settingsWindowController?.showSettings()
    }

    /// LSUIElement アプリでも設定画面呼び出しや TextEditor の編集操作が機能するよう最小メニューを構築する
    private func setupMinimalEditMenu() {
        let mainMenu = NSMenu()

        // アプリメニュー（設定・終了）
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "OCRft")
        let settingsItem = NSMenuItem(
            title: "設定...",
            action: #selector(openSettingsAction),
            keyEquivalent: ","
        )
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "OCRft を終了",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // 編集メニュー（Undo / Redo / Cut / Copy / Paste / Select All）
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "編集")

        editMenu.addItem(withTitle: "取り消す", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "やり直す", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "カット", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "コピー", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "ペースト", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "すべてを選択", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)
        NSApp.mainMenu = mainMenu
    }
}
