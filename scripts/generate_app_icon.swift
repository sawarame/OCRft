#!/usr/bin/env swift
// ============================================================================
// OCRft macOS アプリアイコン生成スクリプト
// ============================================================================
//
// 【概要】
// OCRft のコア価値である「画像からの文字読み取り（OCR）」と
// 「構造化テキスト（Markdown / HTML / Text）への変換」をミニマルな幾何学造形で表現した
// macOS 用 AppIcon（全 10 スロット、16×16px 〜 1024×1024px、sRGB・透過付き PNG）を
// macOS 標準フレームワーク（Foundation / CoreGraphics / ImageIO）のみで生成します。
//
// 【実行前提】
// - macOS 標準環境（Swift が利用可能であること。外部パッケージ・CLI 依存なし）
//
// 【実行手順】
// 1. リポジトリルートで以下のコマンドを実行します。
//      swift scripts/generate_app_icon.swift
//    （または実行権限を付与して `./scripts/generate_app_icon.swift` を実行）
// 2. 既定では `OCRft/Assets.xcassets/AppIcon.appiconset/` 配下に
//    全 10 スロット分の PNG ファイルが一括出力されます。
// 3. 任意のディレクトリへ出力したい場合は `--output <出力先ディレクトリ>` を指定します。
//      swift scripts/generate_app_icon.swift --output /tmp/ocrft-icons
//
// 【生成対象ファイル一覧】
// - icon_16x16.png      (16x16 @1x  -> 16×16px)
// - icon_16x16@2x.png   (16x16 @2x  -> 32×32px)
// - icon_32x32.png      (32x32 @1x  -> 32×32px)
// - icon_32x32@2x.png   (32x32 @2x  -> 64×64px)
// - icon_128x128.png    (128x128 @1x -> 128×128px)
// - icon_128x128@2x.png (128x128 @2x -> 256×256px)
// - icon_256x256.png    (256x256 @1x -> 256×256px)
// - icon_256x256@2x.png (256x256 @2x -> 512×512px)
// - icon_512x512.png    (512x512 @1x -> 512×512px)
// - icon_512x512@2x.png (512x512 @2x -> 1024×1024px)
// ============================================================================

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// AppIcon.appiconset に出力する各スロットの仕様を表す構造体
struct IconSlotSpec {
    /// 出力する PNG ファイル名
    let filename: String
    /// 論理サイズ表記（例: "512x512"）
    let pointSizeLabel: String
    /// スケール表記（例: "2x"）
    let scaleLabel: String
    /// 出力画像の縦横ピクセル寸法
    let pixelSize: Int
}

/// 描画サイズに応じた光学的ディテール段階を表す列挙型
enum OpticalDetailTier {
    /// 16px の極小サイズ向け（要素間隔とコントラストを最大化し、潰れを防止）
    case tiny
    /// 32px の小サイズ向け（線幅を太くし要素数を絞って視認性を確保）
    case small
    /// 64px の中間サイズ向け（視認性と精細感のバランスを最適化）
    case medium
    /// 128px〜1024px の高解像度向け（繊細な光沢・奥行き・構造化要素を描画）
    case large

    /// ピクセル寸法から適切な光学ディテール段階を判定する
    /// - Parameter pixelSize: 出力画像の縦横ピクセル数
    /// - Returns: 対応する光学ディテール段階
    static func from(pixelSize: Int) -> OpticalDetailTier {
        if pixelSize <= 16 {
            return .tiny
        } else if pixelSize <= 32 {
            return .small
        } else if pixelSize <= 64 {
            return .medium
        } else {
            return .large
        }
    }
}

/// 描画エラーを表す列挙型
enum IconGenerationError: LocalizedError {
    /// sRGB カラースペースの生成に失敗した場合
    case colorSpaceUnavailable
    /// CGContext の生成に失敗した場合
    case contextCreationFailed(Int)
    /// CGImage のスナップショット生成に失敗した場合
    case imageSnapshotFailed(String)
    /// PNG 画像書き出し先の生成または保存に失敗した場合
    case pngExportFailed(URL)
    /// コマンドライン引数が不正な場合
    case invalidArguments(String)

    /// ユーザー向けの日本語エラー説明を返す
    var errorDescription: String? {
        switch self {
        case .colorSpaceUnavailable:
            return "sRGB カラースペースを初期化できませんでした。"
        case .contextCreationFailed(let size):
            return "\(size)x\(size)px のビットマップ描画コンテキストを生成できませんでした。"
        case .imageSnapshotFailed(let filename):
            return "\(filename) の画像生成に失敗しました。"
        case .pngExportFailed(let url):
            return "\(url.path) への PNG 書き出しに失敗しました。"
        case .invalidArguments(let detail):
            return "引数が不正です: \(detail)"
        }
    }
}

/// OCRft のアプリアイコンをベクター描画で生成するレンダラー
struct OCRftAppIconRenderer {
    /// 設計基準となる仮想キャンバスサイズ（1024×1024）
    private static let baseCanvasSize: CGFloat = 1024.0
    /// macOS アイコン規格に沿ったスクワークル本体の矩形（824×824、四辺 100px の透過余白）
    private static let squircleRect = CGRect(x: 100.0, y: 100.0, width: 824.0, height: 824.0)
    /// スクワークル角の直線終端から頂点までの距離（連続曲率ベジェ用）
    private static let squircleCornerReach: CGFloat = 238.0
    /// 連続曲率スクワークルの制御点係数
    private static let squircleHandleFactor: CGFloat = 0.72

