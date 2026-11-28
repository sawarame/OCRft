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

/// AppKit の NSDraggingDestination を実装し、URL・画像バイナリ・NSFilePromiseReceiver を受け入れるドロップホストビュー
final class DropTabDestinationView: NSView {
    /// ドラッグ中のホバー状態変化通知コールバック
    var onHoverChanged: (@MainActor (Bool) -> Void)?
    /// ドロップ確定時のペーストボード処理コールバック
    var onPerformDrop: (@MainActor (NSPasteboard) -> Bool)?
    /// ドラッグセッション終了時の通知コールバック
    var onDragSessionEnded: (@MainActor () -> Void)?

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

/// 画面端ドロップタブのウィンドウ生成・スライドアニメーション・ドロップ受け入れを制御するコントローラ
@MainActor
final class DropTabWindowController {
    /// スライドインアニメーションの所要時間（秒）
    private static let slideInDuration: TimeInterval = 0.18
    /// スライドアウトアニメーションの所要時間（秒）
    private static let slideOutDuration: TimeInterval = 0.16

    /// タブへのドロップ受付時に呼ばれるコールバック（ドロップ直後にドロワー表示＆解析開始するために使用）
    var onDropContextReceived: (@MainActor (DropTabDropContext) -> Void)?
    /// ドラッグセッションが終了した際の通知コールバック
    var onDragEnded: (@MainActor () -> Void)?

    /// ドロップタブのパネル本体
    private var panel: DropTabPanel?
    /// SwiftUI 側へ渡す表示状態
    private let viewState = DropTabViewState()
    /// 現在表示中の配置辺
    private var currentEdge: DropTabEdge = .defaultEdge
    /// 現在表示対象となっているディスプレイの可視領域
    private var currentScreenVisibleFrame: NSRect = DropTabLayoutCalculator.defaultFallbackVisibleFrame
    /// 現在表示対象となっているタブのフレーム対
    private var currentFrames: DropTabFrames?
    /// スライドアウト完了コールバックの競合を防ぐ世代番号
    private var animationGeneration: UInt64 = 0

    /// ドロップタブが現在画面上へ表示中かどうかを返す
    /// - Returns: パネルが表示中であれば true
    var isTabVisible: Bool {
        panel?.isVisible == true
    }

    /// 指定されたマウスカーソル位置のあるディスプレイの画面端からドロップタブをスライドイン表示する
    /// - Parameter cursorLocation: スクリーン座標系におけるマウスカーソル位置
    /// - Parameter edge: 表示する画面端（右端 / 左端）
    func showTab(at cursorLocation: NSPoint, edge: DropTabEdge) {
        let panel = ensurePanel()
        let screenVisibleFrame = DropTabLayoutCalculator.currentVisibleFrame(for: cursorLocation)
        let frames = DropTabLayoutCalculator.tabFrames(for: edge, visibleFrame: screenVisibleFrame)

        currentEdge = edge
        currentScreenVisibleFrame = screenVisibleFrame
        currentFrames = frames
        viewState.edge = edge
        viewState.isTargeted = false

        animationGeneration &+= 1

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

    /// 表示中のドロップタブがあれば新しい表示位置（右端 / 左端）へ即時移動する
    /// - Parameter edge: 新しい表示位置
    func updateEdgeIfVisible(_ edge: DropTabEdge) {
        currentEdge = edge
        viewState.edge = edge

        guard let panel, panel.isVisible else { return }
        let frames = DropTabLayoutCalculator.tabFrames(for: edge, visibleFrame: currentScreenVisibleFrame)
        currentFrames = frames
        panel.setFrame(frames.visibleFrame, display: true)
    }

    /// ドロップタブを非表示にする
    /// - Parameter animated: true の場合は画面端へスライドアウトしてから非表示にする
    func hideTab(animated: Bool = true) {
        guard let panel else { return }
        viewState.isTargeted = false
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

    /// アプリ終了時にドロップタブパネルをクリーンアップする
    func cleanup() {
        hideTab(animated: false)
        panel?.close()
        panel = nil
    }

    /// ドロップタブ用の非アクティブフローティングパネルとドロップビューを遅延初期化する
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

        let hostingView = NSHostingView(rootView: DropTabView(state: viewState))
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
