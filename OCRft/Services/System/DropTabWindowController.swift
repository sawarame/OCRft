import AppKit
import SwiftUI

/// 他アプリからフォーカスを奪わずに画面端へ表示されるドロップタブ専用 NSPanel サブクラス
final class DropTabPanel: NSPanel {
    /// フォーカスを奪わないため常に false を返す
    /// - Returns: 常に false
    override var canBecomeKey: Bool { false }

    /// メインウィンドウにならないため常に false を返す
    /// - Returns: 常に false
    override var canBecomeMain: Bool { false }
}

/// AppKit の NSDraggingDestination およびポインタホバー・ワンクリック操作を受け入れるホストビュー
final class DropTabDestinationView: NSView {
    /// ドラッグ中のホバー状態変化通知コールバック
    var onHoverChanged: (@MainActor (Bool) -> Void)?
    /// ドロップ確定時のペーストボード処理コールバック
    var onPerformDrop: (@MainActor (NSPasteboard) -> Bool)?
    /// ドラッグセッション終了時の通知コールバック
    var onDragSessionEnded: (@MainActor () -> Void)?
    /// 通常マウスカーソルのホバー状態変化通知コールバック
    var onPointerHoverChanged: (@MainActor (Bool) -> Void)?
    /// タブがクリックされた際の通知コールバック
    var onTabClicked: (@MainActor () -> Void)?

    /// 非アクティブパネル上でもホバーを検知するためのトラッキングエリア
    private var pointerTrackingArea: NSTrackingArea?
    /// マウスダウンがタブ領域内で開始されたかどうか
    private var isMouseDownInside: Bool = false

    /// DropTabDestinationView を初期化し、対応するドラッグタイプを登録する
    /// - Parameter frameRect: 初期フレーム矩形
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes(ImageDropPayloadExtractor.supportedDraggedPasteboardTypes())
    }

    /// Interface Builder からのデコードは非対応
    /// - Parameter coder: NSCoder インスタンス
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 他アプリがアクティブな状態でも最初のワンクリックでイベントを受け取る
    /// - Parameter event: マウスイベント
    /// - Returns: 常に true
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    /// タブ内すべてのヒットテストを自身で受け止め、ホバー・クリック・ドロップを一貫して処理する
    /// - Parameter point: 親座標系でのヒットテスト座標
    /// - Returns: 領域内であれば self、領域外であれば nil
    override func hitTest(_ point: NSPoint) -> NSView? {
        let localPoint = convert(point, from: superview)
        return bounds.contains(localPoint) ? self : nil
    }

    /// ビューのサイズ変更やウィンドウ表示時に常時有効なマウストラッキングエリアを再構築する
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = pointerTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        pointerTrackingArea = area
    }

    /// マウスカーソルがタブ領域に入った際にホバー開始を通知する
    /// - Parameter event: マウス進入イベント
    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        MainActor.assumeIsolated {
            onPointerHoverChanged?(true)
        }
    }

    /// マウスカーソルがタブ領域から離れた際にホバー終了を通知する
    /// - Parameter event: マウス離脱イベント
    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        isMouseDownInside = false
        MainActor.assumeIsolated {
            onPointerHoverChanged?(false)
        }
    }

    /// タブ領域内での左クリック開始を記録する
    /// - Parameter event: マウスダウンイベント
    override func mouseDown(with event: NSEvent) {
        let localPoint = convert(event.locationInWindow, from: nil)
        isMouseDownInside = bounds.contains(localPoint)
    }

    /// タブ領域内でクリックが完了した場合にクリックコールバックを発火する
    /// - Parameter event: マウスアップイベント
    override func mouseUp(with event: NSEvent) {
        let wasMouseDownInside = isMouseDownInside
        isMouseDownInside = false

        guard wasMouseDownInside else { return }
        let localPoint = convert(event.locationInWindow, from: nil)
        guard bounds.contains(localPoint) else { return }

        MainActor.assumeIsolated {
            onTabClicked?()
        }
    }

    /// ドラッグカーソルがタブ領域へ進入した際に受け入れ可否とホバー強調を更新する
    /// - Parameter sender: ドラッグ情報
    /// - Returns: 受け入れ可能な場合は .copy
    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let isSupported = ImageDropPayloadExtractor.containsSupportedImage(in: sender.draggingPasteboard)
        if isSupported {
            MainActor.assumeIsolated {
                onHoverChanged?(true)
            }
            return .copy
        }
        return []
    }

    /// ドラッグカーソルがタブ領域内を移動中に受け入れ状態（.copy）を返す
    /// - Parameter sender: ドラッグ情報
    /// - Returns: 受け入れ可能な場合は .copy
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let isSupported = ImageDropPayloadExtractor.containsSupportedImage(in: sender.draggingPasteboard)
        return isSupported ? .copy : []
    }

    /// ドラッグカーソルがタブ領域から離れた際にホバー強調を解除する
    /// - Parameter sender: ドラッグ情報
    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        MainActor.assumeIsolated {
            onHoverChanged?(false)
        }
    }

    /// ドロップ操作を受け付ける準備ができていることを返す
    /// - Parameter sender: ドラッグ情報
    /// - Returns: 常に true
    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        true
    }

    /// ドロップが確定した際にペーストボードを受け取り処理ハンドラへ委譲する
    /// - Parameter sender: ドラッグ情報
    /// - Returns: ドロップ処理を受け付けた場合は true
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        MainActor.assumeIsolated {
            onHoverChanged?(false)
            return onPerformDrop?(sender.draggingPasteboard) ?? false
        }
    }

    /// ドラッグセッション完了時にホバー状態を確実に解除する
    /// - Parameter sender: ドラッグ情報
    override func draggingEnded(_ sender: any NSDraggingInfo) {
        MainActor.assumeIsolated {
            onHoverChanged?(false)
            onDragSessionEnded?()
        }
    }
}

