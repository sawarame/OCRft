import AppKit
import OCRftCore
import SwiftUI
import WebKit

/// キー入力を受け取れるフローティングドロワー用のカスタム NSPanel サブクラス
final class FloatingDrawerPanel: NSPanel {
    /// キーウィンドウになれるよう true を返す
    /// - Returns: 常に true
    override var canBecomeKey: Bool { true }

    /// メインウィンドウになれるよう true を返す
    /// - Returns: 常に true
    override var canBecomeMain: Bool { true }
}

/// メインポップアップの外側クリック・フォーカス喪失時の自動クローズ可否および二重トグル抑止を判定するポリシー
enum PanelAutoClosePolicy {
    /// ステータスバーアイコンクリック直後の自動クローズに続く再オープンを抑止する猶予秒数
    static let statusItemReopenDebounceInterval: TimeInterval = 0.3

    /// ウィンドウのキーフォーカス喪失またはアプリ非アクティブ化時にポップアップを自動クローズすべきかを判定する
    /// - Parameter isPanelVisible: ポップアップが現在表示中かどうか
    /// - Parameter isPresentingFilePanel: 画像ファイル選択パネル（NSOpenPanel）を表示中かどうか
    /// - Parameter hasAttachedSheet: ポップアップにモーダルシートがアタッチされているかどうか
    /// - Parameter isShowingStatusContextMenu: ステータスバーアイコンの右クリックメニューを表示中かどうか
    /// - Parameter isClickingStatusItem: ステータスバーアイコン上でマウスボタンが押下中かどうか
    /// - Parameter hasVisiblePopover: ポップアップ階層内にリンク入力ポップオーバー等の可視子ウィンドウが表示中かどうか
    /// - Returns: 自動クローズすべき場合は true
    static func shouldAutoCloseOnFocusLoss(
        isPanelVisible: Bool,
        isPresentingFilePanel: Bool,
        hasAttachedSheet: Bool,
        isShowingStatusContextMenu: Bool,
        isClickingStatusItem: Bool,
        hasVisiblePopover: Bool = false
    ) -> Bool {
        guard isPanelVisible else { return false }
        if isPresentingFilePanel || hasAttachedSheet || isShowingStatusContextMenu || isClickingStatusItem || hasVisiblePopover {
            return false
        }
        return true
    }

    /// マウスダウンイベント発生時にポップアップを自動クローズすべきかを判定する
    /// - Parameter isPanelVisible: ポップアップが現在表示中かどうか
    /// - Parameter isPresentingFilePanel: 画像ファイル選択パネル（NSOpenPanel）を表示中かどうか
    /// - Parameter hasAttachedSheet: ポップアップにモーダルシートがアタッチされているかどうか
    /// - Parameter isShowingStatusContextMenu: ステータスバーアイコンの右クリックメニューを表示中かどうか
    /// - Parameter isInsidePanelHierarchy: クリック対象がポップアップ本体またはその子ウィンドウ・シート内かどうか
    /// - Parameter isInsideStatusItem: クリック対象がステータスバーアイコン領域内かどうか
    /// - Parameter eventTimestamp: マウスダウンイベントのシステム稼働タイムスタンプ（取得不可時は nil）
    /// - Parameter lastPresentedUptime: 直近にポップアップを表示した時刻のシステム稼働時間（未表示時は nil）
    /// - Returns: 自動クローズすべき場合は true
    static func shouldAutoCloseOnMouseDown(
        isPanelVisible: Bool,
        isPresentingFilePanel: Bool,
        hasAttachedSheet: Bool,
        isShowingStatusContextMenu: Bool,
        isInsidePanelHierarchy: Bool,
        isInsideStatusItem: Bool,
        eventTimestamp: TimeInterval?,
        lastPresentedUptime: TimeInterval?
    ) -> Bool {
        guard isPanelVisible else { return false }
        if isPresentingFilePanel || hasAttachedSheet || isShowingStatusContextMenu {
            return false
        }
        if isInsidePanelHierarchy || isInsideStatusItem {
            return false
        }
        // パネル表示前に発生してキューに残っていた古いマウスダウンイベントでは誤って閉じない
        if let eventTimestamp, eventTimestamp > 0,
           let lastPresentedUptime, eventTimestamp <= lastPresentedUptime {
            return false
        }
        return true
    }

