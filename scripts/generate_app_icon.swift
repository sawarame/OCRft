#!/usr/bin/env swift
// ============================================================================
// OCRft macOS アプリアイコン生成スクリプト
// ============================================================================
//
// 【概要】
// OCRft のコア価値である「画像からの文字読み取り（OCR）」と
// 「構造化テキスト（Markdown / HTML / Text）への変換」を、
// たった 2 要素（読み取り枠 × 構造化テキスト行）の純粋なシンボルマークで表現した
// macOS 用 AppIcon（全 10 スロット、16×16px 〜 1024×1024px、sRGB・透過付き PNG）を
// macOS 標準フレームワーク（Foundation / CoreGraphics / ImageIO）のみで生成します。
//
// 【デザイン構成（案 D：枠 → テキスト記号）】
// - 深みのあるコバルト〜ロイヤルブルーの連続曲率スクワークル背景（824×824、四辺 100px 余白）
// - 左側: 読み取り対象／OCR の「O」を象徴する半透明ホワイトの角丸フレーム
// - 右側: 読み取り枠から整然と出力される 3 本の太い構造化テキストバー（見出し＋インデント 2 行）
// - 発光グローや細かい装飾を廃した 2 色基調のタイムレスなシンボル構成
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
    /// 16px の極小サイズ向け（線幅とバー間隔を最適化し潰れを防止）
    case tiny
    /// 32px の小サイズ向け（コントラストと線幅をわずかに強調）
    case small
    /// 64px の中間サイズ向け（視認性と精細感のバランスを最適化）
    case medium
    /// 128px〜1024px の高解像度向け（繊細な立体感・エッジハイライトを描画）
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