/// ドロップ完了時の抽出結果とドロップ位置コンテキストをまとめた構造体
struct DropTabDropContext: Sendable {
    /// 抽出された画像ソースまたはエラー
    let source: DroppedImageSource
    /// ドロップを受け付けた画面端
    let edge: DropTabEdge
    /// ドロップを受け付けたタブの表示フレーム
    let tabFrame: NSRect
    /// ドロップ先ディスプレイの可視領域フレーム
    let screenVisibleFrame: NSRect
}

/// クリップボード起動タブのクリック位置コンテキストをまとめた構造体
struct ClipboardTabClickContext: Sendable {
    /// クリックされたタブの画面端
    let edge: DropTabEdge
    /// クリックされたタブの表示フレーム
    let tabFrame: NSRect
    /// タブが表示されていたディスプレイの可視領域フレーム
    let screenVisibleFrame: NSRect
}

/// 画面端ドロップタブおよびクリップボード起動タブのウィンドウ生成・アニメーション・タイマーを制御するコントローラ
@MainActor
final class DropTabWindowController {
    /// クリップボード起動タブの既定自動非表示秒数
    static let defaultClipboardAutoHideDuration: TimeInterval = 5.0
    /// スライドインアニメーションの所要時間（秒）
    private static let slideInDuration: TimeInterval = 0.18
    /// スライドアウトアニメーションの所要時間（秒）
    private static let slideOutDuration: TimeInterval = 0.16

    /// タブへのドロップ受付時に呼ばれるコールバック（ドロップ直後にドロワー表示＆解析開始するために使用）
    var onDropContextReceived: (@MainActor (DropTabDropContext) -> Void)?
    /// ドラッグセッションが終了した際の通知コールバック
    var onDragEnded: (@MainActor () -> Void)?
    /// クリップボード起動タブがクリックされた際のコールバック
    var onClipboardTabClicked: (@MainActor (ClipboardTabClickContext) -> Void)?

