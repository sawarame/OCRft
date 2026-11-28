import AppKit
import Foundation

/// NSPasteboard.general の changeCount を軽量ポーリングで監視し、新しい画像コピーを検知するサービス
@MainActor
final class ClipboardImageMonitor {
    /// デフォルトのクリップボード監視間隔（秒）
    static let defaultPollInterval: TimeInterval = 0.35

    /// 通知・タブ表示を抑制すべきかどうかを判定するクロージャ（例: ドロワー表示中や画像ドラッグ中）
    var shouldSuppressNotification: (@MainActor () -> Bool)?
    /// クリップボードに新しい画像が保存されたことを検知した際のコールバック（引数: カーソル位置・changeCount）
    var onClipboardImageDetected: (@MainActor (_ cursorLocation: NSPoint, _ changeCount: Int) -> Void)?

    /// 監視対象のペーストボード
    private let pasteboard: NSPasteboard
    /// 定期チェックの間隔（秒）
    private let pollInterval: TimeInterval
    /// 現在監視が稼働中かどうか
    private(set) var isMonitoring: Bool = false
    /// 直近に観測済みの changeCount（起動前から存在する画像への誤反応を防ぐ）
    private var lastObservedChangeCount: Int
    /// クリップボード監視用タイマー
    private var pollTimer: Timer?

    /// ClipboardImageMonitor を初期化する
    /// - Parameter pasteboard: 監視対象のペーストボード（既定は .general）
    /// - Parameter pollInterval: ポーリング間隔（秒）
    init(
        pasteboard: NSPasteboard = .general,
        pollInterval: TimeInterval = ClipboardImageMonitor.defaultPollInterval
    ) {
        self.pasteboard = pasteboard
        self.pollInterval = pollInterval
        self.lastObservedChangeCount = pasteboard.changeCount
    }

    /// クリップボード画像の監視を開始する（開始時点の changeCount を基準とし既存画像には反応しない）
    func start() {
        guard !isMonitoring else { return }
        isMonitoring = true
        lastObservedChangeCount = pasteboard.changeCount

        let timer = Timer.scheduledTimer(
            withTimeInterval: pollInterval,
            repeats: true
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollPasteboard(cursorLocation: NSEvent.mouseLocation)
            }
        }
        // タイマー許容誤差を設定してバックグラウンド時の省電力性を高める
        timer.tolerance = pollInterval * 0.25
        pollTimer = timer
    }

    /// クリップボード画像の監視を停止し、タイマーを解放する
    func stop() {
        guard isMonitoring || pollTimer != nil else { return }
        isMonitoring = false
        pollTimer?.invalidate()
        pollTimer = nil
    }

    /// 現在のペーストボード変化を評価し、対象画像の新規コピーであればコールバックを発火する
    /// - Parameter cursorLocation: 検知時点のマウスカーソル位置（スクリーン座標）
    /// - Returns: 新規画像コピーを検知して通知した場合は true
    @discardableResult
    func pollPasteboard(cursorLocation: NSPoint = NSEvent.mouseLocation) -> Bool {
        guard isMonitoring else { return false }

        let currentCount = pasteboard.changeCount
        guard currentCount != lastObservedChangeCount else {
            return false
        }
        lastObservedChangeCount = currentCount

        // メインドロワー表示中・ドラッグセッション中等はタブ表示を抑制する
        if shouldSuppressNotification?() == true {
            return false
        }

        guard Self.containsEligibleImage(in: pasteboard) else {
            return false
        }

        onClipboardImageDetected?(cursorLocation, currentCount)
        return true
    }

    /// ペーストボードに起動タブ表示対象の画像が含まれるかを判定する（Finder の非画像ファイルコピー付随アイコンを除外）
    /// - Parameter pasteboard: 検査対象の NSPasteboard
    /// - Returns: 対象画像が含まれていれば true
    static func containsEligibleImage(in pasteboard: NSPasteboard) -> Bool {
        // Finder からコピーされたローカルファイル URL がある場合は、画像ファイル URL が 1 つ以上あるかで判定する
        // （PDF・フォルダ等のコピー時に付随するアイコン TIFF への誤検知を防ぐ）
        let localFileURLs = extractLocalFileURLs(from: pasteboard)
        if !localFileURLs.isEmpty {
            return localFileURLs.contains { ImageDropPayloadExtractor.isImageFileURL($0) }
        }

        // ファイル URL がない場合は直接の画像バイナリデータ（スクリーンショット・ブラウザ画像コピー等）を確認する
        let items = pasteboard.pasteboardItems ?? []
        for item in items {
            for type in item.types where ImageDropPayloadExtractor.isImageTypeIdentifier(type.rawValue) {
                if let data = item.data(forType: type), !data.isEmpty {
                    return true
                }
            }
        }

        // レガシー形式のペーストボード型もフォールバックで確認する
        for type in pasteboard.types ?? [] where ImageDropPayloadExtractor.isImageTypeIdentifier(type.rawValue) {
            if let data = pasteboard.data(forType: type), !data.isEmpty {
                return true
            }
        }

        return false
    }

    /// ペーストボードからローカルファイル URL 一覧を抽出する
    /// - Parameter pasteboard: 検索対象の NSPasteboard
    /// - Returns: 重複を除いたローカルファイル URL 配列
    static func extractLocalFileURLs(from pasteboard: NSPasteboard) -> [URL] {
        var results: [URL] = []
        var seenPaths: Set<String> = []

        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true
        ]
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] {
            for url in urls where url.isFileURL {
                let standardized = url.standardizedFileURL
                if seenPaths.insert(standardized.path).inserted {
                    results.append(standardized)
                }
            }
        }

        for item in pasteboard.pasteboardItems ?? [] {
            if let urlString = item.string(forType: .fileURL),
               let url = URL(string: urlString),
               url.isFileURL {
                let standardized = url.standardizedFileURL
                if seenPaths.insert(standardized.path).inserted {
                    results.append(standardized)
                }
            }
        }

        return results
    }
}