    /// ステータスバーアイコンの左クリック時に、直前の自動クローズに伴う二重トグル再表示を抑止すべきかを判定する
    /// - Parameter isPanelVisible: クリック時点でポップアップが表示中かどうか
    /// - Parameter lastAutoCloseOnStatusItemUptime: ステータスバーアイコン上にカーソルがある状態で自動クローズした時刻
    /// - Parameter currentUptime: 現在のシステム稼働時間
    /// - Parameter debounceInterval: 再表示を抑止する猶予秒数
    /// - Returns: 再表示を抑止して閉じた状態を維持すべき場合は true
    static func shouldSuppressStatusItemReopen(
        isPanelVisible: Bool,
        lastAutoCloseOnStatusItemUptime: TimeInterval?,
        currentUptime: TimeInterval,
        debounceInterval: TimeInterval = statusItemReopenDebounceInterval
    ) -> Bool {
        guard !isPanelVisible, let lastAutoCloseOnStatusItemUptime else {
            return false
        }
        let elapsed = currentUptime - lastAutoCloseOnStatusItemUptime
        return elapsed >= 0 && elapsed <= debounceInterval
    }
}

/// メニューバー常駐アイコン（NSStatusItem）とフローティング NSPanel の表示・キーボード操作・自動クローズを制御するコントローラ
@MainActor
final class PanelWindowController: NSObject, NSWindowDelegate {
    /// パネルの標準サイズ（横幅 440px、高さ 640px）
    private static let panelSize = NSSize(width: 440, height: 640)

    /// ドロワー画面の ViewModel
    let viewModel: OCRDrawerViewModel
    /// 表示言語を管理するマネージャ
    private let languageManager: AppLanguageManager
    /// 言語変更リスナー解除用トークン
    private var languageObserverToken: UUID?
    /// 設定ウィンドウを開くコールバック
    private let onOpenSettings: (() -> Void)?
    /// システム稼働時間を取得するクロージャ（単体テストで時刻を制御可能）
    private let uptimeProvider: () -> TimeInterval
    /// メニューバー常駐アイテム
    private var statusItem: NSStatusItem?
    /// フローティングパネル本体
    private var panel: FloatingDrawerPanel?
    /// キーボードショートカット用のローカルイベントモニター
    private var keyEventMonitor: Any?
    /// 他アプリ・デスクトップ上のパネル外クリックを監視するグローバルイベントモニター
    private var globalMouseDownMonitor: Any?
    /// 自アプリ内でのパネル外クリックを監視するローカルイベントモニター
    private var localMouseDownMonitor: Any?
    /// アプリ非アクティブ化（⌘Tab 等の他アプリ切替）を監視する通知オブザーバ
    private var resignActiveObserver: NSObjectProtocol?
    /// 画像ファイル選択用の NSOpenPanel シートを表示中かどうか
    private(set) var isPresentingFilePanel: Bool = false
    /// ステータスバーアイコンの右クリックコンテキストメニューを表示中かどうか
    private(set) var isShowingStatusContextMenu: Bool = false
    /// 直近にポップアップを表示した時刻のシステム稼働時間
    private var lastPresentedUptime: TimeInterval?
    /// ステータスバーアイコン上にカーソルがある状態で自動クローズした時刻
    private var lastAutoCloseOnStatusItemUptime: TimeInterval?

    /// PanelWindowController を初期化する
    /// - Parameter viewModel: 使用する OCRDrawerViewModel
    /// - Parameter languageManager: 表示言語を管理する AppLanguageManager（省略時は viewModel のマネージャを共用）
    /// - Parameter onOpenSettings: 設定ウィンドウを開くコールバック
    /// - Parameter uptimeProvider: システム稼働時間取得クロージャ（既定は ProcessInfo.processInfo.systemUptime）
    /// - Returns: 初期化された PanelWindowController インスタンス
    init(
        viewModel: OCRDrawerViewModel = OCRDrawerViewModel(),
        languageManager: AppLanguageManager? = nil,
        onOpenSettings: (() -> Void)? = nil,
        uptimeProvider: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.viewModel = viewModel
        self.languageManager = languageManager ?? viewModel.languageManager
        self.onOpenSettings = onOpenSettings
        self.uptimeProvider = uptimeProvider
        super.init()
        setupStatusItem()
        setupPanel()
        installKeyEventMonitor()
        installResignActiveObserver()
        self.languageObserverToken = self.languageManager.addLanguageChangeListener { [weak self] _ in
            self?.updateLocalizedChrome()
        }
    }