    /// クリップボード起動タブの自動非表示秒数（テスト時に短縮可能）
    private let autoHideDuration: TimeInterval
    /// 多言語表示を管理する言語マネージャ
    private let languageManager: AppLanguageManager
    /// 画面端タブのパネル本体
    private var panel: DropTabPanel?
    /// SwiftUI 側へ渡す表示状態
    private let viewState = DropTabViewState()
    /// 現在表示中の配置辺
    private var currentEdge: DropTabEdge = .defaultEdge
    /// 現在のタブ表示モード
    private(set) var currentMode: DropTabMode = .dragDrop
    /// クリップボード起動モード中にマウスカーソルがホバーしているかどうか
    private(set) var isPointerHovering: Bool = false
    /// 現在表示対象となっているディスプレイの可視領域
    private var currentScreenVisibleFrame: NSRect = DropTabLayoutCalculator.defaultFallbackVisibleFrame
    /// 現在表示対象となっているタブのフレーム対
    private var currentFrames: DropTabFrames?
    /// スライドアウト完了コールバックの競合を防ぐ世代番号
    private var animationGeneration: UInt64 = 0
    /// クリップボード起動タブの自動非表示タイマー
    private var autoHideTimer: Timer?

    /// DropTabWindowController を初期化する
    /// - Parameter autoHideDuration: クリップボード起動タブの自動非表示までの秒数（既定は 5 秒）
    /// - Parameter languageManager: 多言語表示を管理する AppLanguageManager
    init(
        autoHideDuration: TimeInterval = DropTabWindowController.defaultClipboardAutoHideDuration,
        languageManager: AppLanguageManager = AppLanguageManager()
    ) {
        self.autoHideDuration = autoHideDuration
        self.languageManager = languageManager
    }

    /// 画面端タブが現在画面上へ表示中かどうかを返す
    /// - Returns: パネルが表示中であれば true
    var isTabVisible: Bool {
        panel?.isVisible == true
    }

    /// クリップボード起動タブの自動非表示タイマーが稼働中かどうかを返す
    /// - Returns: タイマーが予約されていれば true
    var hasActiveAutoHideTimer: Bool {
        autoHideTimer != nil
    }