/// アイコン描画・書き出し時のエラーを表す列挙型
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

        // 2. スクワークル本体内へクリップして背景・シンボルマーク・内側ハイライトを描画する
        context.saveGState()
        context.addPath(bodyPath)
        context.clip()

        drawBackground(in: context, tier: tier)
        drawCaptureFrame(in: context, tier: tier)
        drawStructuredTextBars(in: context, scale: scale, tier: tier)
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
            context.saveGState()
            context.setShadow(
                offset: CGSize(width: 0, height: -16.0 * scale),
                blur: 28.0 * scale,
                color: hexColor(0x0B1530, alpha: 0.36)
            )
            context.setFillColor(hexColor(0x1E3A8A, alpha: 1.0))
            context.addPath(path)
            context.fillPath()
            context.restoreGState()

            context.saveGState()
            context.setShadow(
                offset: CGSize(width: 0, height: -4.0 * scale),
                blur: 8.0 * scale,
                color: hexColor(0x0B1530, alpha: 0.20)
            )
            context.setFillColor(hexColor(0x1E3A8A, alpha: 1.0))
            context.addPath(path)
            context.fillPath()
            context.restoreGState()

        case .medium:
            context.saveGState()
            context.setShadow(
                offset: CGSize(width: 0, height: -12.0 * scale),
                blur: 20.0 * scale,
                color: hexColor(0x0B1530, alpha: 0.32)
            )
            context.setFillColor(hexColor(0x1E3A8A, alpha: 1.0))
            context.addPath(path)
            context.fillPath()
            context.restoreGState()

        case .small:
            context.saveGState()
            context.setShadow(
                offset: CGSize(width: 0, height: -8.0 * scale),
                blur: 10.0 * scale,
                color: hexColor(0x0B1530, alpha: 0.26)
            )
            context.setFillColor(hexColor(0x1E3A8A, alpha: 1.0))
            context.addPath(path)
            context.fillPath()
            context.restoreGState()

        case .tiny:
            context.saveGState()
            context.setShadow(
                offset: CGSize(width: 0, height: -4.0 * scale),
                blur: 5.0 * scale,
                color: hexColor(0x0B1530, alpha: 0.22)
            )
            context.setFillColor(hexColor(0x1E3A8A, alpha: 1.0))
            context.addPath(path)
            context.fillPath()
            context.restoreGState()
        }
    }

    /// 深みのあるコバルト〜ロイヤルブルーの滑らかなグラデーション背景を描画する
    /// - Parameter context: 描画先の CGContext
    /// - Parameter tier: 光学ディテール段階
    private func drawBackground(in context: CGContext, tier: OpticalDetailTier) {
        let rect = Self.squircleRect

        // 上品で時代遅れにならないコバルト〜ディープロイヤルブルーの斜めグラデーション
        let baseColors = [
            hexColor(0x2563EB),
            hexColor(0x1D4ED8),
            hexColor(0x1E3A8A)
        ] as CFArray
        let baseLocations: [CGFloat] = [0.0, 0.48, 1.0]
        if let baseGradient = CGGradient(
            colorsSpace: colorSpace,
            colors: baseColors,
            locations: baseLocations
        ) {
            context.drawLinearGradient(
                baseGradient,
                start: CGPoint(x: rect.minX + 124.0, y: rect.minY),
                end: CGPoint(x: rect.maxX - 124.0, y: rect.maxY),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }

        // 上部の控えめな自然光ハイライト（macOS アプリアイコンらしい質感）
        if tier == .large || tier == .medium {
            let sheenColors = [
                hexColor(0xFFFFFF, alpha: 0.12),
                hexColor(0x93C5FD, alpha: 0.04),
                hexColor(0x93C5FD, alpha: 0.0)
            ] as CFArray
            let sheenLocations: [CGFloat] = [0.0, 0.45, 1.0]
            if let sheenGradient = CGGradient(
                colorsSpace: colorSpace,
                colors: sheenColors,
                locations: sheenLocations
            ) {
                context.drawRadialGradient(
                    sheenGradient,
                    startCenter: CGPoint(x: 512.0, y: 120.0),
                    startRadius: 0.0,
                    endCenter: CGPoint(x: 512.0, y: 170.0),
                    endRadius: 480.0,
                    options: []
                )
            }
        }
    }

    /// 左半分の開いた角丸フレーム（読み取り窓／OCR の「O」を象徴）を描画する
    /// - Parameter context: 描画先の CGContext
    /// - Parameter tier: 光学ディテール段階
    private func drawCaptureFrame(in context: CGContext, tier: OpticalDetailTier) {
        let leftX: CGFloat
        let rightEndX: CGFloat
        let topY: CGFloat
        let bottomY: CGFloat
        let cornerRadius: CGFloat
        let strokeWidth: CGFloat
        let alpha: CGFloat

        switch tier {
        case .large:
            leftX = 280.0
            rightEndX = 516.0
            topY = 288.0
            bottomY = 736.0
            cornerRadius = 108.0
            strokeWidth = 64.0
            alpha = 0.45
        case .medium:
            leftX = 280.0
            rightEndX = 516.0
            topY = 288.0
            bottomY = 736.0
            cornerRadius = 108.0
            strokeWidth = 68.0
            alpha = 0.48
        case .small:
            leftX = 276.0
            rightEndX = 516.0
            topY = 284.0
            bottomY = 740.0
            cornerRadius = 108.0
            strokeWidth = 76.0
            alpha = 0.52
        case .tiny:
            leftX = 268.0
            rightEndX = 516.0
            topY = 278.0
            bottomY = 746.0
            cornerRadius = 110.0
            strokeWidth = 86.0
            alpha = 0.56
        }

        // 上辺右端から反時計回りに左上下の角丸を経て下辺右端へ至る C 字フレームパスを構築する
        let framePath = CGMutablePath()
        framePath.move(to: CGPoint(x: rightEndX, y: topY))
        framePath.addArc(
            tangent1End: CGPoint(x: leftX, y: topY),
            tangent2End: CGPoint(x: leftX, y: bottomY),
            radius: cornerRadius
        )
        framePath.addArc(
            tangent1End: CGPoint(x: leftX, y: bottomY),
            tangent2End: CGPoint(x: rightEndX, y: bottomY),
            radius: cornerRadius
        )
        framePath.addLine(to: CGPoint(x: rightEndX, y: bottomY))

        context.saveGState()
        context.setStrokeColor(hexColor(0xFFFFFF, alpha: alpha))
        context.setLineWidth(strokeWidth)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.addPath(framePath)
        context.strokePath()
        context.restoreGState()
    }

    /// 読み取り枠から右側へ整然と抜ける 3 本の構造化テキストバー（見出し＋インデント 2 行）を描画する
    /// - Parameter context: 描画先の CGContext
    /// - Parameter scale: 1024 基準座標から実ピクセルへの拡大率
    /// - Parameter tier: 光学ディテール段階
    private func drawStructuredTextBars(
        in context: CGContext,
        scale: CGFloat,
        tier: OpticalDetailTier
    ) {
        let bars: [(rect: CGRect, color: CGColor)]

        switch tier {
        case .large, .medium:
            let h: CGFloat = (tier == .large) ? 64.0 : 68.0
            let offsetY: CGFloat = (h - 64.0) / 2.0
            bars = [
                // 1 行目: 見出しバー（枠の内側から右側へスッと抜ける最長バー）
                (CGRect(x: 420.0, y: 346.0 - offsetY, width: 356.0, height: h), hexColor(0xFFFFFF, alpha: 1.0)),
                // 2 行目: インデントされた構造化行 1（垂直中央 512）
                (CGRect(x: 484.0, y: 480.0 - offsetY, width: 292.0, height: h), hexColor(0xFFFFFF, alpha: 1.0)),
                // 3 行目: インデントされた構造化行 2（柔らかなアイスブルーでリズムを演出）
                (CGRect(x: 484.0, y: 614.0 - offsetY, width: 212.0, height: h), hexColor(0xBFDBFE, alpha: 0.96))
            ]

        case .small:
            // 32px 向け: バーをわずかに太くして輪郭を強調
            bars = [
                (CGRect(x: 416.0, y: 338.0, width: 364.0, height: 74.0), hexColor(0xFFFFFF, alpha: 1.0)),
                (CGRect(x: 484.0, y: 475.0, width: 296.0, height: 74.0), hexColor(0xFFFFFF, alpha: 1.0)),
                (CGRect(x: 484.0, y: 612.0, width: 216.0, height: 74.0), hexColor(0xBFDBFE, alpha: 0.96))
            ]

        case .tiny:
            // 16px 向け: 3 本が潰れず独立して見えるよう間隔と太さを最適化
            bars = [
                (CGRect(x: 410.0, y: 326.0, width: 374.0, height: 80.0), hexColor(0xFFFFFF, alpha: 1.0)),
                (CGRect(x: 484.0, y: 472.0, width: 300.0, height: 80.0), hexColor(0xFFFFFF, alpha: 1.0)),
                (CGRect(x: 484.0, y: 618.0, width: 220.0, height: 80.0), hexColor(0xBFDBFE, alpha: 0.98))
            ]
        }

        context.saveGState()
        // 大サイズでは純白バーにごく繊細な立体影を落とし、背景との分離感と品格を高める
        if tier == .large {
            context.setShadow(
                offset: CGSize(width: 0, height: -8.0 * scale),
                blur: 14.0 * scale,
                color: hexColor(0x0F172A, alpha: 0.24)
            )
        }
        for bar in bars {
            fillRoundedBar(in: context, rect: bar.rect, color: bar.color)
        }
        context.restoreGState()
    }

    /// スクワークル外周に繊細な内側リムハイライトを描画する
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
            topAlpha = 0.22
            bottomAlpha = 0.06
        case .medium:
            inset = 4.0
            strokeWidth = 8.0
            topAlpha = 0.22
            bottomAlpha = 0.08
        case .small:
            inset = 8.0
            strokeWidth = 14.0
            topAlpha = 0.20
            bottomAlpha = 0.08
        case .tiny:
            inset = 10.0
            strokeWidth = 18.0
            topAlpha = 0.20
            bottomAlpha = 0.10
        }

        let insetRect = Self.squircleRect.insetBy(dx: inset, dy: inset)
        let rimPath = makeSquirclePath(in: insetRect)

        context.saveGState()
        context.setLineWidth(strokeWidth)
        context.addPath(rimPath)
        context.replacePathWithStrokedPath()
        context.clip()

        let rimColors = [
            hexColor(0xFFFFFF, alpha: topAlpha),
            hexColor(0xBFDBFE, alpha: (topAlpha + bottomAlpha) * 0.45),
            hexColor(0x93C5FD, alpha: bottomAlpha)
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

    /// 指定矩形を単色の角丸カプセルバーで塗りつぶす
    /// - Parameter context: 描画先の CGContext
    /// - Parameter rect: バーの外接矩形
    /// - Parameter color: 塗りつぶし色
    private func fillRoundedBar(in context: CGContext, rect: CGRect, color: CGColor) {
        let radius = min(rect.width, rect.height) / 2.0
        let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        context.setFillColor(color)
        context.addPath(path)
        context.fillPath()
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
