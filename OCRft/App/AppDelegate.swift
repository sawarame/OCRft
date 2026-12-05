import AppKit

/// メニューバー常駐ライフサイクルと標準編集メニュー・パネル・グローバルホットキー・画面端ドロップタブ・設定画面・表示言語を管理する AppDelegate
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// 表示言語と OCR 優先言語の設定・永続化・即時反映を管理するマネージャ
    private var languageManager: AppLanguageManager?
    /// 言語変更リスナーの解除用トークン
    private var languageObserverToken: UUID?
    /// グローバルショートカットの登録・録音・永続化を管理するマネージャ
    private var hotKeyManager: HotKeyManager?
    /// 画面端ドロップタブの設定・永続化を管理するマネージャ
    private var dropTabSettingsManager: DropTabSettingsManager?
    /// ログイン時自動起動の状態同期・登録解除を管理するマネージャ
    private var launchAtLoginManager: LaunchAtLoginManager?
    /// 画面端ドロップタブウィンドウ制御コントローラ
    private var dropTabWindowController: DropTabWindowController?
    /// 他アプリでの画像ドラッグ開始・終了を監視するサービス
    private var globalDragMonitor: GlobalDragMonitor?
    /// クリップボードへの新規画像コピーを監視するサービス
    private var clipboardImageMonitor: ClipboardImageMonitor?
    /// 設定ウィンドウ制御コントローラ
    private var settingsWindowController: SettingsWindowController?
    /// メニューバーおよびフローティングパネル制御コントローラ
    private var panelWindowController: PanelWindowController?

    /// アプリ起動完了時に Dock 非表示設定・言語マネージャ・編集メニュー・グローバルホットキー・画面端タブ・クリップボード監視・設定画面・メニューバー常駐パネルを初期化する
    /// - Parameter notification: 起動完了通知
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Dock にアイコンを表示しないメニューバー専用アプリとして動作させる
        NSApp.setActivationPolicy(.accessory)

        let languageManager = AppLanguageManager()
        setupMinimalEditMenu(using: languageManager)
        self.languageObserverToken = languageManager.addLanguageChangeListener { [weak self, weak languageManager] _ in
            guard let self, let languageManager else { return }
            self.setupMinimalEditMenu(using: languageManager)
        }

        let hotKeyManager = HotKeyManager(languageManager: languageManager)
        let dropTabSettingsManager = DropTabSettingsManager()
        let launchAtLoginManager = LaunchAtLoginManager(languageManager: languageManager)
        let dropTabController = DropTabWindowController(languageManager: languageManager)
        let dragMonitor = GlobalDragMonitor()
        let clipboardMonitor = ClipboardImageMonitor()
        let settingsController = SettingsWindowController(
            hotKeyManager: hotKeyManager,
            dropTabSettingsManager: dropTabSettingsManager,
            languageManager: languageManager,
            launchAtLoginManager: launchAtLoginManager
        )
        let drawerViewModel = OCRDrawerViewModel(languageManager: languageManager)
        let panelController = PanelWindowController(
            viewModel: drawerViewModel,
            languageManager: languageManager,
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
            dropTabController?.hideDragDropTabIfVisible(animated: true)
        }

        // メインドロワー表示中または画像ドラッグセッション中はクリップボード起動タブを表示しない
        clipboardMonitor.shouldSuppressNotification = { [weak panelController, weak dragMonitor] in
            panelController?.isPanelVisible == true || dragMonitor?.isDragSessionActive == true
        }

        clipboardMonitor.onClipboardImageDetected = { [weak dropTabController, weak dropTabSettingsManager] cursorLocation, _ in
            guard let settingsManager = dropTabSettingsManager, settingsManager.isClipboardTabEnabled else { return }
            dropTabController?.showClipboardTab(at: cursorLocation, edge: settingsManager.edge)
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

        dropTabController.onClipboardTabClicked = { [weak panelController] context in
            guard let panelController else { return }
            // クリップボード起動タブのクリック時は同画面端付近へドロワーを開き、明示的にクリップボード画像を解析する
            panelController.showPanel(
                atEdge: context.edge,
                anchorTabFrame: context.tabFrame,
                screenVisibleFrame: context.screenVisibleFrame,
                skipClipboardAutoAnalysis: true
            )
            panelController.viewModel.pasteFromClipboard()
        }

        // 設定画面からの ON/OFF および左右位置変更を即時反映する
        dropTabSettingsManager.onSettingsChanged = { [weak dragMonitor, weak clipboardMonitor, weak dropTabController] settings in
            if settings.isEnabled {
                dragMonitor?.start()
            } else {
                dragMonitor?.stop()
                dropTabController?.hideDragDropTabIfVisible(animated: false)
            }

            if settings.isClipboardTabEnabled {
                clipboardMonitor?.start()
            } else {
                clipboardMonitor?.stop()
                dropTabController?.hideClipboardTabIfVisible(animated: false)
            }

            if settings.isAnyTabFeatureEnabled {
                dropTabController?.updateEdgeIfVisible(settings.edge)
            }
        }

        self.languageManager = languageManager
        self.hotKeyManager = hotKeyManager
        self.dropTabSettingsManager = dropTabSettingsManager
        self.launchAtLoginManager = launchAtLoginManager
        self.dropTabWindowController = dropTabController
        self.globalDragMonitor = dragMonitor
        self.clipboardImageMonitor = clipboardMonitor
        self.settingsWindowController = settingsController
        self.panelWindowController = panelController

        // 保存済みショートカット（未保存時は既定値 ⌥⇧O、無効化時は未登録）を起動時に反映する
        hotKeyManager.activateOnLaunch()

        // 画面端ドロップタブが有効な場合は起動時にドラッグ監視を開始する
        if dropTabSettingsManager.isEnabled {
            dragMonitor.start()
        }

        // クリップボード起動タブが有効な場合は起動時にクリップボード監視を開始する
        if dropTabSettingsManager.isClipboardTabEnabled {
            clipboardMonitor.start()
        }
    }

    /// アプリ終了時にグローバルホットキー登録・ドラッグ監視・クリップボード監視・イベントモニター・言語変更リスナーを確実に解除する
    /// - Parameter notification: 終了通知
    func applicationWillTerminate(_ notification: Notification) {
        if let token = languageObserverToken {
            languageManager?.removeLanguageChangeListener(token)
            languageObserverToken = nil
        }
        globalDragMonitor?.stop()
        clipboardImageMonitor?.stop()
        dropTabWindowController?.cleanup()
        hotKeyManager?.deactivateOnTerminate()
        launchAtLoginManager?.cleanup()
        settingsWindowController?.cleanup()
        panelWindowController?.cleanup()
    }

    /// 設定ウィンドウを前面表示するアクション
    @objc private func openSettingsAction() {
        settingsWindowController?.showSettings()
    }

    /// LSUIElement アプリでも設定画面呼び出しや TextEditor の編集操作が機能するよう最小メニューを現在言語で構築する
    /// - Parameter languageManager: メニュー項目のローカライズに使用する言語マネージャ
    private func setupMinimalEditMenu(using languageManager: AppLanguageManager) {
        let mainMenu = NSMenu()

        // アプリメニュー（設定・終了）
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "OCRft")
        let settingsItem = NSMenuItem(
            title: languageManager.localizedString("menu.settings"),
            action: #selector(openSettingsAction),
            keyEquivalent: ","
        )
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: languageManager.localizedString("menu.quit"),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // 編集メニュー（Undo / Redo / Cut / Copy / Paste / Select All）
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: languageManager.localizedString("menu.edit"))

        editMenu.addItem(
            withTitle: languageManager.localizedString("menu.undo"),
            action: Selector(("undo:")),
            keyEquivalent: "z"
        )
        editMenu.addItem(
            withTitle: languageManager.localizedString("menu.redo"),
            action: Selector(("redo:")),
            keyEquivalent: "Z"
        )
        editMenu.addItem(.separator())
        editMenu.addItem(
            withTitle: languageManager.localizedString("menu.cut"),
            action: #selector(NSText.cut(_:)),
            keyEquivalent: "x"
        )
        editMenu.addItem(
            withTitle: languageManager.localizedString("menu.copy"),
            action: #selector(NSText.copy(_:)),
            keyEquivalent: "c"
        )
        editMenu.addItem(
            withTitle: languageManager.localizedString("menu.paste"),
            action: #selector(NSText.paste(_:)),
            keyEquivalent: "v"
        )
        editMenu.addItem(
            withTitle: languageManager.localizedString("menu.select_all"),
            action: #selector(NSText.selectAll(_:)),
            keyEquivalent: "a"
        )

        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)
        NSApp.mainMenu = mainMenu
    }
}