    /// 指定されたマウスカーソル位置のあるディスプレイの画面端からドラッグ＆ドロップタブをスライドイン表示する
    /// - Parameter cursorLocation: スクリーン座標系におけるマウスカーソル位置
    /// - Parameter edge: 表示する画面端（右端 / 左端）
    func showTab(at cursorLocation: NSPoint, edge: DropTabEdge) {
        // クリップボード起動タブ表示中にドラッグが開始された場合はタイマーを解除してドロップタブへ移行する
        cancelAutoHideTimer()
        isPointerHovering = false

        let panel = ensurePanel()
        let screenVisibleFrame = DropTabLayoutCalculator.currentVisibleFrame(for: cursorLocation)
        let frames = DropTabLayoutCalculator.tabFrames(for: edge, visibleFrame: screenVisibleFrame)

        let wasVisible = panel.isVisible
        currentEdge = edge
        currentMode = .dragDrop
        currentScreenVisibleFrame = screenVisibleFrame
        currentFrames = frames

        viewState.edge = edge
        viewState.mode = .dragDrop
        viewState.isTargeted = false
        viewState.isHovered = false

        animationGeneration &+= 1

        if wasVisible {
            panel.setFrame(frames.visibleFrame, display: true)
            panel.alphaValue = 1.0
            panel.orderFrontRegardless()
            return
        }

        // 画面外の初期位置へ配置してから、フォーカスを奪わず最前面へ出してスライドインする
        panel.setFrame(frames.hiddenFrame, display: false)
        panel.alphaValue = 0.0
        panel.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.slideInDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(frames.visibleFrame, display: true)
            panel.animator().alphaValue = 1.0
        }
    }

    /// クリップボード画像検知時に指定ディスプレイの画面端から起動タブをスライドイン表示し、自動非表示タイマーを開始する
    /// - Parameter cursorLocation: 検知時点のマウスカーソル位置（スクリーン座標）
    /// - Parameter edge: 表示する画面端（右端 / 左端）
    func showClipboardTab(at cursorLocation: NSPoint, edge: DropTabEdge) {
        // 画像ドラッグセッション中のドロップタブを優先し、競合表示しない
        if isTabVisible && currentMode == .dragDrop {
            return
        }

        let panel = ensurePanel()
        let screenVisibleFrame = DropTabLayoutCalculator.currentVisibleFrame(for: cursorLocation)
        let frames = DropTabLayoutCalculator.tabFrames(for: edge, visibleFrame: screenVisibleFrame)
        let wasVisibleInClipboardMode = panel.isVisible && currentMode == .clipboardPrompt

        currentEdge = edge
        currentMode = .clipboardPrompt
        currentScreenVisibleFrame = screenVisibleFrame
        currentFrames = frames

        viewState.edge = edge
        viewState.mode = .clipboardPrompt
        viewState.isTargeted = false

        animationGeneration &+= 1

        if wasVisibleInClipboardMode {
            // 連続コピー時はフリッカーさせずに必要なら画面位置を更新し、ホバー中でなければタイマーをリセットする
            panel.setFrame(frames.visibleFrame, display: true)
            panel.alphaValue = 1.0
            panel.orderFrontRegardless()
            if !isPointerHovering {
                scheduleAutoHideTimer()
            }
            return
        }

        isPointerHovering = false
        viewState.isHovered = false

        panel.setFrame(frames.hiddenFrame, display: false)
        panel.alphaValue = 0.0
        panel.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.slideInDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(frames.visibleFrame, display: true)
            panel.animator().alphaValue = 1.0
        }

        scheduleAutoHideTimer()
    }

    /// 表示中の画面端タブがあれば新しい表示位置（右端 / 左端）へ即時移動する
    /// - Parameter edge: 新しい表示位置
    func updateEdgeIfVisible(_ edge: DropTabEdge) {
        currentEdge = edge
        viewState.edge = edge

        guard let panel, panel.isVisible else { return }
        let frames = DropTabLayoutCalculator.tabFrames(for: edge, visibleFrame: currentScreenVisibleFrame)
        currentFrames = frames
        panel.setFrame(frames.visibleFrame, display: true)
    }

    /// クリップボード起動タブが表示中の場合のみ非表示にする（ドラッグタブには影響させない）
    /// - Parameter animated: true の場合はスライドアウトアニメーションを伴う
    func hideClipboardTabIfVisible(animated: Bool = true) {
        guard currentMode == .clipboardPrompt else { return }
        hideTab(animated: animated)
    }

    /// ドラッグ＆ドロップタブが表示中の場合のみ非表示にする（クリップボード起動タブには影響させない）
    /// - Parameter animated: true の場合はスライドアウトアニメーションを伴う
    func hideDragDropTabIfVisible(animated: Bool = true) {
        guard currentMode == .dragDrop else { return }
        hideTab(animated: animated)
    }

    /// 画面端タブを非表示にし、自動非表示タイマーおよびホバー状態を初期化する
    /// - Parameter animated: true の場合は画面端へスライドアウトしてから非表示にする
    func hideTab(animated: Bool = true) {
        cancelAutoHideTimer()
        isPointerHovering = false
        viewState.isTargeted = false
        viewState.isHovered = false

        guard let panel else { return }
        animationGeneration &+= 1
        let expectedGeneration = animationGeneration

        guard panel.isVisible else { return }

        guard animated, let hiddenFrame = currentFrames?.hiddenFrame else {
            panel.alphaValue = 0.0
            panel.orderOut(nil)
            return
        }

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = Self.slideOutDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().setFrame(hiddenFrame, display: true)
            panel.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.animationGeneration == expectedGeneration else { return }
                self.panel?.orderOut(nil)
            }
        })
    }

    /// クリップボード起動モード時のマウスホバー状態変化を処理する（ホバー中はタイマー一時停止、離脱時に再カウント）
    /// - Parameter hovering: マウスカーソルがタブ領域内にある場合は true
    func handlePointerHoverChanged(_ hovering: Bool) {
        guard currentMode == .clipboardPrompt, isTabVisible else {
            isPointerHovering = false
            viewState.isHovered = false
            return
        }

        isPointerHovering = hovering
        viewState.isHovered = hovering

        if hovering {
            cancelAutoHideTimer()
        } else {
            scheduleAutoHideTimer()
        }
    }

    /// クリップボード起動タブのクリックを処理し、タブを閉じてクリックコンテキストを通知する
    func handleClipboardTabClick() {
        guard currentMode == .clipboardPrompt, isTabVisible else { return }

        let context = ClipboardTabClickContext(
            edge: currentEdge,
            tabFrame: currentFrames?.visibleFrame ?? panel?.frame ?? .zero,
            screenVisibleFrame: currentScreenVisibleFrame
        )
        hideTab(animated: false)
        onClipboardTabClicked?(context)
    }

    /// アプリ終了時に画面端タブパネルおよびタイマーをクリーンアップする
    func cleanup() {
        hideTab(animated: false)
        panel?.close()
        panel = nil
    }

    /// クリップボード起動タブの自動非表示タイマーを予約する（既存タイマーがあれば置き換える）
    private func scheduleAutoHideTimer() {
        cancelAutoHideTimer()
        let expectedGeneration = animationGeneration
        autoHideTimer = Timer.scheduledTimer(
            withTimeInterval: autoHideDuration,
            repeats: false
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self,
                      self.animationGeneration == expectedGeneration,
                      self.currentMode == .clipboardPrompt,
                      !self.isPointerHovering else {
                    return
                }
                self.hideTab(animated: true)
            }
        }
    }

    /// 自動非表示タイマーをキャンセル・解放する
    private func cancelAutoHideTimer() {
        autoHideTimer?.invalidate()
        autoHideTimer = nil
    }

    /// 画面端タブ用の非アクティブフローティングパネルとホストビューを遅延初期化する
    /// - Returns: 初期化済みの DropTabPanel
    private func ensurePanel() -> DropTabPanel {
        if let panel {
            return panel
        }

        let initialRect = NSRect(origin: .zero, size: DropTabLayoutCalculator.defaultTabSize)
        let tabPanel = DropTabPanel(
            contentRect: initialRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        tabPanel.isOpaque = false
        tabPanel.backgroundColor = .clear
        tabPanel.hasShadow = true
        tabPanel.isFloatingPanel = true
        // メインドロワーや通常フローティングパネルより前面に表示し、フルスクリーン・全スペースで可視とする
        tabPanel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        tabPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        tabPanel.hidesOnDeactivate = false
        tabPanel.isReleasedWhenClosed = false
        tabPanel.ignoresMouseEvents = false

        let destinationView = DropTabDestinationView(frame: initialRect)
        destinationView.autoresizingMask = [.width, .height]
        destinationView.onHoverChanged = { [weak self] isTargeted in
            self?.viewState.isTargeted = isTargeted
        }
        destinationView.onPerformDrop = { [weak self] pasteboard in
            self?.handleDrop(from: pasteboard) ?? false
        }
        destinationView.onDragSessionEnded = { [weak self] in
            self?.onDragEnded?()
        }
        destinationView.onPointerHoverChanged = { [weak self] isHovering in
            self?.handlePointerHoverChanged(isHovering)
        }
        destinationView.onTabClicked = { [weak self] in
            self?.handleClipboardTabClick()
        }

        let hostingView = NSHostingView(
            rootView: DropTabView(state: viewState, languageManager: languageManager)
        )
        hostingView.frame = initialRect
        hostingView.autoresizingMask = [.width, .height]
        destinationView.addSubview(hostingView)

        tabPanel.contentView = destinationView
        self.panel = tabPanel
        return tabPanel
    }

    /// ドロップタブ上でドロップが確定した際にペーストボードから画像を抽出し、タブを閉じてコールバックへ渡す
    /// - Parameter pasteboard: ドロップされた NSPasteboard
    /// - Returns: 抽出処理を受け付けた場合は true
    private func handleDrop(from pasteboard: NSPasteboard) -> Bool {
        let capturedEdge = currentEdge
        let capturedTabFrame = currentFrames?.visibleFrame ?? panel?.frame ?? .zero
        let capturedScreenVisibleFrame = currentScreenVisibleFrame

        // ドロップを受け付けたら即座にタブを閉じる
        hideTab(animated: false)

        return ImageDropPayloadExtractor.extractFirstImage(from: pasteboard) { [weak self] source in
            let context = DropTabDropContext(
                source: source,
                edge: capturedEdge,
                tabFrame: capturedTabFrame,
                screenVisibleFrame: capturedScreenVisibleFrame
            )
            self?.onDropContextReceived?(context)
        }
    }
}
