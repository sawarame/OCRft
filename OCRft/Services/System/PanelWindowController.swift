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

/// メニューバー常駐アイコン（NSStatusItem）とフローティング NSPanel の表示・キーボード操作を制御するコントローラ
@MainActor
final class PanelWindowController: NSObject {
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
    /// メニューバー常駐アイテム
    private var statusItem: NSStatusItem?
    /// フローティングパネル本体
    private var panel: FloatingDrawerPanel?
    /// キーボードショートカット用のローカルイベントモニター
    private var keyEventMonitor: Any?

    /// PanelWindowController を初期化する
    /// - Parameter viewModel: 使用する OCRDrawerViewModel
    /// - Parameter languageManager: 表示言語を管理する AppLanguageManager（省略時は viewModel のマネージャを共用）
    /// - Parameter onOpenSettings: 設定ウィンドウを開くコールバック
    /// - Returns: 初期化された PanelWindowController インスタンス
    init(
        viewModel: OCRDrawerViewModel = OCRDrawerViewModel(),
        languageManager: AppLanguageManager? = nil,
        onOpenSettings: (() -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.languageManager = languageManager ?? viewModel.languageManager
        self.onOpenSettings = onOpenSettings
        super.init()
        setupStatusItem()
        setupPanel()
        installKeyEventMonitor()
        self.languageObserverToken = self.languageManager.addLanguageChangeListener { [weak self] _ in
            self?.updateLocalizedChrome()
        }
    }

    /// アプリ終了時にイベントモニターおよび言語変更リスナーを解除する
    func cleanup() {
        if let token = languageObserverToken {
            languageManager.removeLanguageChangeListener(token)
            languageObserverToken = nil
        }
        if let monitor = keyEventMonitor {
            NSEvent.removeMonitor(monitor)
            keyEventMonitor = nil
        }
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

        let rootView = DrawerView(
            viewModel: viewModel,
            onCopyAndClose: { [weak self] in
                self?.copyAndClosePanel()
            },
            onOpenFile: { [weak self] in
                self?.openFileDialog()
            },
            onOpenSettings: { [weak self] in
                self?.onOpenSettings?()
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

    /// ステータスアイテムのクリック（左クリック: 開閉トグル、右クリック: コンテキストメニュー）を処理する
    /// - Parameter sender: クリック元オブジェクト
    @objc private func handleStatusItemClick(_ sender: Any?) {
        guard let event = NSApp.currentEvent else {
            togglePanel()
            return
        }

        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showStatusContextMenu()
        } else {
            togglePanel()
        }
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

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        // 次回の左クリックを通常アクションで受けるためメニュー参照を戻す
        statusItem.menu = nil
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
        onOpenSettings?()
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
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        if !wasVisible {
            // テキスト編集中ではない初期状態にして Return での Copy & Close を即座に使えるようにする
            panel.makeFirstResponder(nil)
        }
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

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        if !wasVisible {
            panel.makeFirstResponder(nil)
        }

        if !skipClipboardAutoAnalysis {
            viewModel.handlePanelPresented()
        }
    }

    /// パネルを非表示にする
    func hidePanel() {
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
        viewModel.openFilePanel(relativeTo: panel)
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
                onOpenSettings?()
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