    /// アプリ終了時にイベントモニター・通知オブザーバおよび言語変更リスナーを解除する
    func cleanup() {
        if let token = languageObserverToken {
            languageManager.removeLanguageChangeListener(token)
            languageObserverToken = nil
        }
        if let monitor = keyEventMonitor {
            NSEvent.removeMonitor(monitor)
            keyEventMonitor = nil
        }
        removeOutsideClickMonitors()
        if let observer = resignActiveObserver {
            NotificationCenter.default.removeObserver(observer)
            resignActiveObserver = nil
        }
        isPresentingFilePanel = false
        isShowingStatusContextMenu = false
        lastAutoCloseOnStatusItemUptime = nil
    }

    /// ステータスアイテムのツールチップ等を現在言語へ即時更新する
    func updateLocalizedChrome() {
        statusItem?.button?.toolTip = languageManager.localizedString("status_bar.tooltip")
    }

    /// メニューバー常駐アイコン（NSStatusItem）をセットアップする
    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(
                systemSymbolName: "doc.text.viewfinder",
                accessibilityDescription: "OCRft"
            )
            image?.isTemplate = true
            button.image = image
            button.toolTip = languageManager.localizedString("status_bar.tooltip")
            button.target = self
            button.action = #selector(handleStatusItemClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item
    }

    /// フローティング NSPanel とホストする DrawerView を初期化する
    private func setupPanel() {
        let contentRect = NSRect(origin: .zero, size: Self.panelSize)
        let styleMask: NSWindow.StyleMask = [
            .titled,
            .closable,
            .utilityWindow,
            .fullSizeContentView
        ]
        let drawerPanel = FloatingDrawerPanel(
            contentRect: contentRect,
            styleMask: styleMask,
            backing: .buffered,
            defer: false
        )
        drawerPanel.title = "OCRft"
        drawerPanel.titleVisibility = .hidden
        drawerPanel.titlebarAppearsTransparent = true
        drawerPanel.titlebarSeparatorStyle = .none
        drawerPanel.isFloatingPanel = true
        drawerPanel.level = .floating
        drawerPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        drawerPanel.isReleasedWhenClosed = false
        drawerPanel.hidesOnDeactivate = false
        drawerPanel.isMovableByWindowBackground = true
        // 左上の赤い閉じるボタンを含む標準ウィンドウボタンをすべて非表示にし、DrawerView 右上の閉じるボタンへ集約する
        drawerPanel.standardWindowButton(.closeButton)?.isHidden = true
        drawerPanel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        drawerPanel.standardWindowButton(.zoomButton)?.isHidden = true
        drawerPanel.delegate = self

        let rootView = DrawerView(
            viewModel: viewModel,
            onCopyAndClose: { [weak self] in
                self?.copyAndClosePanel()
            },
            onOpenFile: { [weak self] in
                self?.openFileDialog()
            },
            onOpenSettings: { [weak self] in
                self?.openSettingsFromPanel()
            },
            onClose: { [weak self] in
                self?.hidePanel()
            }
        )
        let hostingView = NSHostingView(rootView: rootView)
        // 固定サイズかつ .fullSizeContentView のパネルで NSHostingView がウィンドウ制約と循環しないようコンテナビュー経由で配置する
        hostingView.sizingOptions = []
        hostingView.safeAreaRegions = []
        hostingView.frame = NSRect(origin: .zero, size: contentRect.size)
        hostingView.autoresizingMask = [.width, .height]

        let containerView = NSView(frame: contentRect)
        containerView.addSubview(hostingView)
        drawerPanel.contentView = containerView

        panel = drawerPanel
    }

    /// DrawerView 表示時のキーボードショートカットをローカルイベントモニターで捕捉する
    private func installKeyEventMonitor() {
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

    /// アプリ非アクティブ化（他アプリへのフォーカス移動）を監視する通知オブザーバを登録する
    private func installResignActiveObserver() {
        guard resignActiveObserver == nil else { return }
        resignActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: NSApp,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleApplicationDidResignActive()
            }
        }
    }

    /// パネル表示中のみ外側クリックを監視するグローバル・ローカルのマウスダウンモニターを登録する
    private func installOutsideClickMonitors() {
        if globalMouseDownMonitor == nil {
            globalMouseDownMonitor = NSEvent.addGlobalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
            ) { [weak self] event in
                let eventTimestamp = event.timestamp
                let screenPoint = NSEvent.mouseLocation
                Task { @MainActor [weak self] in
                    self?.handleGlobalMouseDown(
                        at: screenPoint,
                        eventTimestamp: eventTimestamp
                    )
                }
            }
        }

        if localMouseDownMonitor == nil {
            localMouseDownMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
            ) { [weak self] event in
                let eventWindow = event.window
                let eventTimestamp = event.timestamp
                let screenPoint = NSEvent.mouseLocation
                MainActor.assumeIsolated {
                    self?.handleLocalMouseDown(
                        window: eventWindow,
                        screenPoint: screenPoint,
                        eventTimestamp: eventTimestamp
                    )
                }
                return event
            }
        }
    }

    /// パネル外クリック監視用のグローバル・ローカルイベントモニターを解除する
    private func removeOutsideClickMonitors() {
        if let monitor = globalMouseDownMonitor {
            NSEvent.removeMonitor(monitor)
            globalMouseDownMonitor = nil
        }
        if let monitor = localMouseDownMonitor {
            NSEvent.removeMonitor(monitor)
            localMouseDownMonitor = nil
        }
    }

    /// ステータスアイテムのクリック（左クリック: 開閉トグル、右クリック: コンテキストメニュー）を処理する
    /// - Parameter sender: クリック元オブジェクト
    @objc private func handleStatusItemClick(_ sender: Any?) {
        guard let event = NSApp.currentEvent else {
            handleStatusItemLeftClick()
            return
        }

        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showStatusContextMenu()
        } else {
            handleStatusItemLeftClick()
        }
    }

    /// ステータスアイテム左クリック時の開閉トグルを二重トグル防止付きで処理する
    func handleStatusItemLeftClick() {
        if PanelAutoClosePolicy.shouldSuppressStatusItemReopen(
            isPanelVisible: isPanelVisible,
            lastAutoCloseOnStatusItemUptime: lastAutoCloseOnStatusItemUptime,
            currentUptime: uptimeProvider()
        ) {
            lastAutoCloseOnStatusItemUptime = nil
            return
        }
        lastAutoCloseOnStatusItemUptime = nil
        togglePanel()
    }

    /// ステータスアイテム右クリック時のコンテキストメニューを表示する
    private func showStatusContextMenu() {
        guard let statusItem else { return }
        let menu = NSMenu()

        let toggleTitle = (panel?.isVisible == true)
            ? languageManager.localizedString("status_bar.close")
            : languageManager.localizedString("status_bar.open")
        let toggleItem = NSMenuItem(
            title: toggleTitle,
            action: #selector(togglePanelAction),
            keyEquivalent: ""
        )
        toggleItem.target = self
        menu.addItem(toggleItem)

        let openItem = NSMenuItem(
            title: languageManager.localizedString("status_bar.open_image"),
            action: #selector(openFileMenuAction),
            keyEquivalent: "o"
        )
        openItem.target = self
        menu.addItem(openItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(
            title: languageManager.localizedString("menu.settings"),
            action: #selector(openSettingsMenuAction),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: languageManager.localizedString("menu.quit"),
            action: #selector(quitApplicationAction),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        isShowingStatusContextMenu = true
        defer {
            isShowingStatusContextMenu = false
            // 次回の左クリックを通常アクションで受けるためメニュー参照を戻す
            statusItem.menu = nil
        }
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
    }

    /// メニュー項目からパネル開閉を行うアクション
    @objc private func togglePanelAction() {
        togglePanel()
    }

    /// メニュー項目から画像ファイル選択パネルを開くアクション
    @objc private func openFileMenuAction() {
        showPanel()
        openFileDialog()
    }

    /// メニュー項目から設定ウィンドウを開くアクション
    @objc private func openSettingsMenuAction() {
        openSettingsFromPanel()
    }

    /// メニュー項目からアプリを終了するアクション
    @objc private func quitApplicationAction() {
        NSApp.terminate(nil)
    }

    /// メインドロワーパネルが現在表示中かどうかを返す
    /// - Returns: パネルが表示されていれば true
    var isPanelVisible: Bool {
        panel?.isVisible == true
    }

    /// 内部で保持しているフローティングパネル本体（単体テストでのウィンドウ構成検証用）
    /// - Returns: 初期化済みの NSPanel インスタンス
    var drawerPanel: NSPanel? {
        panel
    }

    /// パネル外クリック監視モニターが現在有効かどうかを返す（単体テストでのライフサイクル検証用）
    /// - Returns: グローバルまたはローカルのマウスダウンモニターが登録されていれば true
    var hasActiveOutsideClickMonitors: Bool {
        globalMouseDownMonitor != nil || localMouseDownMonitor != nil
    }

    /// アプリ非アクティブ化通知オブザーバが現在有効かどうかを返す（単体テストでのライフサイクル検証用）
    /// - Returns: 通知オブザーバが登録されていれば true
    var hasActiveResignActiveObserver: Bool {
        resignActiveObserver != nil
    }

    /// パネルの表示・非表示をトグルする
    func togglePanel() {
        if panel?.isVisible == true {
            hidePanel()
        } else {
            showPanel()
        }
    }

    /// パネルを前面表示（非表示時は所定位置へ配置）し、クリップボード自動解析を実行する
    func showPanel() {
        guard let panel else { return }
        let wasVisible = panel.isVisible
        if !wasVisible {
            positionPanel(panel)
        }
        lastPresentedUptime = uptimeProvider()
        lastAutoCloseOnStatusItemUptime = nil
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        if !wasVisible {
            // テキスト編集中ではない初期状態にして Return での Copy & Close を即座に使えるようにする
            panel.makeFirstResponder(nil)
        }
        installOutsideClickMonitors()
        viewModel.handlePanelPresented()
    }

    /// ドロップタブ経由でパネルをドロップ先の画面端付近へ前面表示する（既定でクリップボード自動解析をスキップ）
    /// - Parameter edge: ドロップを受け付けた画面端（右端 / 左端）
    /// - Parameter anchorTabFrame: ドロップを受け付けたタブの表示フレーム
    /// - Parameter screenVisibleFrame: ドロップ先ディスプレイの可視領域フレーム
    /// - Parameter skipClipboardAutoAnalysis: true の場合、クリップボード自動解析を実行せずドロップ画像を優先する
    func showPanel(
        atEdge edge: DropTabEdge,
        anchorTabFrame: NSRect?,
        screenVisibleFrame: NSRect?,
        skipClipboardAutoAnalysis: Bool = true
    ) {
        guard let panel else { return }
        let wasVisible = panel.isVisible
        let resolvedVisibleFrame = screenVisibleFrame
            ?? (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? DropTabLayoutCalculator.defaultFallbackVisibleFrame

        let targetFrame = DropTabLayoutCalculator.drawerFrame(
            for: edge,
            anchorTabFrame: anchorTabFrame,
            visibleFrame: resolvedVisibleFrame,
            drawerSize: Self.panelSize
        )
        panel.setFrame(targetFrame, display: true)

        lastPresentedUptime = uptimeProvider()
        lastAutoCloseOnStatusItemUptime = nil
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        if !wasVisible {
            panel.makeFirstResponder(nil)
        }
        installOutsideClickMonitors()

        if !skipClipboardAutoAnalysis {
            viewModel.handlePanelPresented()
        }
    }

    /// パネルを非表示にし、パネル外クリック監視モニターを解除する
    func hidePanel() {
        removeOutsideClickMonitors()
        panel?.orderOut(nil)
    }

    /// 現在の出力テキストをクリップボードへコピーし、成功時にパネルを閉じる（プレビュー表示中は未反映のリッチ編集をフラッシュ同期する）
    func copyAndClosePanel() {
        if viewModel.isShowingPreview, viewModel.richTextFlushHandler != nil {
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.viewModel.flushRichTextChangesIfNeeded()
                if self.viewModel.copyCurrentText() {
                    self.hidePanel()
                }
            }
            return
        }

        if viewModel.copyCurrentText() {
            hidePanel()
        }
    }

    /// 画像ファイル選択用の NSOpenPanel を表示する
    func openFileDialog() {
        isPresentingFilePanel = true
        viewModel.openFilePanel(relativeTo: panel) { [weak self] in
            self?.isPresentingFilePanel = false
        }
    }

    /// ポップアップを閉じた上で設定ウィンドウを前面表示する
    func openSettingsFromPanel() {
        hidePanel()
        onOpenSettings?()
    }

    /// フローティングパネルがキーウィンドウでなくなった際に、例外条件に該当しなければ自動クローズする
    /// - Parameter notification: キーフォーカス喪失通知
    func windowDidResignKey(_ notification: Notification) {
        if let targetWindow = notification.object as? NSWindow,
           let panel,
           targetWindow !== panel {
            return
        }
        let cursorLocation = NSEvent.mouseLocation
        let isClickingStatusItem = (NSEvent.pressedMouseButtons != 0) && isPointInsideStatusItemButton(cursorLocation)
        handleFocusLoss(
            isClickingStatusItem: isClickingStatusItem,
            cursorLocation: cursorLocation,
            hasVisiblePopoverOverride: hasVisiblePopoverChildWindow
        )
    }

    /// アプリ全体が非アクティブになった際（⌘Tab 等の他アプリ切替）に、例外条件に該当しなければ自動クローズする
    func handleApplicationDidResignActive() {
        let cursorLocation = NSEvent.mouseLocation
        let isClickingStatusItem = (NSEvent.pressedMouseButtons != 0) && isPointInsideStatusItemButton(cursorLocation)
        handleFocusLoss(
            isClickingStatusItem: isClickingStatusItem,
            cursorLocation: cursorLocation,
            hasVisiblePopoverOverride: false
        )
    }

    /// フォーカス喪失イベントを評価し、自動クローズ条件を満たす場合にパネルを閉じる
    /// - Parameter isClickingStatusItem: ステータスバーアイコン上でマウスボタンが押下中かどうか
    /// - Parameter cursorLocation: フォーカス喪失時点のスクリーン座標カーソル位置
    /// - Parameter isCursorOnStatusItemOverride: テスト用にステータスバーアイコン上判定を明示指定する場合の値
    /// - Parameter hasVisiblePopoverOverride: テストまたは呼び出し元から可視ポップオーバーの有無を明示指定する場合の値
    func handleFocusLoss(
        isClickingStatusItem: Bool = false,
        cursorLocation: NSPoint? = nil,
        isCursorOnStatusItemOverride: Bool? = nil,
        hasVisiblePopoverOverride: Bool? = nil
    ) {
        let hasVisiblePopover = hasVisiblePopoverOverride ?? hasVisiblePopoverChildWindow
        let shouldClose = PanelAutoClosePolicy.shouldAutoCloseOnFocusLoss(
            isPanelVisible: isPanelVisible,
            isPresentingFilePanel: isPresentingFilePanel,
            hasAttachedSheet: panel?.attachedSheet != nil,
            isShowingStatusContextMenu: isShowingStatusContextMenu,
            isClickingStatusItem: isClickingStatusItem,
            hasVisiblePopover: hasVisiblePopover
        )
        guard shouldClose else { return }

        let isCursorOnStatusItem = isCursorOnStatusItemOverride
            ?? cursorLocation.map { isPointInsideStatusItemButton($0) }
            ?? false
        autoClosePanel(isCursorOnStatusItem: isCursorOnStatusItem)
    }

    /// パネル階層内にリンク入力ポップオーバー等の可視子ウィンドウが存在するかどうかを返す
    /// - Returns: 可視子ウィンドウまたはパネル階層内の別キーウィンドウが存在すれば true
    private var hasVisiblePopoverChildWindow: Bool {
        guard let panel else { return false }
        if panel.childWindows?.contains(where: { $0.isVisible }) == true {
            return true
        }
        if let keyWindow = NSApp.keyWindow,
           keyWindow !== panel,
           isWindowInsidePanelHierarchy(keyWindow) {
            return true
        }
        return false
    }

    /// 他アプリ・デスクトップ上でのグローバルマウスダウンイベントを評価し、パネル外クリックであれば自動クローズする
    /// - Parameter screenPoint: クリック発生時のスクリーン座標
    /// - Parameter eventTimestamp: イベント発生時のシステム稼働タイムスタンプ
    func handleGlobalMouseDown(at screenPoint: NSPoint, eventTimestamp: TimeInterval?) {
        let isInsidePanel = panel?.frame.contains(screenPoint) ?? false
        let isInsideStatusItem = isPointInsideStatusItemButton(screenPoint)
        let shouldClose = PanelAutoClosePolicy.shouldAutoCloseOnMouseDown(
            isPanelVisible: isPanelVisible,
            isPresentingFilePanel: isPresentingFilePanel,
            hasAttachedSheet: panel?.attachedSheet != nil,
            isShowingStatusContextMenu: isShowingStatusContextMenu,
            isInsidePanelHierarchy: isInsidePanel,
            isInsideStatusItem: isInsideStatusItem,
            eventTimestamp: eventTimestamp,
            lastPresentedUptime: lastPresentedUptime
        )
        guard shouldClose else { return }
        autoClosePanel(isCursorOnStatusItem: isInsideStatusItem)
    }

    /// 自アプリ内でのローカルマウスダウンイベントを評価し、パネル階層およびステータスバー以外のクリックであれば自動クローズする
    /// - Parameter window: クリック先の NSWindow
    /// - Parameter screenPoint: クリック発生時のスクリーン座標
    /// - Parameter eventTimestamp: イベント発生時のシステム稼働タイムスタンプ
    func handleLocalMouseDown(window: NSWindow?, screenPoint: NSPoint, eventTimestamp: TimeInterval?) {
        let isInsidePanelHierarchy = isWindowInsidePanelHierarchy(window)
            || (window == nil && (panel?.frame.contains(screenPoint) == true))
        let isInsideStatusItem = isWindowStatusItem(window) || isPointInsideStatusItemButton(screenPoint)
        let shouldClose = PanelAutoClosePolicy.shouldAutoCloseOnMouseDown(
            isPanelVisible: isPanelVisible,
            isPresentingFilePanel: isPresentingFilePanel,
            hasAttachedSheet: panel?.attachedSheet != nil,
            isShowingStatusContextMenu: isShowingStatusContextMenu,
            isInsidePanelHierarchy: isInsidePanelHierarchy,
            isInsideStatusItem: isInsideStatusItem,
            eventTimestamp: eventTimestamp,
            lastPresentedUptime: lastPresentedUptime
        )
        guard shouldClose else { return }
        autoClosePanel(isCursorOnStatusItem: isInsideStatusItem)
    }

    /// 単体テスト用にファイル選択パネル表示中フラグを更新する
    /// - Parameter isPresenting: 表示中として扱う場合は true
    func setPresentingFilePanelForTesting(_ isPresenting: Bool) {
        isPresentingFilePanel = isPresenting
    }

    /// 単体テスト用にステータスバー右クリックメニュー表示中フラグを更新する
    /// - Parameter isShowing: 表示中として扱う場合は true
    func setShowingStatusContextMenuForTesting(_ isShowing: Bool) {
        isShowingStatusContextMenu = isShowing
    }

    /// 自動クローズを実行し、ステータスバーアイコン上でのクローズだった場合は二重トグル防止用の時刻を記録する
    /// - Parameter isCursorOnStatusItem: クローズ時点でカーソルがステータスバーアイコン上にあったかどうか
    private func autoClosePanel(isCursorOnStatusItem: Bool) {
        if isCursorOnStatusItem {
            lastAutoCloseOnStatusItemUptime = uptimeProvider()
        }
        hidePanel()
    }

    /// 指定ウィンドウがメインポップアップ本体、アタッチ済みシート、または子ウィンドウのいずれかに該当するかを判定する
    /// - Parameter window: 判定対象の NSWindow
    /// - Returns: ポップアップ階層内のウィンドウであれば true
    private func isWindowInsidePanelHierarchy(_ window: NSWindow?) -> Bool {
        guard let panel, let window else { return false }
        if window === panel {
            return true
        }
        if window === panel.attachedSheet || window.sheetParent === panel {
            return true
        }
        if window.parent === panel {
            return true
        }
        if panel.childWindows?.contains(where: { $0 === window }) == true {
            return true
        }
        return false
    }

    /// 指定ウィンドウが OCRft のステータスバーアイコン用ウィンドウと一致するかを判定する
    /// - Parameter window: 判定対象の NSWindow
    /// - Returns: ステータスバーアイコンのウィンドウであれば true
    private func isWindowStatusItem(_ window: NSWindow?) -> Bool {
        guard let window, let buttonWindow = statusItem?.button?.window else { return false }
        return window === buttonWindow
    }

    /// 指定したスクリーン座標が OCRft のステータスバーアイコン領域内に含まれるかを判定する
    /// - Parameter screenPoint: 判定対象のスクリーン座標
    /// - Returns: ステータスバーアイコン領域内であれば true
    private func isPointInsideStatusItemButton(_ screenPoint: NSPoint) -> Bool {
        guard let button = statusItem?.button,
              let buttonWindow = button.window else {
            return false
        }
        let buttonRect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        return buttonRect.contains(screenPoint)
    }

    /// パネルをステータスアイテム直下（取得できない場合は画面右端）に配置する
    /// - Parameter panel: 配置対象の NSPanel
    private func positionPanel(_ panel: NSPanel) {
        let size = Self.panelSize
        let margin: CGFloat = 12

        // ステータスアイテムのスクリーン座標を基準に配置を試みる
        if let button = statusItem?.button,
           let buttonWindow = button.window {
            let buttonRect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
            let screen = buttonWindow.screen ?? NSScreen.main
            let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

            var originX = buttonRect.midX - size.width / 2.0
            originX = min(originX, visibleFrame.maxX - size.width - margin)
            originX = max(originX, visibleFrame.minX + margin)

            var originY = buttonRect.minY - size.height - 6
            originY = max(originY, visibleFrame.minY + margin)

            panel.setFrame(NSRect(origin: NSPoint(x: originX, y: originY), size: size), display: true)
            return
        }

        // フォールバック: アクティブ画面の右端に配置する
        let visibleFrame = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let originX = visibleFrame.maxX - size.width - margin
        let originY = visibleFrame.maxY - size.height - margin
        panel.setFrame(NSRect(origin: NSPoint(x: originX, y: originY), size: size), display: true)
    }

    /// 現在のファーストレスポンダがテキスト編集状態（TextEditor またはプレビュー内 WKWebView リッチ編集）かを判定する
    /// - Parameter responder: 判定対象のファーストレスポンダ
    /// - Parameter isShowingRichTextPreview: プレビューモードを表示中かどうか
    /// - Parameter isRichTextEditorFocused: リッチテキストエディタがフォーカス中と通知されているかどうか
    /// - Returns: テキスト編集中であれば true
    static func isEditingResponder(
        _ responder: NSResponder?,
        isShowingRichTextPreview: Bool,
        isRichTextEditorFocused: Bool
    ) -> Bool {
        if responder is NSTextView {
            return true
        }
        guard isShowingRichTextPreview else {
            return false
        }
        if isRichTextEditorFocused {
            return true
        }
        var currentView = responder as? NSView
        while let view = currentView {
            if view is WKWebView {
                return true
            }
            currentView = view.superview
        }
        return false
    }

    /// パネル表示中のキーボードイベントを要件どおりにハンドリングする
    /// - Parameter windowNumber: イベント発生元のウィンドウ番号
    /// - Parameter keyCode: 押下されたキーコード
    /// - Parameter modifierFlags: 押下された修飾キーフラグ
    /// - Parameter charactersIgnoringModifiers: 修飾キーを除いた文字
    /// - Returns: イベントを消費する場合は true、通常処理へ流す場合は false
    func handleKeyDown(
        windowNumber: Int,
        keyCode: UInt16,
        modifierFlags: NSEvent.ModifierFlags,
        charactersIgnoringModifiers: String?
    ) -> Bool {
        guard let panel, panel.isVisible, windowNumber == panel.windowNumber else {
            return false
        }

        let flags = modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = charactersIgnoringModifiers?.lowercased() ?? ""

        // Escape: パネルを閉じる
        if keyCode == 53 {
            hidePanel()
            return true
        }

        let isReturnKey = (keyCode == 36 || keyCode == 76)
        let isEditingText = Self.isEditingResponder(
            panel.firstResponder,
            isShowingRichTextPreview: viewModel.isShowingPreview,
            isRichTextEditorFocused: viewModel.isRichTextEditorFocused
        )

        // Cmd + Enter: テキスト編集中・リッチ編集中でも同期してコピー＆閉じる
        if isReturnKey && flags.contains(.command) {
            copyAndClosePanel()
            return true
        }

        // Return 単体: テキスト編集中・リッチ編集中以外のみコピー＆閉じる
        if isReturnKey && flags.intersection([.command, .option, .control, .shift]).isEmpty && !isEditingText {
            copyAndClosePanel()
            return true
        }

        // Command 単体修飾キーのショートカット群
        let commandOnly = flags.intersection([.command, .option, .control]) == .command && !flags.contains(.shift)
        if commandOnly {
            switch chars {
            case "1":
                selectFormatFromShortcut(.markdown)
                return true
            case "2":
                selectFormatFromShortcut(.html)
                return true
            case "3":
                selectFormatFromShortcut(.plainText)
                return true
            case "o":
                openFileDialog()
                return true
            case ",":
                openSettingsFromPanel()
                return true
            case "v":
                // クリップボードに画像があれば再解析を実行する
                if viewModel.clipboardHasImage() {
                    viewModel.pasteFromClipboard()
                    return true
                }
                // TextEditor 編集中にテキストを貼る場合は通常のペーストを通す
                if isEditingText {
                    return false
                }
                viewModel.pasteFromClipboard()
                return true
            default:
                break
            }
        }

        return false
    }

    /// キーボードショートカット（⌘1〜3）から出力フォーマットを切り替える（プレビュー編集中は未反映内容をフラッシュ同期してから切替）
    /// - Parameter format: 切り替え先の出力フォーマット
    private func selectFormatFromShortcut(_ format: OutputFormat) {
        if viewModel.isShowingPreview, viewModel.richTextFlushHandler != nil {
            Task { @MainActor [weak self] in
                await self?.viewModel.selectFormatWithRichTextFlush(format)
            }
            return
        }
        viewModel.selectFormat(format)
    }
}
