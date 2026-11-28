import AppKit
import Foundation

/// 画面端ドロップタブの非表示時（画面外）と表示時（画面内）のフレーム対を保持する構造体
struct DropTabFrames: Equatable, Sendable {
    /// スライドイン前／スライドアウト後の画面外フレーム
    let hiddenFrame: NSRect
    /// スライドイン完了後の画面端表示フレーム
    let visibleFrame: NSRect
}

/// ディスプレイの全体フレームとメニューバー・Dock を除いた可視領域の組を表す構造体
struct DisplayScreenMetrics: Equatable, Sendable {
    /// ディスプレイ全体のスクリーン座標フレーム
    let frame: NSRect
    /// メニューバーおよび Dock を除いた可視領域フレーム
    let visibleFrame: NSRect
}

/// マルチディスプレイ選択・画面端ドロップタブ配置・ドロップ後ドロワー配置の座標計算を担う純粋ロジック
enum DropTabLayoutCalculator {
    /// ドロップタブの標準サイズ
    static let defaultTabSize = NSSize(width: 78, height: 156)
    /// メインドロワーの標準サイズ
    static let defaultDrawerSize = NSSize(width: 440, height: 640)
    /// スクリーン情報が取得できない場合のフォールバック可視領域
    static let defaultFallbackVisibleFrame = NSRect(x: 0, y: 0, width: 1440, height: 900)
    /// ドロワー配置時の画面端余白
    static let defaultDrawerMargin: CGFloat = 12

    /// マウスカーソル座標が含まれるディスプレイの可視領域を特定する
    /// - Parameter cursorLocation: スクリーン座標系におけるマウスカーソル位置
    /// - Parameter screens: 利用可能な全ディスプレイのメトリクス一覧
    /// - Parameter fallbackVisibleFrame: カーソル位置を含む画面が見つからない場合の代替可視領域（通常は NSScreen.main）
    /// - Returns: 対象ディスプレイの可視領域フレーム
    static func selectVisibleFrame(
        for cursorLocation: NSPoint,
        screens: [DisplayScreenMetrics],
        fallbackVisibleFrame: NSRect?
    ) -> NSRect {
        // 画面の右端・上端ピクセル上にあるカーソルも取りこぼさないよう閉区間で包含判定する
        if let matched = screens.first(where: { screen in
            let rect = screen.frame
            return cursorLocation.x >= rect.minX
                && cursorLocation.x <= rect.maxX
                && cursorLocation.y >= rect.minY
                && cursorLocation.y <= rect.maxY
        }) {
            return matched.visibleFrame
        }

        return fallbackVisibleFrame ?? screens.first?.visibleFrame ?? defaultFallbackVisibleFrame
    }

    /// 現在の NSScreen 群からマウスカーソルが存在するディスプレイの可視領域を特定する
    /// - Parameter cursorLocation: スクリーン座標系におけるマウスカーソル位置
    /// - Returns: 対象ディスプレイの可視領域フレーム
    @MainActor
    static func currentVisibleFrame(for cursorLocation: NSPoint) -> NSRect {
        let metrics = NSScreen.screens.map {
            DisplayScreenMetrics(frame: $0.frame, visibleFrame: $0.visibleFrame)
        }
        return selectVisibleFrame(
            for: cursorLocation,
            screens: metrics,
            fallbackVisibleFrame: NSScreen.main?.visibleFrame
        )
    }

    /// 指定した画面端・可視領域に対するドロップタブの非表示／表示フレームを算出する
    /// - Parameter edge: 表示する画面端（右端 / 左端）
    /// - Parameter visibleFrame: 対象ディスプレイの可視領域フレーム
    /// - Parameter tabSize: ドロップタブのウィンドウサイズ
    /// - Returns: 非表示時および表示時のフレーム対
    static func tabFrames(
        for edge: DropTabEdge,
        visibleFrame: NSRect,
        tabSize: NSSize = defaultTabSize
    ) -> DropTabFrames {
        // 垂直方向は可視領域の中央に配置し、極小画面でもはみ出さないようクランプする
        let maxOriginY = max(visibleFrame.minY, visibleFrame.maxY - tabSize.height)
        let centeredY = visibleFrame.midY - tabSize.height / 2.0
        let originY = min(max(centeredY, visibleFrame.minY), maxOriginY)

        let hiddenX: CGFloat
        let visibleX: CGFloat
        switch edge {
        case .right:
            hiddenX = visibleFrame.maxX
            visibleX = visibleFrame.maxX - tabSize.width
        case .left:
            hiddenX = visibleFrame.minX - tabSize.width
            visibleX = visibleFrame.minX
        }

        return DropTabFrames(
            hiddenFrame: NSRect(origin: NSPoint(x: hiddenX, y: originY), size: tabSize),
            visibleFrame: NSRect(origin: NSPoint(x: visibleX, y: originY), size: tabSize)
        )
    }

    /// ドロップタブ経由で開くメインドロワーの画面端配置フレームを算出する
    /// - Parameter edge: ドロップを受け付けた画面端（右端 / 左端）
    /// - Parameter anchorTabFrame: ドロップを受け付けたタブのフレーム（垂直中央合わせの基準、省略時は画面中央）
    /// - Parameter visibleFrame: 対象ディスプレイの可視領域フレーム
    /// - Parameter drawerSize: メインドロワーのサイズ
    /// - Parameter margin: 画面端からの余白
    /// - Returns: 可視領域内に収まるメインドロワーのフレーム
    static func drawerFrame(
        for edge: DropTabEdge,
        anchorTabFrame: NSRect?,
        visibleFrame: NSRect,
        drawerSize: NSSize = defaultDrawerSize,
        margin: CGFloat = defaultDrawerMargin
    ) -> NSRect {
        let minAllowedX = visibleFrame.minX + margin
        let maxAllowedX = visibleFrame.maxX - drawerSize.width - margin

        let rawX: CGFloat
        switch edge {
        case .right:
            rawX = maxAllowedX
        case .left:
            rawX = minAllowedX
        }

        let originX: CGFloat
        if minAllowedX <= maxAllowedX {
            originX = min(max(rawX, minAllowedX), maxAllowedX)
        } else {
            originX = visibleFrame.minX
        }

        let anchorMidY = anchorTabFrame?.midY ?? visibleFrame.midY
        let rawY = anchorMidY - drawerSize.height / 2.0
        let minAllowedY = visibleFrame.minY + margin
        let maxAllowedY = visibleFrame.maxY - drawerSize.height - margin

        let originY: CGFloat
        if minAllowedY <= maxAllowedY {
            originY = min(max(rawY, minAllowedY), maxAllowedY)
        } else {
            originY = visibleFrame.minY
        }

        return NSRect(origin: NSPoint(x: originX, y: originY), size: drawerSize)
    }
}
