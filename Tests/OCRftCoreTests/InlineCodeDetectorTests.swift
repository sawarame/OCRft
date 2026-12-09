import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import OCRftCore

/// 合成 CGImage を用いてオフラインの背景色付きインラインコード検出（ライト／ダーク背景・太字共存・表背景誤検出防止）を検証するテストスイート
@Suite("InlineCodeDetector 合成画像オフラインインラインコード判定検証")
struct InlineCodeDetectorTests {
    /// 合成画像に描画する 1 テキスト断片のスタイルを表す列挙型
    private enum SegmentStyle {
        /// 通常フォント
        case regular
        /// 太字フォント
        case bold
        /// 背景チップ付きインラインコード
        case inlineCode
    }

    /// 合成画像に描画する 1 テキスト断片を表す内部構造体
    private struct StyledSegment {
        /// 描画する文字列
        let text: String
        /// 適用するスタイル
        let style: SegmentStyle
    }

    /// 合成画像に描画する 1 行分のテキスト仕様を表す内部構造体
    private struct RenderedLine {
        /// 行を構成するスタイル付きテキスト断片配列
        let segments: [StyledSegment]
        /// 本文フォントサイズ（ポイント）
        let fontSize: CGFloat
    }

    /// 指定された背景色・チップ色・文字色・行仕様で合成 CGImage を描画して返すヘルパー関数
    /// - Parameter width: 画像のピクセル幅
    /// - Parameter height: 画像のピクセル高さ
    /// - Parameter backgroundColor: ドキュメント背景色（CGColor）
    /// - Parameter chipColor: インラインコードの背景チップ色（CGColor）
    /// - Parameter textColor: 文字色（CGColor）
    /// - Parameter lines: 上から順に描画する行仕様配列
    /// - Returns: 生成された CGImage
    private func renderSyntheticImage(
        width: Int = 1160,
        height: Int = 380,
        backgroundColor: CGColor,
        chipColor: CGColor,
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
        context.setAllowsFontSmoothing(true)
        context.setShouldSmoothFonts(true)

        var currentY = CGFloat(height) - 72.0
        for line in lines {
            var cursorX: CGFloat = 48.0
            let regularFont = CTFontCreateWithName("HiraginoSans-W3" as CFString, line.fontSize, nil)
            let boldFont = CTFontCreateWithName("HiraginoSans-W6" as CFString, line.fontSize, nil)
            let codeFont = CTFontCreateWithName("Menlo-Regular" as CFString, line.fontSize * 0.88, nil)

            for segment in line.segments {
                switch segment.style {
                case .regular, .bold:
                    let font = segment.style == .bold ? boldFont : regularFont
                    let attributed = NSAttributedString(
                        string: segment.text,
                        attributes: [
                            NSAttributedString.Key(kCTFontAttributeName as String): font,
                            NSAttributedString.Key(kCTForegroundColorAttributeName as String): textColor
                        ]
                    )
                    let ctLine = CTLineCreateWithAttributedString(attributed)
                    context.textPosition = CGPoint(x: cursorX, y: currentY)
                    CTLineDraw(ctLine, context)
                    cursorX += CGFloat(CTLineGetTypographicBounds(ctLine, nil, nil, nil))

                case .inlineCode:
                    let attributed = NSAttributedString(
                        string: segment.text,
                        attributes: [
                            NSAttributedString.Key(kCTFontAttributeName as String): codeFont,
                            NSAttributedString.Key(kCTForegroundColorAttributeName as String): textColor
                        ]
                    )
                    let ctLine = CTLineCreateWithAttributedString(attributed)
                    var ascent: CGFloat = 0
                    var descent: CGFloat = 0
                    let textWidth = CGFloat(CTLineGetTypographicBounds(ctLine, &ascent, &descent, nil))
                    let padX: CGFloat = 8.0
                    let padY: CGFloat = 5.0
                    let chipRect = CGRect(
                        x: cursorX + 2.0,
                        y: currentY - descent - padY,
                        width: textWidth + padX * 2.0,
                        height: ascent + descent + padY * 2.0
                    )
                    let chipPath = CGPath(roundedRect: chipRect, cornerWidth: 6.0, cornerHeight: 6.0, transform: nil)
                    context.saveGState()
                    context.setFillColor(chipColor)
                    context.addPath(chipPath)
                    context.fillPath()
                    context.restoreGState()

                    context.textPosition = CGPoint(x: chipRect.minX + padX, y: currentY)
                    CTLineDraw(ctLine, context)
                    cursorX = chipRect.maxX + 2.0
                }
            }
            currentY -= line.fontSize * 2.4
        }

        guard let cgImage = context.makeImage() else {
            throw VisionOCRError.invalidImage
        }
        return cgImage
    }

