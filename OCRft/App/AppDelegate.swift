import AppKit

/// メニューバー常駐ライフサイクルと標準編集メニュー・パネル・グローバルホットキー・画面端ドロップタブ・設定画面を管理する AppDelegate
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// グローバルショートカットの登録・録音・永続化を管理するマネージャ
    private var hotKeyManager: HotKeyManager?
    /// 画面端ドロップタブの設定・永続化を管理するマネージャ
    private var dropTabSettingsManager: DropTabSettingsManager?
    /// 画面端ドロップタブウィンドウ制御コントローラ
    private var dropTabWindowController: DropTabWindowController?
    /// 他アプリでの画像ドラッグ開始・終了を監視するサービス
    private var globalDragMonitor: GlobalDragMonitor?
    /// 設定ウィンドウ制御コントローラ
    private var settingsWindowController: SettingsWindowController?
    /// メニューバーおよびフローティングパネル制御コントローラ
    private var panelWindowController: PanelWindowController?

    /// アプリ起動完了時に Dock 非表示設定・編集メニュー・グローバルホットキー・画面端ドロップタブ・設定画面・メニューバー常駐パネルを初期化する
    /// - Parameter notification: 起動完了通知
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Dock にアイコンを表示しないメニューバー専用アプリとして動作させる
        NSApp.setActivationPolicy(.accessory)
        setupMinimalEditMenu()

        let hotKeyManager = HotKeyManager()
        let dropTabSettingsManager = DropTabSettingsManager()
        let dropTabController = DropTabWindowController()
        let dragMonitor = GlobalDragMonitor()
        let settingsController = SettingsWindowController(
            hotKeyManager: hotKeyManager,
            dropTabSettingsManager: dropTabSettingsManager
        )
        let panelController = PanelWindowController(
            onOpenSettings: { [weak settingsController] in
                settingsController?.showSettings()
            }
        )

        hotKeyManager.onHotKeyPressed = { [weak panelController] in
            panelController?.showPanel()
        }

        // メインドロワーがすでに表示中の場合はドロップタブを表示しない
        dragMonitor.shouldSuppressDrag = { [weak panelController] in
            panelController?.isPanelVisible == true
        }

        dragMonitor.onDragStarted = { [weak dropTabController, weak dropTabSettingsManager] cursorLocation in
            guard let settingsManager = dropTabSettingsManager, settingsManager.isEnabled else { return }
            dropTabController?.showTab(at: cursorLocation, edge: settingsManager.edge)
        }

        dragMonitor.onDragEnded = { [weak dropTabController] in
            dropTabController?.hideTab(animated: true)
        }

        dropTabController.onDragEnded = { [weak dragMonitor] in
            dragMonitor?.notifyDragEnded()
        }

        dropTabController.onDropContextReceived = { [weak panelController, weak dragMonitor] context in
            dragMonitor?.notifyDragEnded()
            guard let panelController else { return }
            // ドロップタブ経由ではクリップボード自動解析をスキップし、ドロップ画像の解析を優先する
            panelController.showPanel(
                atEdge: context.edge,
                anchorTabFrame: context.tabFrame,
                screenVisibleFrame: context.screenVisibleFrame,
                skipClipboardAutoAnalysis: true
            )
            panelController.viewModel.applyDroppedImageSource(context.source)
        }

        // 設定画面からの ON/OFF および左右位置変更を即時反映する
        dropTabSettingsManager.onSettingsChanged = { [weak dragMonitor, weak dropTabController] settings in
            if settings.isEnabled {
                dragMonitor?.start()
                dropTabController?.updateEdgeIfVisible(settings.edge)
            } else {
                dragMonitor?.stop()
                dropTabController?.hideTab(animated: false)
            }
        }

        self.hotKeyManager = hotKeyManager
        self.dropTabSettingsManager = dropTabSettingsManager
        self.dropTabWindowController = dropTabController
        self.globalDragMonitor = dragMonitor
        self.settingsWindowController = settingsController
        self.panelWindowController = panelController

        // 保存済みショートカット（未保存時は既定値 ⌥⇧O、無効化時は未登録）を起動時に反映する
        hotKeyManager.activateOnLaunch()

        // 画面端ドロップタブが有効な場合は起動時にドラッグ監視を開始する
        if dropTabSettingsManager.isEnabled {
            dragMonitor.start()
        }
    }

    /// アプリ終了時にグローバルホットキー登録・ドラッグ監視・イベントモニターを確実に解除する
    /// - Parameter notification: 終了通知
    func applicationWillTerminate(_ notification: Notification) {
        globalDragMonitor?.stop()
        dropTabWindowController?.cleanup()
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
