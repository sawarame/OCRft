import AppKit
import Foundation

/// 他アプリでのドラッグ開始・終了をアクセシビリティ権限なしで監視するグローバルドラッグ監視サービス
@MainActor
final class GlobalDragMonitor {
    /// マウスボタン解放の見逃しを防ぐフォールバック監視タイマーの間隔（秒）
    private static let releaseCheckInterval: TimeInterval = 0.15

    /// ドラッグ監視中にタブ表示を抑制すべきかどうかを判定するクロージャ（例: ドロワーが既に表示中）
    var shouldSuppressDrag: (@MainActor () -> Bool)?
    /// 対応画像のドラッグ開始を検知した際のコールバック（引数: カーソル位置）
    var onDragStarted: (@MainActor (_ cursorLocation: NSPoint) -> Void)?
    /// ドラッグ終了またはキャンセルを検知した際のコールバック
    var onDragEnded: (@MainActor () -> Void)?

    /// 監視対象のドラッグペーストボード
    private let dragPasteboard: NSPasteboard
    /// 現在監視が稼働中かどうか
    private(set) var isMonitoring: Bool = false
    /// 現在タブ表示を伴うドラッグセッションが進行中かどうか
    private(set) var isDragSessionActive: Bool = false
    /// 直近に評価・処理したドラッグペーストボードの changeCount
    private var lastEvaluatedChangeCount: Int
    /// 他アプリのドラッグ・マウスアップを検知するグローバルイベントモニター
    private var globalEventMonitor: Any?
    /// 自アプリウィンドウ上でのマウスアップを検知するローカルイベントモニター
    private var localMouseUpMonitor: Any?
    /// Escape キャンセル等による終了漏れを拾うための補助タイマー
    private var releaseWatchTimer: Timer?

    /// GlobalDragMonitor を初期化する
    /// - Parameter dragPasteboard: 監視対象のペーストボード（既定は NSPasteboard(name: .drag)）
    init(dragPasteboard: NSPasteboard = NSPasteboard(name: .drag)) {
        self.dragPasteboard = dragPasteboard
        self.lastEvaluatedChangeCount = dragPasteboard.changeCount
    }

    /// ドラッグ開始・終了の監視を開始する
    func start() {
        guard !isMonitoring else { return }
        isMonitoring = true
        // 起動前・無効化中の古いドラッグペーストボード残骸に誤反応しないよう現在値を基準にする
        lastEvaluatedChangeCount = dragPasteboard.changeCount
        isDragSessionActive = false

        globalEventMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDragged, .leftMouseUp]
        ) { [weak self] event in
            let eventType = event.type
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch eventType {
                case .leftMouseDragged:
                    self.evaluateCurrentDragState(cursorLocation: NSEvent.mouseLocation)
                case .leftMouseUp:
                    self.handleMouseUpEvent(currentChangeCount: self.dragPasteboard.changeCount)
                default:
                    break
                }
            }
        }

        localMouseUpMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
            MainActor.assumeIsolated {
                self?.handleMouseUpEvent(currentChangeCount: self?.dragPasteboard.changeCount ?? 0)
            }
            return event
        }
    }

    /// ドラッグ監視を停止し、登録済みモニター・タイマーをすべて解放する
    func stop() {
        guard isMonitoring || isDragSessionActive else { return }
        isMonitoring = false

        if let monitor = globalEventMonitor {
            NSEvent.removeMonitor(monitor)
            globalEventMonitor = nil
        }
        if let monitor = localMouseUpMonitor {
            NSEvent.removeMonitor(monitor)
            localMouseUpMonitor = nil
        }

        stopReleaseWatchTimer()

        if isDragSessionActive {
            isDragSessionActive = false
            onDragEnded?()
        }
    }

    /// ドロップ完了など外部要因でドラッグセッションが終了したことを通知する
    func notifyDragEnded() {
        handleMouseUpEvent(currentChangeCount: dragPasteboard.changeCount)
    }

    /// ドラッグイベント受信時にペーストボード変化・抑制条件・画像対象フィルタを評価する（単体テスト可能）
    /// - Parameter currentChangeCount: ドラッグペーストボードの現在 changeCount
    /// - Parameter containsSupportedImage: ペーストボードに対応画像が含まれるかどうか
    /// - Parameter isSuppressed: 表示抑制条件（ドロワー表示中等）に該当するか
    /// - Parameter cursorLocation: 検知時点のカーソル座標
    /// - Returns: 新規の有効なドラッグセッションを開始した場合は true
    @discardableResult
    func handleDragEvent(
        currentChangeCount: Int,
        containsSupportedImage: Bool,
        isSuppressed: Bool,
        cursorLocation: NSPoint
    ) -> Bool {
        guard isMonitoring else { return false }
        guard !isDragSessionActive else { return false }
        // changeCount が変化していない単なるウィンドウドラッグ・範囲選択等は無視する
        guard currentChangeCount != lastEvaluatedChangeCount else { return false }

        lastEvaluatedChangeCount = currentChangeCount

        // メインドロワー表示中や非画像ドラッグではタブを表示しない
        guard !isSuppressed, containsSupportedImage else {
            return false
        }

        isDragSessionActive = true
        startReleaseWatchTimer()
        onDragStarted?(cursorLocation)
        return true
    }

    /// マウスリリースまたはドラッグ終了を処理し、アクティブセッションがあれば終了コールバックを発火する
    /// - Parameter currentChangeCount: 終了時点のドラッグペーストボード changeCount
    func handleMouseUpEvent(currentChangeCount: Int) {
        lastEvaluatedChangeCount = currentChangeCount
        guard isDragSessionActive else { return }

        isDragSessionActive = false
        stopReleaseWatchTimer()
        onDragEnded?()
    }

    /// 実際のドラッグペーストボードを読み取りドラッグ開始条件を評価する
    /// - Parameter cursorLocation: 現在のマウスカーソル座標
    private func evaluateCurrentDragState(cursorLocation: NSPoint) {
        guard isMonitoring, !isDragSessionActive else { return }
        let currentCount = dragPasteboard.changeCount
        guard currentCount != lastEvaluatedChangeCount else { return }

        let suppressed = shouldSuppressDrag?() ?? false
        let hasImage = suppressed ? false : ImageDropPayloadExtractor.containsSupportedImage(in: dragPasteboard)

        handleDragEvent(
            currentChangeCount: currentCount,
            containsSupportedImage: hasImage,
            isSuppressed: suppressed,
            cursorLocation: cursorLocation
        )
    }

    /// Escape キャンセル等で leftMouseUp が届かないケースを補完するためのタイマーを開始する
    private func startReleaseWatchTimer() {
        stopReleaseWatchTimer()
        releaseWatchTimer = Timer.scheduledTimer(
            withTimeInterval: Self.releaseCheckInterval,
            repeats: true
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isDragSessionActive else { return }
                // 左マウスボタン（ビット 0）が離されていればドラッグ終了とみなす
                let isLeftButtonDown = (NSEvent.pressedMouseButtons & 1) != 0
                if !isLeftButtonDown {
                    self.handleMouseUpEvent(currentChangeCount: self.dragPasteboard.changeCount)
                }
            }
        }
    }

    /// 補助タイマーを停止・解放する
    private func stopReleaseWatchTimer() {
        releaseWatchTimer?.invalidate()
        releaseWatchTimer = nil
    }
}