    /// 描画に使用する sRGB カラースペース
    let colorSpace: CGColorSpace

    /// 指定したピクセル寸法でアプリアイコンを描画し CGImage を返す
    /// - Parameter pixelSize: 出力画像の縦横ピクセル数（例: 16, 32, 64, 128, 256, 512, 1024）
    /// - Returns: sRGB・アルファチャンネル付きの描画済み CGImage
    func render(pixelSize: Int) throws -> CGImage {
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(
            data: nil,
            width: pixelSize,
            height: pixelSize,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            throw IconGenerationError.contextCreationFailed(pixelSize)
        }

        // 高品質なアンチエイリアスと補間を有効化する
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        context.interpolationQuality = .high

        // キャンバス全体を完全透過で初期化する
        context.clear(CGRect(x: 0, y: 0, width: pixelSize, height: pixelSize))

        let scale = CGFloat(pixelSize) / Self.baseCanvasSize
        let tier = OpticalDetailTier.from(pixelSize: pixelSize)

        // 左上を (0, 0)、右下を (1024, 1024) とする設計座標系へ変換する
        context.saveGState()
        context.translateBy(x: 0, y: CGFloat(pixelSize))
        context.scaleBy(x: scale, y: -scale)

        let bodyPath = makeSquirclePath(in: Self.squircleRect)

        // 1. スクワークル本体の外側ドロップシャドウを描画する
        drawOuterDropShadow(in: context, path: bodyPath, scale: scale, tier: tier)

        // 2. スクワークル本体内へクリップして背景グラデーション・光沢・モチーフを描画する
        context.saveGState()
        context.addPath(bodyPath)
        context.clip()

        drawBackground(in: context, tier: tier)
        drawUpperRawRegion(in: context, tier: tier)
        drawLowerStructuredRegion(in: context, tier: tier)
        drawScanBeamAndGlow(in: context, scale: scale, tier: tier)
        drawViewfinderBrackets(in: context, scale: scale, tier: tier)
        drawInnerRimHighlight(in: context, tier: tier)

        context.restoreGState()
        context.restoreGState()

        guard let image = context.makeImage() else {
            throw IconGenerationError.imageSnapshotFailed("\(pixelSize)x\(pixelSize)")
        }
        return image
    }

    /// sRGB カラースペースで CGColor を生成する
    /// - Parameter r: 赤成分（0.0〜1.0）
    /// - Parameter g: 緑成分（0.0〜1.0）
    /// - Parameter b: 青成分（0.0〜1.0）
    /// - Parameter a: 不透明度（0.0〜1.0）
    /// - Returns: 生成された CGColor
    private func rgba(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
        CGColor(colorSpace: colorSpace, components: [r, g, b, a])!
    }

    /// 16 進カラーコードから sRGB の CGColor を生成する
    /// - Parameter hex: 0xRRGGBB 形式のカラー値
    /// - Parameter alpha: 不透明度（0.0〜1.0）
    /// - Returns: 生成された CGColor
    private func hexColor(_ hex: UInt32, alpha: CGFloat = 1.0) -> CGColor {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        return rgba(r, g, b, alpha)
    }

    /// macOS アイコン規格に沿った連続曲率スクワークルのパスを生成する
    /// - Parameter rect: スクワークルを収める外接矩形
    /// - Returns: 閉じた連続曲率スクワークルの CGPath
    private func makeSquirclePath(in rect: CGRect) -> CGPath {
        let s = min(Self.squircleCornerReach * (rect.width / 824.0), rect.width * 0.45)
        let h = s * (1.0 - Self.squircleHandleFactor)

        let minX = rect.minX
        let maxX = rect.maxX
        let minY = rect.minY
        let maxY = rect.maxY

        let path = CGMutablePath()
        // 上辺左端から時計回りに 4 隅を滑らかな 3 次ベジェ曲線で接続する
        path.move(to: CGPoint(x: minX + s, y: minY))
        path.addLine(to: CGPoint(x: maxX - s, y: minY))
        path.addCurve(
            to: CGPoint(x: maxX, y: minY + s),
            control1: CGPoint(x: maxX - h, y: minY),
            control2: CGPoint(x: maxX, y: minY + h)
        )
        path.addLine(to: CGPoint(x: maxX, y: maxY - s))
        path.addCurve(
            to: CGPoint(x: maxX - s, y: maxY),
            control1: CGPoint(x: maxX, y: maxY - h),
            control2: CGPoint(x: maxX - h, y: maxY)
        )
        path.addLine(to: CGPoint(x: minX + s, y: maxY))
        path.addCurve(
            to: CGPoint(x: minX, y: maxY - s),
            control1: CGPoint(x: minX + h, y: maxY),
            control2: CGPoint(x: minX, y: maxY - h)
        )
        path.addLine(to: CGPoint(x: minX, y: minY + s))
        path.addCurve(
            to: CGPoint(x: minX + s, y: minY),
            control1: CGPoint(x: minX, y: minY + h),
            control2: CGPoint(x: minX + h, y: minY)
        )
        path.closeSubpath()
        return path
    }

