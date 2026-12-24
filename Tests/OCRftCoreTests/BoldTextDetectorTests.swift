import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import OCRftCore

/// 合成 CGImage を用いてオフライン太字判定（ライト背景・ダーク背景・均一ウェイト誤検出防止）を検証するテストスイート
@Suite("BoldTextDetector 合成画像オフライン太字判定検証")
struct BoldTextDetectorTests {
    /// 合成画像に描画する 1 テキスト断片を表す内部構造体
    private struct StyledSegment {
        /// 描画する文字列
        let text: String
        /// 太字フォントで描画する場合は true
        let isBold: Bool
    }

    /// 合成画像に描画する 1 行分のテキスト仕様を表す内部構造体
    private struct RenderedLine {
        /// 行を構成するスタイル付きテキスト断片配列
        let segments: [StyledSegment]
        /// フォントサイズ（ポイント）
        let fontSize: CGFloat
    }

    /// 指定された背景色・文字色・行仕様で合成 CGImage を描画して返すヘルパー関数
    /// - Parameter width: 画像のピクセル幅
    /// - Parameter height: 画像のピクセル高さ
    /// - Parameter backgroundColor: 背景色（CGColor）
    /// - Parameter textColor: 文字色（CGColor）
    /// - Parameter lines: 上から順に描画する行仕様配列
    /// - Returns: 生成された CGImage
    private func renderSyntheticImage(
        width: Int = 1120,
        height: Int = 420,
        backgroundColor: CGColor,
        textColor: CGColor,
        lines: [RenderedLine]
    ) throws -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw VisionOCRError.invalidImage
        }

        context.setFillColor(backgroundColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        // OS バージョン差によるサブピクセルスムージングの太さ・潰れ差を抑えるため無効化する
        context.setAllowsFontSmoothing(false)
        context.setShouldSmoothFonts(false)

        var currentY = CGFloat(height) - 80.0
        for line in lines {
            let attributed = NSMutableAttributedString()
            for segment in line.segments {
                let fontName: CFString = segment.isBold
                    ? ("HiraginoSans-W6" as CFString)
                    : ("HiraginoSans-W3" as CFString)
                let font = CTFontCreateWithName(fontName, line.fontSize, nil)
                let attributes: [NSAttributedString.Key: Any] = [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): textColor
                ]
                attributed.append(NSAttributedString(string: segment.text, attributes: attributes))
            }

            let ctLine = CTLineCreateWithAttributedString(attributed)
            context.textPosition = CGPoint(x: 48.0, y: currentY)
            CTLineDraw(ctLine, context)
            currentY -= line.fontSize * 2.2
        }

        guard let cgImage = context.makeImage() else {
            throw VisionOCRError.invalidImage
        }
        return cgImage
    }

    /// CGImage を PNG バイナリデータへエンコードするヘルパー関数
    /// - Parameter image: エンコード対象の CGImage
    /// - Returns: PNG 形式の Data
    private func encodePNG(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw VisionOCRError.invalidImage
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw VisionOCRError.invalidImage
        }
        return data as Data
    }

    /// ライト背景（白背景＋黒文字）の合成画像で、recognizeText(in:) および recognizeText(from:) の両方からインライン太字・ブロック全体太字が正しく検出されることを検証する
    @Test("ライト背景合成画像でのインライン太字・ブロック太字検出（CGImage / Data 両経路）")
    func detectsBoldOnLightBackgroundViaBothAPIs() async throws {
        let image = try renderSyntheticImage(
            backgroundColor: CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
            textColor: CGColor(red: 0.10, green: 0.10, blue: 0.12, alpha: 1.0),
            lines: [
                RenderedLine(segments: [
                    StyledSegment(text: "通常テキストの説明文がここに入ります。", isBold: false)
                ], fontSize: 28),
                RenderedLine(segments: [
                    StyledSegment(text: "重要設定：", isBold: true),
                    StyledSegment(text: "オフライン環境で安定して動作します。", isBold: false)
                ], fontSize: 28),
                RenderedLine(segments: [
                    StyledSegment(text: "必須確認項目", isBold: true)
                ], fontSize: 28),
                RenderedLine(segments: [
                    StyledSegment(text: "補足事項は通常フォントのまま出力されます。", isBold: false)
                ], fontSize: 28)
            ]
        )

        let service = VisionOCRService()
        let analyzer = LayoutAnalyzer()

        // 1. recognizeText(in: CGImage) 経路
        let blocksFromImage = try await service.recognizeText(in: image)
        let docFromImage = analyzer.analyze(blocksFromImage)

        // 2. recognizeText(from: Data) 経路
        let pngData = try encodePNG(image)
        let blocksFromData = try await service.recognizeText(from: pngData)
        let docFromData = analyzer.analyze(blocksFromData)

        for doc in [docFromImage, docFromData] {
            // インライン太字ラベルおよびブロック全体太字が Markdown / HTML へ反映されていること
            #expect(doc.markdown.contains("**重要設定：**"))
            #expect(doc.markdown.contains("**必須確認項目**"))
            #expect(doc.html.contains("<strong>重要設定：</strong>"))
            #expect(doc.html.contains("<strong>必須確認項目</strong>"))

            // 通常行は誤って太字化されないこと
            #expect(!doc.markdown.contains("**通常テキスト"))
            #expect(!doc.markdown.contains("**補足事項"))

            // Plain Text には装飾記号が含まれないこと
            #expect(!doc.plainText.contains("**"))
            #expect(!doc.plainText.contains("<strong>"))
        }
    }

    /// ダーク背景（暗背景＋白文字）の合成画像で、極性が自動判別され太字のみが正しく検出されることを検証する
    @Test("ダーク背景合成画像での極性自動判別と太字検出")
    func detectsBoldOnDarkBackground() async throws {
        let image = try renderSyntheticImage(
            backgroundColor: CGColor(red: 0.14, green: 0.16, blue: 0.19, alpha: 1.0),
            textColor: CGColor(red: 0.92, green: 0.94, blue: 0.96, alpha: 1.0),
            lines: [
                RenderedLine(segments: [
                    StyledSegment(text: "通常ステータスの監視ログを表示しています。", isBold: false)
                ], fontSize: 32),
                RenderedLine(segments: [
                    StyledSegment(text: "注意内容：", isBold: true),
                    StyledSegment(text: "しきい値を超過した項目を確認してください。", isBold: false)
                ], fontSize: 32),
                RenderedLine(segments: [
                    StyledSegment(text: "必須確認項目", isBold: true)
                ], fontSize: 32),
                RenderedLine(segments: [
                    StyledSegment(text: "その他の項目は正常に稼働しています。", isBold: false)
                ], fontSize: 32)
            ]
        )

        let service = VisionOCRService()
        let analyzer = LayoutAnalyzer()
        let blocks = try await service.recognizeText(in: image)
        let doc = analyzer.analyze(blocks)

        #expect(doc.markdown.contains("**注意内容：**"))
        #expect(doc.markdown.contains("**必須確認項目**"))
        #expect(doc.html.contains("<strong>注意内容：</strong>"))
        #expect(doc.html.contains("<strong>必須確認項目</strong>"))
        #expect(!doc.markdown.contains("**通常ステータス"))
        #expect(!doc.markdown.contains("**その他の項目"))
        #expect(!doc.plainText.contains("**"))
    }

    /// すべて同一ウェイト（通常フォントのみ）の合成画像において、ライト・ダーク両背景で誤検出が発生しないことを検証する
    @Test("均一ウェイト合成画像（ライト／ダーク背景）での誤検出防止")
    func preventsFalsePositivesOnUniformWeightImages() async throws {
        let uniformLines = [
            RenderedLine(segments: [
                StyledSegment(text: "電子署名と事前検証に関する通常説明テキストです。", isBold: false)
            ], fontSize: 26),
            RenderedLine(segments: [
                StyledSegment(text: "推奨基準：120件以上の導入実績と安定稼働を確認します。", isBold: false)
            ], fontSize: 26),
            RenderedLine(segments: [
                StyledSegment(text: "Apple Silicon / Intel 両対応パッケージを公開済み。", isBold: false)
            ], fontSize: 26)
        ]

        let lightImage = try renderSyntheticImage(
            backgroundColor: CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
            textColor: CGColor(red: 0.12, green: 0.12, blue: 0.12, alpha: 1.0),
            lines: uniformLines
        )
        let darkImage = try renderSyntheticImage(
            backgroundColor: CGColor(red: 0.14, green: 0.16, blue: 0.19, alpha: 1.0),
            textColor: CGColor(red: 0.90, green: 0.92, blue: 0.95, alpha: 1.0),
            lines: uniformLines
        )

        let service = VisionOCRService()
        let analyzer = LayoutAnalyzer()

        for image in [lightImage, darkImage] {
            let blocks = try await service.recognizeText(in: image)
            #expect(!blocks.isEmpty)
            // すべてのブロックで太字誤検出が 0 件であること
            #expect(blocks.allSatisfy { $0.boldRanges.isEmpty })

            let doc = analyzer.analyze(blocks)
            #expect(!doc.markdown.contains("**"))
            #expect(!doc.html.contains("<strong>"))
        }
    }
}