    /// 全面塗りつぶしセルを持つ合成テーブル画像を生成するヘルパー関数
    /// - Returns: 生成された CGImage
    private func renderFilledTableImage() throws -> CGImage {
        let width = 900
        let height = 280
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

        // 外側背景は白、テーブル行全体は薄グレー（ヘッダー行・ゼブラ行を再現）
        context.setFillColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let rowFill = CGColor(red: 240.0 / 255.0, green: 241.0 / 255.0, blue: 242.0 / 255.0, alpha: 1.0)
        context.setFillColor(rowFill)
        context.fill(CGRect(x: 30, y: 170, width: 840, height: 70))
        context.fill(CGRect(x: 30, y: 30, width: 840, height: 70))

        let textColor = CGColor(red: 0.12, green: 0.14, blue: 0.16, alpha: 1.0)
        let font = CTFontCreateWithName("HiraginoSans-W3" as CFString, 24.0, nil)
        let rows: [(y: CGFloat, cols: [(x: CGFloat, text: String)])] = [
            (196, [(60, "項目"), (420, "説明")]),
            (126, [(60, "通常行"), (420, "白背景の説明文です")]),
            (56, [(60, "交互行"), (420, "薄グレー行の説明文です")])
        ]
        for row in rows {
            for col in row.cols {
                let attributed = NSAttributedString(
                    string: col.text,
                    attributes: [
                        NSAttributedString.Key(kCTFontAttributeName as String): font,
                        NSAttributedString.Key(kCTForegroundColorAttributeName as String): textColor
                    ]
                )
                let ctLine = CTLineCreateWithAttributedString(attributed)
                context.textPosition = CGPoint(x: col.x, y: row.y)
                CTLineDraw(ctLine, context)
            }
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

    /// ライト背景（白背景＋薄グレーチップ）の合成画像で、CGImage / Data 両経路からインラインコードが正しく検出され太字誤検出が起きないことを検証する
    @Test("ライト背景合成画像でのインラインコード検出と太字誤検出防止（CGImage / Data 両経路）")
    func detectsInlineCodeOnLightBackgroundWithoutFalseBold() async throws {
        let image = try renderSyntheticImage(
            backgroundColor: CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
            chipColor: CGColor(red: 240.0 / 255.0, green: 241.0 / 255.0, blue: 242.0 / 255.0, alpha: 1.0),
            textColor: CGColor(red: 31.0 / 255.0, green: 35.0 / 255.0, blue: 40.0 / 255.0, alpha: 1.0),
            lines: [
                RenderedLine(segments: [
                    StyledSegment(text: "• ", style: .regular),
                    StyledSegment(text: "ConfigStore.defaultProfile", style: .inlineCode),
                    StyledSegment(text: "（", style: .regular),
                    StyledSegment(text: "readOnly", style: .inlineCode),
                    StyledSegment(text: "）の設定を変更する", style: .regular)
                ], fontSize: 26),
                RenderedLine(segments: [
                    StyledSegment(text: "• ", style: .regular),
                    StyledSegment(text: "ParserService", style: .inlineCode),
                    StyledSegment(text: " / ", style: .regular),
                    StyledSegment(text: "LayoutEngine", style: .inlineCode),
                    StyledSegment(text: " の共通処理を改善する", style: .regular)
                ], fontSize: 26),
                RenderedLine(segments: [
                    StyledSegment(text: "• 通常の箇条書きテキストは装飾せずに出力する", style: .regular)
                ], fontSize: 26)
            ]
        )

        let service = VisionOCRService(recognitionLanguages: ["ja-JP", "en-US"])
        let analyzer = LayoutAnalyzer()

        let blocksFromImage = try await service.recognizeText(in: image)
        let docFromImage = analyzer.analyze(blocksFromImage)

        let pngData = try encodePNG(image)
        let blocksFromData = try await service.recognizeText(from: pngData)
        let docFromData = analyzer.analyze(blocksFromData)

        for doc in [docFromImage, docFromData] {
            #expect(doc.markdown.contains("`ConfigStore.defaultProfile`"))
            #expect(doc.markdown.contains("（`readOnly`）"))
            #expect(doc.markdown.contains("`ParserService` / `LayoutEngine`"))
            #expect(!doc.markdown.contains("**"))

            #expect(doc.html.contains("<code>ConfigStore.defaultProfile</code>"))
            #expect(doc.html.contains("（<code>readOnly</code>）"))
            #expect(doc.html.contains("<code>ParserService</code> / <code>LayoutEngine</code>"))
            #expect(!doc.html.contains("<strong>"))

            #expect(!doc.plainText.contains("`"))
            #expect(!doc.plainText.contains("<code>"))
        }
    }

    /// ダーク背景（暗背景＋明るいグレーチップ＋明文字）の合成画像で、極性自動判別によりインラインコードが検出され太字誤検出が起きないことを検証する
    @Test("ダーク背景合成画像での極性自動判別インラインコード検出と太字誤検出防止")
    func detectsInlineCodeOnDarkBackgroundWithoutFalseBold() async throws {
        let image = try renderSyntheticImage(
            backgroundColor: CGColor(red: 22.0 / 255.0, green: 25.0 / 255.0, blue: 30.0 / 255.0, alpha: 1.0),
            chipColor: CGColor(red: 52.0 / 255.0, green: 57.0 / 255.0, blue: 66.0 / 255.0, alpha: 1.0),
            textColor: CGColor(red: 240.0 / 255.0, green: 243.0 / 255.0, blue: 248.0 / 255.0, alpha: 1.0),
            lines: [
                RenderedLine(segments: [
                    StyledSegment(text: "• 環境変数 ", style: .regular),
                    StyledSegment(text: "APP_LOG_LEVEL", style: .inlineCode),
                    StyledSegment(text: " と ", style: .regular),
                    StyledSegment(text: "APP_CACHE_DIR", style: .inlineCode),
                    StyledSegment(text: " を確認する", style: .regular)
                ], fontSize: 26),
                RenderedLine(segments: [
                    StyledSegment(text: "• 通常テキストはそのまま出力される", style: .regular)
                ], fontSize: 26)
            ]
        )

        let service = VisionOCRService(recognitionLanguages: ["ja-JP", "en-US"])
        let blocks = try await service.recognizeText(in: image)
        let doc = LayoutAnalyzer().analyze(blocks)

        #expect(doc.markdown.contains("`APP_LOG_LEVEL`"))
        #expect(doc.markdown.contains("`APP_CACHE_DIR`"))
        #expect(!doc.markdown.contains("**"))
        #expect(doc.html.contains("<code>APP_LOG_LEVEL</code>"))
        #expect(doc.html.contains("<code>APP_CACHE_DIR</code>"))
        #expect(!doc.html.contains("<strong>"))
    }

    /// 同一行に太字ラベルと背景色付きインラインコードが混在する場合に、太字とインラインコードが互いに干渉せず正しく共存出力されることを検証する
    @Test("同一行での太字とインラインコードの正確な共存検出")
    func detectsBoldAndInlineCodeCoexistingOnSameLine() async throws {
        let image = try renderSyntheticImage(
            backgroundColor: CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
            chipColor: CGColor(red: 240.0 / 255.0, green: 241.0 / 255.0, blue: 242.0 / 255.0, alpha: 1.0),
            textColor: CGColor(red: 28.0 / 255.0, green: 30.0 / 255.0, blue: 34.0 / 255.0, alpha: 1.0),
            lines: [
                RenderedLine(segments: [
                    StyledSegment(text: "通常の本文テキストがここに入ります。標準の太さで描画されます。", style: .regular)
                ], fontSize: 28),
                RenderedLine(segments: [
                    StyledSegment(text: "重要設定：", style: .bold),
                    StyledSegment(text: "既定の識別子は ", style: .regular),
                    StyledSegment(text: "maxRetryCount", style: .inlineCode),
                    StyledSegment(text: " を参照します。", style: .regular)
                ], fontSize: 28)
            ]
        )

        let service = VisionOCRService(recognitionLanguages: ["ja-JP", "en-US"])
        let blocks = try await service.recognizeText(in: image)
        let doc = LayoutAnalyzer().analyze(blocks)

        #expect(doc.markdown.contains("**重要設定：**"))
        #expect(doc.markdown.contains("`maxRetryCount`"))
        #expect(!doc.markdown.contains("**`maxRetryCount`**"))
        #expect(doc.html.contains("<strong>重要設定：</strong>"))
        #expect(doc.html.contains("<code>maxRetryCount</code>"))
    }

    /// テーブルのヘッダー行やゼブラ行全体が薄グレーで塗りつぶされている場合に、インラインコードとして誤検出されないことを検証する
    @Test("テーブル行全体塗りつぶし背景でのインラインコード誤検出防止")
    func doesNotMisdetectTableRowFillAsInlineCode() async throws {
        let image = try renderFilledTableImage()
        let service = VisionOCRService(recognitionLanguages: ["ja-JP", "en-US"])
        let blocks = try await service.recognizeText(in: image)
        let doc = LayoutAnalyzer().analyze(blocks)

        #expect(!blocks.isEmpty)
        for block in blocks {
            #expect(block.inlineCodeRanges.isEmpty)
        }
        #expect(!doc.markdown.contains("`"))
        #expect(!doc.html.contains("<code>"))
    }
}