    /// 透過余白内に自然に収まるドロップシャドウを描画する
    /// - Parameter context: 描画先の CGContext
    /// - Parameter path: スクワークル本体のパス
    /// - Parameter scale: 1024 基準座標から実ピクセルへの拡大率
    /// - Parameter tier: 光学ディテール段階
    private func drawOuterDropShadow(
        in context: CGContext,
        path: CGPath,
        scale: CGFloat,
        tier: OpticalDetailTier
    ) {
        // CoreGraphics の影オフセットは既定ユーザー空間（下向きが負）で指定されるため scale を掛ける
        switch tier {
        case .large:
            // 大きく柔らかな環境影
            context.saveGState()
            context.setShadow(
                offset: CGSize(width: 0, height: -16.0 * scale),
                blur: 28.0 * scale,
                color: hexColor(0x020612, alpha: 0.42)
            )
            context.setFillColor(hexColor(0x0A101E, alpha: 1.0))
            context.addPath(path)
            context.fillPath()
            context.restoreGState()

            // 本体の輪郭を引き締める近接影
            context.saveGState()
            context.setShadow(
                offset: CGSize(width: 0, height: -4.0 * scale),
                blur: 8.0 * scale,
                color: hexColor(0x020612, alpha: 0.24)
            )
            context.setFillColor(hexColor(0x0A101E, alpha: 1.0))
            context.addPath(path)
            context.fillPath()
            context.restoreGState()

        case .medium:
            context.saveGState()
            context.setShadow(
                offset: CGSize(width: 0, height: -12.0 * scale),
                blur: 20.0 * scale,
                color: hexColor(0x020612, alpha: 0.36)
            )
            context.setFillColor(hexColor(0x0A101E, alpha: 1.0))
            context.addPath(path)
            context.fillPath()
            context.restoreGState()

        case .small:
            context.saveGState()
            context.setShadow(
                offset: CGSize(width: 0, height: -8.0 * scale),
                blur: 10.0 * scale,
                color: hexColor(0x020612, alpha: 0.28)
            )
            context.setFillColor(hexColor(0x0A101E, alpha: 1.0))
            context.addPath(path)
            context.fillPath()
            context.restoreGState()

        case .tiny:
            // 16px では輪郭を滲ませないよう極控えめな近接影のみとする
            context.saveGState()
            context.setShadow(
                offset: CGSize(width: 0, height: -4.0 * scale),
                blur: 5.0 * scale,
                color: hexColor(0x020612, alpha: 0.24)
            )
            context.setFillColor(hexColor(0x0A101E, alpha: 1.0))
            context.addPath(path)
            context.fillPath()
            context.restoreGState()
        }
    }

    /// ダークスレート〜ディープネイビー基調の背景グラデーションと繊細な環境光を描画する
    /// - Parameter context: 描画先の CGContext
    /// - Parameter tier: 光学ディテール段階
    private func drawBackground(in context: CGContext, tier: OpticalDetailTier) {
        let rect = Self.squircleRect

        // ベースとなる斜め方向の深いスレート〜ネイビーグラデーション
        let baseColors = [
            hexColor(0x1E2D45),
            hexColor(0x131E33),
            hexColor(0x09101F)
        ] as CFArray
        let baseLocations: [CGFloat] = [0.0, 0.52, 1.0]
        if let baseGradient = CGGradient(
            colorsSpace: colorSpace,
            colors: baseColors,
            locations: baseLocations
        ) {
            context.drawLinearGradient(
                baseGradient,
                start: CGPoint(x: rect.minX + 120.0, y: rect.minY),
                end: CGPoint(x: rect.maxX - 100.0, y: rect.maxY),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }

        // 上部のわずかな環境光（macOS アイコンらしい上品な立体感）
        if tier == .large || tier == .medium {
            let sheenColors = [
                hexColor(0x93C5FD, alpha: 0.14),
                hexColor(0x60A5FA, alpha: 0.04),
                hexColor(0x60A5FA, alpha: 0.0)
            ] as CFArray
            let sheenLocations: [CGFloat] = [0.0, 0.45, 1.0]
            if let sheenGradient = CGGradient(
                colorsSpace: colorSpace,
                colors: sheenColors,
                locations: sheenLocations
            ) {
                context.drawRadialGradient(
                    sheenGradient,
                    startCenter: CGPoint(x: 512.0, y: 148.0),
                    startRadius: 0.0,
                    endCenter: CGPoint(x: 512.0, y: 190.0),
                    endRadius: 460.0,
                    options: []
                )
            }
        }

        // スキャンライン背面から滲むシアン〜ブルーの柔らかな環境グロー（startRadius = 0 で中央欠けを防止）
        let ambientAlpha: CGFloat = (tier == .small || tier == .tiny) ? 0.24 : 0.20
        let glowColors = [
            hexColor(0x06B6D4, alpha: ambientAlpha),
            hexColor(0x0284C7, alpha: ambientAlpha * 0.42),
            hexColor(0x0284C7, alpha: 0.0)
        ] as CFArray
        let glowLocations: [CGFloat] = [0.0, 0.48, 1.0]
        if let glowGradient = CGGradient(
            colorsSpace: colorSpace,
            colors: glowColors,
            locations: glowLocations
        ) {
            context.drawRadialGradient(
                glowGradient,
                startCenter: CGPoint(x: 512.0, y: 492.0),
                startRadius: 0.0,
                endCenter: CGPoint(x: 512.0, y: 492.0),
                endRadius: 360.0,
                options: []
            )
        }
    }

    /// スキャンライン上側の「認識対象（未変換の画像・抽象テキスト領域）」を描画する
    /// - Parameter context: 描画先の CGContext
    /// - Parameter tier: 光学ディテール段階
    private func drawUpperRawRegion(in context: CGContext, tier: OpticalDetailTier) {
        switch tier {
        case .large, .medium:
            // 未変換コンテンツを包む淡い半透明の認識カード領域
            let cardRect = CGRect(x: 318.0, y: 314.0, width: 388.0, height: 140.0)
            let cardPath = CGPath(
                roundedRect: cardRect,
                cornerWidth: 24.0,
                cornerHeight: 24.0,
                transform: nil
            )
            context.saveGState()
            context.setFillColor(hexColor(0xBAE6FD, alpha: 0.085))
            context.addPath(cardPath)
            context.fillPath()

            context.setStrokeColor(hexColor(0xBAE6FD, alpha: 0.18))
            context.setLineWidth(tier == .large ? 3.5 : 5.0)
            context.addPath(cardPath)
            context.strokePath()
            context.restoreGState()

            // 左側: 画像素材を象徴するミニマルな角丸サムネイル幾何学ブロック
            let thumbRect = CGRect(x: 344.0, y: 340.0, width: 88.0, height: 88.0)
            let thumbPath = CGPath(
                roundedRect: thumbRect,
                cornerWidth: 18.0,
                cornerHeight: 18.0,
                transform: nil
            )
            context.saveGState()
            context.setFillColor(hexColor(0x93C5FD, alpha: 0.20))
            context.addPath(thumbPath)
            context.fillPath()

            // サムネイル内の抽象的な山シルエットと光の丸（文字を使わず「画像」を直感的に伝える）
            context.addPath(thumbPath)
            context.clip()

            let mountain = CGMutablePath()
            mountain.move(to: CGPoint(x: 340.0, y: 428.0))
            mountain.addLine(to: CGPoint(x: 374.0, y: 388.0))
            mountain.addLine(to: CGPoint(x: 396.0, y: 408.0))
            mountain.addLine(to: CGPoint(x: 416.0, y: 382.0))
            mountain.addLine(to: CGPoint(x: 438.0, y: 428.0))
            mountain.closeSubpath()
            context.setFillColor(hexColor(0xBAE6FD, alpha: 0.34))
            context.addPath(mountain)
            context.fillPath()

            let sunRect = CGRect(x: 398.0, y: 356.0, width: 16.0, height: 16.0)
            context.setFillColor(hexColor(0xE0F2FE, alpha: 0.42))
            context.fillEllipse(in: sunRect)
            context.restoreGState()

            // 右側: 読み取り途中の淡い未変換テキスト行（下側の鮮明な構造化バーとのコントラストを作る）
            let rawBarAlpha: CGFloat = (tier == .large) ? 0.36 : 0.42
            let rawBars: [(CGRect, CGFloat)] = [
                (CGRect(x: 454.0, y: 348.0, width: 222.0, height: 18.0), 0.42),
                (CGRect(x: 454.0, y: 378.0, width: 174.0, height: 16.0), rawBarAlpha),
                (CGRect(x: 454.0, y: 406.0, width: 204.0, height: 16.0), rawBarAlpha * 0.85)
            ]
            for (rect, alpha) in rawBars {
                fillRoundedBar(in: context, rect: rect, color: hexColor(0xCBE7FF, alpha: alpha))
            }

        case .small:
            // 32px 向け: 抽象画像ブロック＋間隔を広げた 2 本の未変換バーで明快に表現する
            let thumbRect = CGRect(x: 304.0, y: 318.0, width: 112.0, height: 112.0)
            let thumbPath = CGPath(
                roundedRect: thumbRect,
                cornerWidth: 26.0,
                cornerHeight: 26.0,
                transform: nil
            )
            context.setFillColor(hexColor(0x93C5FD, alpha: 0.36))
            context.addPath(thumbPath)
            context.fillPath()

            fillRoundedBar(
                in: context,
                rect: CGRect(x: 448.0, y: 322.0, width: 264.0, height: 34.0),
                color: hexColor(0xCBE7FF, alpha: 0.46)
            )
            fillRoundedBar(
                in: context,
                rect: CGRect(x: 448.0, y: 392.0, width: 196.0, height: 34.0),
                color: hexColor(0xCBE7FF, alpha: 0.38)
            )

        case .tiny:
            // 16px 向け: スキャンライン上側に 1 塊の淡い抽象画像バーを配置し、下側との対比を鮮明にする
            let thumbRect = CGRect(x: 310.0, y: 316.0, width: 116.0, height: 100.0)
            let thumbPath = CGPath(
                roundedRect: thumbRect,
                cornerWidth: 26.0,
                cornerHeight: 26.0,
                transform: nil
            )
            context.setFillColor(hexColor(0x93C5FD, alpha: 0.38))
            context.addPath(thumbPath)
            context.fillPath()

            fillRoundedBar(
                in: context,
                rect: CGRect(x: 462.0, y: 334.0, width: 248.0, height: 64.0),
                color: hexColor(0xCBE7FF, alpha: 0.46)
            )
        }
    }

    /// スキャンライン下側の「変換後の構造化テキスト行（見出しバー・インデント／リストバー）」を描画する
    /// - Parameter context: 描画先の CGContext
    /// - Parameter tier: 光学ディテール段階
    private func drawLowerStructuredRegion(in context: CGContext, tier: OpticalDetailTier) {
        switch tier {
        case .large, .medium:
            let barBoost: CGFloat = (tier == .medium) ? 4.0 : 0.0

            // 1 行目: 見出しマーカー（シアン）＋高コントラストなホワイト見出しバー（右端 706 で上段カードと整列）
            let markerRect = CGRect(
                x: 318.0,
                y: 544.0,
                width: 34.0,
                height: 32.0 + barBoost
            )
            fillRoundedBar(
                in: context,
                rect: markerRect,
                cornerRadius: 11.0,
                color: hexColor(0x38BDF8, alpha: 1.0)
            )

            let headingRect = CGRect(
                x: 370.0,
                y: 544.0,
                width: 336.0,
                height: 32.0 + barBoost
            )
            fillLinearGradientBar(
                in: context,
                rect: headingRect,
                startColor: hexColor(0xFFFFFF, alpha: 1.0),
                endColor: hexColor(0xE0F2FE, alpha: 0.96)
            )

            // 2 行目: インデントされた構造化リスト要素（ドット＋アイスブルーバー）
            let dot1Size: CGFloat = 24.0 + barBoost * 0.5
            let dot1Rect = CGRect(x: 372.0, y: 608.0, width: dot1Size, height: dot1Size)
            context.setFillColor(hexColor(0x67E8F9, alpha: 0.96))
            context.fillEllipse(in: dot1Rect)

            let line2Rect = CGRect(
                x: 414.0,
                y: 607.0,
                width: 292.0,
                height: 26.0 + barBoost
            )
            fillRoundedBar(in: context, rect: line2Rect, color: hexColor(0xDCF0FF, alpha: 0.94))

            // 3 行目: インデントされた 2 つ目の構造化要素（ドット＋やや短めのバーで階層リズムを作る）
            let dot2Rect = CGRect(x: 372.0, y: 664.0, width: dot1Size, height: dot1Size)
            context.setFillColor(hexColor(0x38BDF8, alpha: 0.92))
            context.fillEllipse(in: dot2Rect)

            let line3Rect = CGRect(
                x: 414.0,
                y: 663.0,
                width: 224.0,
                height: 26.0 + barBoost
            )
            fillRoundedBar(in: context, rect: line3Rect, color: hexColor(0xB8DCFF, alpha: 0.88))

        case .small:
            // 32px 向け: 2 段の太い構造化バー（見出し＋インデント行）で確実に視認できるようにする
            fillRoundedBar(
                in: context,
                rect: CGRect(x: 304.0, y: 560.0, width: 416.0, height: 50.0),
                color: hexColor(0xFFFFFF, alpha: 0.98)
            )

            let dotRect = CGRect(x: 344.0, y: 650.0, width: 46.0, height: 46.0)
            context.setFillColor(hexColor(0x38BDF8, alpha: 1.0))
            context.fillEllipse(in: dotRect)

            fillRoundedBar(
                in: context,
                rect: CGRect(x: 414.0, y: 652.0, width: 294.0, height: 44.0),
                color: hexColor(0xD8EEFF, alpha: 0.95)
            )

        case .tiny:
            // 16px 向け: 十分な間隔を確保した太い見出しバー＋短いインデントバーで潰れを防止する
            fillRoundedBar(
                in: context,
                rect: CGRect(x: 308.0, y: 568.0, width: 408.0, height: 58.0),
                color: hexColor(0xFFFFFF, alpha: 0.98)
            )

            fillRoundedBar(
                in: context,
                rect: CGRect(x: 380.0, y: 678.0, width: 260.0, height: 52.0),
                color: hexColor(0xBAE6FD, alpha: 0.94)
            )
        }
    }

    /// 水平スキャンラインと繊細なシアン〜ブルーのグロー・スキャン光の帯を描画する
    /// - Parameter context: 描画先の CGContext
    /// - Parameter scale: 1024 基準座標から実ピクセルへの拡大率
    /// - Parameter tier: 光学ディテール段階
    private func drawScanBeamAndGlow(
        in context: CGContext,
        scale: CGFloat,
        tier: OpticalDetailTier
    ) {
        let beamY: CGFloat = 492.0
        let beamMinX: CGFloat
        let beamMaxX: CGFloat
        let outerHeight: CGFloat
        let coreHeight: CGFloat
        let glowBlur: CGFloat

        switch tier {
        case .large:
            beamMinX = 204.0
            beamMaxX = 820.0
            outerHeight = 16.0
            coreHeight = 6.5
            glowBlur = 24.0
        case .medium:
            beamMinX = 200.0
            beamMaxX = 824.0
            outerHeight = 22.0
            coreHeight = 9.0
            glowBlur = 20.0
        case .small:
            beamMinX = 188.0
            beamMaxX = 836.0
            outerHeight = 40.0
            coreHeight = 16.0
            glowBlur = 14.0
        case .tiny:
            beamMinX = 182.0
            beamMaxX = 842.0
            outerHeight = 56.0
            coreHeight = 24.0
            glowBlur = 10.0
        }

        // スキャンライン上方向への光学スキャン帯（楕円クリップで左右端を柔らかく溶け込ませる）
        if tier == .large || tier == .medium {
            let washRect = CGRect(
                x: 256.0,
                y: beamY - 94.0,
                width: 512.0,
                height: 94.0
            )
            let washColors = [
                hexColor(0x22D3EE, alpha: 0.0),
                hexColor(0x06B6D4, alpha: 0.09),
                hexColor(0x22D3EE, alpha: 0.24)
            ] as CFArray
            let washLocations: [CGFloat] = [0.0, 0.58, 1.0]
            if let washGradient = CGGradient(
                colorsSpace: colorSpace,
                colors: washColors,
                locations: washLocations
            ) {
                context.saveGState()
                let softMaskRect = CGRect(
                    x: 268.0,
                    y: beamY - 94.0,
                    width: 488.0,
                    height: 188.0
                )
                context.clip(to: washRect)
                context.addEllipse(in: softMaskRect)
                context.clip()
                context.drawLinearGradient(
                    washGradient,
                    start: CGPoint(x: 512.0, y: washRect.minY),
                    end: CGPoint(x: 512.0, y: washRect.maxY),
                    options: []
                )
                context.restoreGState()
            }
        }

        // 外側のシアン〜ブルーグロー本体
        let outerRect = CGRect(
            x: beamMinX,
            y: beamY - outerHeight / 2.0,
            width: beamMaxX - beamMinX,
            height: outerHeight
        )
        let outerPath = CGPath(
            roundedRect: outerRect,
            cornerWidth: outerHeight / 2.0,
            cornerHeight: outerHeight / 2.0,
            transform: nil
        )

        context.saveGState()
        context.setShadow(
            offset: .zero,
            blur: glowBlur * scale,
            color: hexColor(0x22D3EE, alpha: 0.90)
        )
        context.addPath(outerPath)
        context.setFillColor(hexColor(0x0EA5E9, alpha: 0.92))
        context.fillPath()
        context.restoreGState()

        // 水平方向に中央がより明るく輝くシアングラデーションバー
        context.saveGState()
        context.addPath(outerPath)
        context.clip()
        let beamColors = [
            hexColor(0x0284C7, alpha: 0.85),
            hexColor(0x22D3EE, alpha: 1.0),
            hexColor(0x67E8F9, alpha: 1.0),
            hexColor(0x22D3EE, alpha: 1.0),
            hexColor(0x0284C7, alpha: 0.85)
        ] as CFArray
        let beamLocations: [CGFloat] = [0.0, 0.22, 0.50, 0.78, 1.0]
        if let beamGradient = CGGradient(
            colorsSpace: colorSpace,
            colors: beamColors,
            locations: beamLocations
        ) {
            context.drawLinearGradient(
                beamGradient,
                start: CGPoint(x: beamMinX, y: beamY),
                end: CGPoint(x: beamMaxX, y: beamY),
                options: []
            )
        }
        context.restoreGState()

        // レーザー中心の高輝度アイスホワイト芯線
        let coreInset: CGFloat = (tier == .small || tier == .tiny) ? 20.0 : 28.0
        let coreRect = CGRect(
            x: beamMinX + coreInset,
            y: beamY - coreHeight / 2.0,
            width: (beamMaxX - beamMinX) - coreInset * 2.0,
            height: coreHeight
        )
        fillRoundedBar(in: context, rect: coreRect, color: hexColor(0xF0FDFF, alpha: 0.98))
    }

    /// 4 隅の角丸ブラケット（ビューファインダー／スキャン枠）を描画する
    /// - Parameter context: 描画先の CGContext
    /// - Parameter scale: 1024 基準座標から実ピクセルへの拡大率
    /// - Parameter tier: 光学ディテール段階
    private func drawViewfinderBrackets(
        in context: CGContext,
        scale: CGFloat,
        tier: OpticalDetailTier
    ) {
        let frameRect: CGRect
        let cornerRadius: CGFloat
        let armLength: CGFloat
        let lineWidth: CGFloat

        switch tier {
        case .large:
            frameRect = CGRect(x: 244.0, y: 244.0, width: 536.0, height: 536.0)
            cornerRadius = 46.0
            armLength = 112.0
            lineWidth = 30.0
        case .medium:
            frameRect = CGRect(x: 236.0, y: 236.0, width: 552.0, height: 552.0)
            cornerRadius = 46.0
            armLength = 118.0
            lineWidth = 38.0
        case .small:
            frameRect = CGRect(x: 218.0, y: 218.0, width: 588.0, height: 588.0)
            cornerRadius = 50.0
            armLength = 136.0
            lineWidth = 54.0
        case .tiny:
            frameRect = CGRect(x: 206.0, y: 206.0, width: 612.0, height: 612.0)
            cornerRadius = 52.0
            armLength = 148.0
            lineWidth = 62.0
        }

        let minX = frameRect.minX
        let maxX = frameRect.maxX
        let minY = frameRect.minY
        let maxY = frameRect.maxY

        let bracketsPath = CGMutablePath()

        // 左上ブラケット
        bracketsPath.move(to: CGPoint(x: minX, y: minY + armLength))
        bracketsPath.addArc(
            tangent1End: CGPoint(x: minX, y: minY),
            tangent2End: CGPoint(x: minX + armLength, y: minY),
            radius: cornerRadius
        )
        bracketsPath.addLine(to: CGPoint(x: minX + armLength, y: minY))

        // 右上ブラケット
        bracketsPath.move(to: CGPoint(x: maxX - armLength, y: minY))
        bracketsPath.addArc(
            tangent1End: CGPoint(x: maxX, y: minY),
            tangent2End: CGPoint(x: maxX, y: minY + armLength),
            radius: cornerRadius
        )
        bracketsPath.addLine(to: CGPoint(x: maxX, y: minY + armLength))

        // 右下ブラケット
        bracketsPath.move(to: CGPoint(x: maxX, y: maxY - armLength))
        bracketsPath.addArc(
            tangent1End: CGPoint(x: maxX, y: maxY),
            tangent2End: CGPoint(x: maxX - armLength, y: maxY),
            radius: cornerRadius
        )
        bracketsPath.addLine(to: CGPoint(x: maxX - armLength, y: maxY))

        // 左下ブラケット
        bracketsPath.move(to: CGPoint(x: minX + armLength, y: maxY))
        bracketsPath.addArc(
            tangent1End: CGPoint(x: minX, y: maxY),
            tangent2End: CGPoint(x: minX, y: maxY - armLength),
            radius: cornerRadius
        )
        bracketsPath.addLine(to: CGPoint(x: minX, y: maxY - armLength))

        // ブラケットを立体的に浮かせる微細なシャドウを付与した上でグラデーションストロークを描画する
        context.saveGState()
        if tier == .large {
            context.setShadow(
                offset: CGSize(width: 0, height: -5.0 * scale),
                blur: 10.0 * scale,
                color: hexColor(0x020817, alpha: 0.45)
            )
        }
        context.setLineWidth(lineWidth)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.addPath(bracketsPath)
        context.replacePathWithStrokedPath()
        context.clip()

        let bracketColors = [
            hexColor(0xFFFFFF, alpha: 0.98),
            hexColor(0xE0F2FE, alpha: 0.96),
            hexColor(0xBAE6FD, alpha: 0.94)
        ] as CFArray
        let bracketLocations: [CGFloat] = [0.0, 0.55, 1.0]
        if let bracketGradient = CGGradient(
            colorsSpace: colorSpace,
            colors: bracketColors,
            locations: bracketLocations
        ) {
            context.drawLinearGradient(
                bracketGradient,
                start: CGPoint(x: 512.0, y: minY - lineWidth),
                end: CGPoint(x: 512.0, y: maxY + lineWidth),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }
        context.restoreGState()
    }

    /// スクワークル外周に繊細な内側リムハイライトを描画し、ダーク背景上でも輪郭を引き締める
    /// - Parameter context: 描画先の CGContext
    /// - Parameter tier: 光学ディテール段階
    private func drawInnerRimHighlight(in context: CGContext, tier: OpticalDetailTier) {
        let inset: CGFloat
        let strokeWidth: CGFloat
        let topAlpha: CGFloat
        let bottomAlpha: CGFloat

        switch tier {
        case .large:
            inset = 3.0
            strokeWidth = 5.0
            topAlpha = 0.28
            bottomAlpha = 0.08
        case .medium:
            inset = 4.0
            strokeWidth = 8.0
            topAlpha = 0.26
            bottomAlpha = 0.10
        case .small:
            inset = 8.0
            strokeWidth = 14.0
            topAlpha = 0.22
            bottomAlpha = 0.12
        case .tiny:
            inset = 10.0
            strokeWidth = 18.0
            topAlpha = 0.24
            bottomAlpha = 0.14
        }

        let insetRect = Self.squircleRect.insetBy(dx: inset, dy: inset)
        let rimPath = makeSquirclePath(in: insetRect)

        context.saveGState()
        context.setLineWidth(strokeWidth)
        context.addPath(rimPath)
        context.replacePathWithStrokedPath()
        context.clip()

        let rimColors = [
            hexColor(0xE0F2FE, alpha: topAlpha),
            hexColor(0x93C5FD, alpha: (topAlpha + bottomAlpha) * 0.45),
            hexColor(0x38BDF8, alpha: bottomAlpha)
        ] as CFArray
        let rimLocations: [CGFloat] = [0.0, 0.45, 1.0]
        if let rimGradient = CGGradient(
            colorsSpace: colorSpace,
            colors: rimColors,
            locations: rimLocations
        ) {
            context.drawLinearGradient(
                rimGradient,
                start: CGPoint(x: 512.0, y: insetRect.minY),
                end: CGPoint(x: 512.0, y: insetRect.maxY),
                options: []
            )
        }
        context.restoreGState()
    }

    /// 指定矩形を単色の角丸バー（カプセル）で塗りつぶす
    /// - Parameter context: 描画先の CGContext
    /// - Parameter rect: バーの外接矩形
    /// - Parameter cornerRadius: 角丸半径（未指定時は高さの半分で完全カプセル形状）
    /// - Parameter color: 塗りつぶし色
    private func fillRoundedBar(
        in context: CGContext,
        rect: CGRect,
        cornerRadius: CGFloat? = nil,
        color: CGColor
    ) {
        let radius = min(cornerRadius ?? (rect.height / 2.0), min(rect.width, rect.height) / 2.0)
        let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        context.setFillColor(color)
        context.addPath(path)
        context.fillPath()
    }

    /// 指定矩形を垂直グラデーションの角丸バーで塗りつぶす
    /// - Parameter context: 描画先の CGContext
    /// - Parameter rect: バーの外接矩形
    /// - Parameter startColor: 上端の開始色
    /// - Parameter endColor: 下端の終了色
    private func fillLinearGradientBar(
        in context: CGContext,
        rect: CGRect,
        startColor: CGColor,
        endColor: CGColor
    ) {
        let radius = min(rect.width, rect.height) / 2.0
        let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

        context.saveGState()
        context.addPath(path)
        context.clip()
        if let gradient = CGGradient(
            colorsSpace: colorSpace,
            colors: [startColor, endColor] as CFArray,
            locations: [0.0, 1.0]
        ) {
            context.drawLinearGradient(
                gradient,
                start: CGPoint(x: rect.midX, y: rect.minY),
                end: CGPoint(x: rect.midX, y: rect.maxY),
                options: []
            )
        }
        context.restoreGState()
    }
}

/// 生成対象となる macOS AppIcon 全 10 スロットの定義一覧を返す
/// - Returns: AppIcon.appiconset の全 10 スロット仕様配列
func makeAppIconSlots() -> [IconSlotSpec] {
    [
        IconSlotSpec(filename: "icon_16x16.png", pointSizeLabel: "16x16", scaleLabel: "1x", pixelSize: 16),
        IconSlotSpec(filename: "icon_16x16@2x.png", pointSizeLabel: "16x16", scaleLabel: "2x", pixelSize: 32),
        IconSlotSpec(filename: "icon_32x32.png", pointSizeLabel: "32x32", scaleLabel: "1x", pixelSize: 32),
        IconSlotSpec(filename: "icon_32x32@2x.png", pointSizeLabel: "32x32", scaleLabel: "2x", pixelSize: 64),
        IconSlotSpec(filename: "icon_128x128.png", pointSizeLabel: "128x128", scaleLabel: "1x", pixelSize: 128),
        IconSlotSpec(filename: "icon_128x128@2x.png", pointSizeLabel: "128x128", scaleLabel: "2x", pixelSize: 256),
        IconSlotSpec(filename: "icon_256x256.png", pointSizeLabel: "256x256", scaleLabel: "1x", pixelSize: 256),
        IconSlotSpec(filename: "icon_256x256@2x.png", pointSizeLabel: "256x256", scaleLabel: "2x", pixelSize: 512),
        IconSlotSpec(filename: "icon_512x512.png", pointSizeLabel: "512x512", scaleLabel: "1x", pixelSize: 512),
        IconSlotSpec(filename: "icon_512x512@2x.png", pointSizeLabel: "512x512", scaleLabel: "2x", pixelSize: 1024)
    ]
}

/// CGImage を PNG 形式で指定パスへ書き出す
/// - Parameter image: 書き出す CGImage
/// - Parameter destinationURL: 出力先 PNG ファイルの URL
func writePNG(_ image: CGImage, to destinationURL: URL) throws {
    guard let destination = CGImageDestinationCreateWithURL(
        destinationURL as CFURL,
        UTType.png.identifier as CFString,
        1,
        nil
    ) else {
        throw IconGenerationError.pngExportFailed(destinationURL)
    }

    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        throw IconGenerationError.pngExportFailed(destinationURL)
    }
}

/// コマンドライン引数を解析し、PNG 出力先ディレクトリ URL を決定する
/// - Parameter arguments: `CommandLine.arguments` の配列
/// - Returns: 出力先ディレクトリの絶対 URL
func resolveOutputDirectory(from arguments: [String]) throws -> URL {
    let scriptURL = URL(fileURLWithPath: arguments[0]).standardizedFileURL
    let repoRootURL = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
    let defaultOutputURL = repoRootURL
        .appendingPathComponent("OCRft", isDirectory: true)
        .appendingPathComponent("Assets.xcassets", isDirectory: true)
        .appendingPathComponent("AppIcon.appiconset", isDirectory: true)

    var index = 1
    var customOutputPath: String?

    while index < arguments.count {
        let arg = arguments[index]
        switch arg {
        case "--output", "-o":
            let valueIndex = index + 1
            guard valueIndex < arguments.count else {
                throw IconGenerationError.invalidArguments("\(arg) の後にディレクトリパスを指定してください。")
            }
            customOutputPath = arguments[valueIndex]
            index += 2
        case "--help", "-h":
            print("""
            使用方法:
              swift scripts/generate_app_icon.swift [--output <出力先ディレクトリ>]

            オプション:
              -o, --output <path>  生成先ディレクトリを指定（既定: OCRft/Assets.xcassets/AppIcon.appiconset）
              -h, --help           このヘルプを表示
            """)
            exit(0)
        default:
            throw IconGenerationError.invalidArguments("未対応のオプションです: \(arg)")
        }
    }

    if let customOutputPath {
        return URL(fileURLWithPath: customOutputPath, isDirectory: true).standardizedFileURL
    }
    return defaultOutputURL
}

/// スクリプトのメイン処理を実行し、全 10 スロットの PNG を生成・保存する
func main() throws {
    let outputDirectory = try resolveOutputDirectory(from: CommandLine.arguments)
    try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
        throw IconGenerationError.colorSpaceUnavailable
    }

    let renderer = OCRftAppIconRenderer(colorSpace: colorSpace)
    let slots = makeAppIconSlots()

    // 同一ピクセル寸法のスロット（例: 16x16@2x と 32x32@1x）はキャッシュして一貫した描画結果を書き出す
    var renderedCache: [Int: CGImage] = [:]

    for slot in slots {
        let image: CGImage
        if let cached = renderedCache[slot.pixelSize] {
            image = cached
        } else {
            let created = try renderer.render(pixelSize: slot.pixelSize)
            renderedCache[slot.pixelSize] = created
            image = created
        }

        let fileURL = outputDirectory.appendingPathComponent(slot.filename)
        try writePNG(image, to: fileURL)
        print("生成完了: \(slot.filename) (\(slot.pointSizeLabel) @\(slot.scaleLabel) -> \(slot.pixelSize)x\(slot.pixelSize)px)")
    }

    print("全 \(slots.count) スロットの AppIcon PNG を \(outputDirectory.path) へ出力しました。")
}

do {
    try main()
} catch {
    fputs("エラー: \(error.localizedDescription)\n", stderr)
    exit(1)
}
