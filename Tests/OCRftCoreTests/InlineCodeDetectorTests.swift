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
        width: Int = 1360,
        height: Int = 440,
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
        // OS バージョン差によるサブピクセルスムージングの輪郭差を抑えるため無効化する
        context.setAllowsFontSmoothing(false)
        context.setShouldSmoothFonts(false)

        var currentY = CGFloat(height) - 82.0
        for line in lines {
            var cursorX: CGFloat = 48.0
            let regularFont = CTFontCreateWithName("HiraginoSans-W3" as CFString, line.fontSize, nil)
            let boldFont = CTFontCreateWithName("HiraginoSans-W6" as CFString, line.fontSize, nil)
            let codeFont = CTFontCreateWithName("Menlo-Regular" as CFString, line.fontSize * 0.90, nil)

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
                    StyledSegment(text: "app_config_mode", style: .inlineCode),
                    StyledSegment(text: "（", style: .regular),
                    StyledSegment(text: "readonly", style: .inlineCode),
                    StyledSegment(text: "）の設定を変更する", style: .regular)
                ], fontSize: 32),
                RenderedLine(segments: [
                    StyledSegment(text: "• ", style: .regular),
                    StyledSegment(text: "ParserService", style: .inlineCode),
                    StyledSegment(text: " / ", style: .regular),
                    StyledSegment(text: "LayoutEngine", style: .inlineCode),
                    StyledSegment(text: " の共通処理を改善する", style: .regular)
                ], fontSize: 32),
                RenderedLine(segments: [
                    StyledSegment(text: "• 通常の箇条書きテキストは装飾せずに出力する", style: .regular)
                ], fontSize: 32)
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
            // OS バージョンによる大文字小文字の OCR 揺れに影響されず、インラインコード範囲と括弧非巻き込みを検証する
            let lowerMD = doc.markdown.lowercased()
            let lowerHTML = doc.html.lowercased()

            #expect(lowerMD.contains("`app_config_mode`"))
            #expect(lowerMD.contains("（`readonly`）"))
            #expect(lowerMD.contains("`parserservice`") && lowerMD.contains("`layoutengine`"))
            #expect(!doc.markdown.contains("**"))

            #expect(lowerHTML.contains("<code>app_config_mode</code>"))
            #expect(lowerHTML.contains("（<code>readonly</code>）"))
            #expect(lowerHTML.contains("<code>parserservice</code>") && lowerHTML.contains("<code>layoutengine</code>"))
            #expect(!doc.html.contains("<strong>"))

            #expect(!doc.plainText.contains("`"))
            #expect(!doc.plainText.contains("<code>"))
        }
    }

    /// ダーク背景（暗背景＋明るいグレーチップ＋明文字）の合成画像で、極性自動判別によりインラインコードが検出され太字誤検出が起きないことを検証する
    @Test("ダーク背景合成画像での極性自動判別インラインコード検出と太字誤検出防止")
    func detectsInlineCodeOnDarkBackgroundWithoutFalseBold() async throws {
        let image = try renderSyntheticImage(
            width: 1440,
            height: 380,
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
                ], fontSize: 28),
                RenderedLine(segments: [
                    StyledSegment(text: "• 通常テキストはそのまま出力される", style: .regular)
                ], fontSize: 28)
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
                ], fontSize: 32),
                RenderedLine(segments: [
                    StyledSegment(text: "重要設定：", style: .bold),
                    StyledSegment(text: "既定の識別子は ", style: .regular),
                    StyledSegment(text: "max_retry_count", style: .inlineCode),
                    StyledSegment(text: " を参照します。", style: .regular)
                ], fontSize: 32)
            ]
        )

        let service = VisionOCRService(recognitionLanguages: ["ja-JP", "en-US"])
        let blocks = try await service.recognizeText(in: image)
        let doc = LayoutAnalyzer().analyze(blocks)

        #expect(doc.markdown.contains("**重要設定：**"))
        #expect(doc.markdown.lowercased().contains("`max_retry_count`"))
        #expect(!doc.markdown.lowercased().contains("**`max_retry_count`**"))
        #expect(doc.html.contains("<strong>重要設定：</strong>"))
        #expect(doc.html.lowercased().contains("<code>max_retry_count</code>"))
    }

    /// Vision の文字ボックスがチップ境界でずれた場合でも、外側の閉じ括弧巻き込みおよびチップ先頭文字脱落が起きないことを決定的に検証する
    @Test("境界ボックスずれ時の括弧巻き込み防止とチップ先頭文字の救済（Vision 非依存）")
    func preventsBracketCaptureAndLeadingCharDropOnShiftedCharBoxes() throws {
        // 白背景の中央に薄グレーチップを描画し、左外側に前文字インク、チップ内に "APP"、右外側に閉じ括弧インクを配置する
        let width = 400
        let height = 100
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

        context.setFillColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // チップ領域: X = 120..<260, Y(左下原点) = 32..<68（上下に白背景マージンが十分ある高さ 36px）
        context.setFillColor(CGColor(red: 238.0 / 255.0, green: 240.0 / 255.0, blue: 242.0 / 255.0, alpha: 1.0))
        context.fill(CGRect(x: 120, y: 32, width: 140, height: 36))

        // 各文字のインクを細いストロークとして配置する（垂直スリットにチップ背景画素が残る実グリフ相当）
        context.setFillColor(CGColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1.0))
        // 前文字 "変" (X: 80..<96)
        context.fill(CGRect(x: 80, y: 46, width: 16, height: 6))
        // チップ内 "A" (X: 130..<146), "P" (X: 162..<178), "P" (X: 194..<210)
        context.fill(CGRect(x: 130, y: 46, width: 16, height: 6))
        context.fill(CGRect(x: 162, y: 46, width: 16, height: 6))
        context.fill(CGRect(x: 194, y: 46, width: 16, height: 6))
        // チップ右外側の閉じ括弧 "）" (X: 256..<266 — チップ右端にわずかに重なる境界位置)
        context.fill(CGRect(x: 256, y: 46, width: 10, height: 6))

        guard let cgImage = context.makeImage() else {
            throw VisionOCRError.invalidImage
        }

        /// ピクセル X 範囲を Vision 正規化矩形（左下原点）へ変換するローカルヘルパー
        func makeVisionBox(minX: CGFloat, maxX: CGFloat) -> CGRect {
            CGRect(
                x: minX / CGFloat(width),
                y: 0.34,
                width: (maxX - minX) / CGFloat(width),
                height: 0.32
            )
        }

        // テキスト "変 APP）" の各文字ボックス。
        // "A" の左端を前文字 "変" の右端(90)へ意図的にかぶせ、"）" の左端をチップ右端(252)へかぶせる
        let block = InlineCodeDetector.BlockInput(
            text: "変 APP）",
            observationBoundingBox: makeVisionBox(minX: 76, maxX: 272),
            characterBoundingBoxes: [
                makeVisionBox(minX: 80, maxX: 98),   // 変
                nil,                                  // 空白
                makeVisionBox(minX: 90, maxX: 152),  // A（左端が前文字インクへかぶる）
                makeVisionBox(minX: 158, maxX: 180), // P
                makeVisionBox(minX: 190, maxX: 214), // P
                makeVisionBox(minX: 252, maxX: 270)  // ）（チップ右端へわずかにかぶる）
            ]
        )

        let detector = InlineCodeDetector()
        let detected = detector.detectInlineCodeRanges(in: cgImage, blocks: [block])
        // "APP"（インデックス 2..<5）のみが抽出され、"A" の脱落も "）" の巻き込みも起きないこと
        #expect(detected == [[2..<5]])
    }

    /// ダーク背景で隣接インラインコードの背景チップ領域が通常文字のバウンディングボックスへ食い込んだ場合でも、チップ領域除外により太字誤検出が起きないことを決定的に検証する
    @Test("ダーク背景で隣接チップが文字枠に食い込む場合の太字誤検出防止（Vision 非依存）")
    func preventsFalseBoldWhenAdjacentDarkChipOverlapsCharacterBox() throws {
        // ダーク背景上に通常文字の行と、右側に明るいグレーチップが隣接する1文字（"と"）を描画する
        let width = 600
        let height = 220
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

        context.setFillColor(CGColor(red: 22.0 / 255.0, green: 25.0 / 255.0, blue: 30.0 / 255.0, alpha: 1.0))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        context.setAllowsFontSmoothing(false)
        context.setShouldSmoothFonts(false)

        let font = CTFontCreateWithName("HiraginoSans-W3" as CFString, 28.0, nil)
        let textColor = CGColor(red: 240.0 / 255.0, green: 243.0 / 255.0, blue: 248.0 / 255.0, alpha: 1.0)
        let chipColor = CGColor(red: 58.0 / 255.0, green: 64.0 / 255.0, blue: 74.0 / 255.0, alpha: 1.0)

        // 上段（ベースライン用の通常テキスト行）: Y(左下原点) = 140
        let baselineAttr = NSAttributedString(
            string: "通常テキストはそのまま出力される",
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): textColor
            ]
        )
        let baselineLine = CTLineCreateWithAttributedString(baselineAttr)
        context.textPosition = CGPoint(x: 40, y: 140)
        CTLineDraw(baselineLine, context)

        // 下段: X=40 に "と" を描画し、直後の X=80..<240 にダークモード用インラインコードチップを配置する
        let charAttr = NSAttributedString(
            string: "と",
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): textColor
            ]
        )
        let charLine = CTLineCreateWithAttributedString(charAttr)
        context.textPosition = CGPoint(x: 40, y: 54)
        CTLineDraw(charLine, context)

        context.setFillColor(chipColor)
        context.fill(CGRect(x: 80, y: 44, width: 160, height: 42))

        guard let cgImage = context.makeImage() else {
            throw VisionOCRError.invalidImage
        }

        func makeBox(minX: CGFloat, maxX: CGFloat, minY: CGFloat, maxY: CGFloat) -> CGRect {
            CGRect(
                x: minX / CGFloat(width),
                y: minY / CGFloat(height),
                width: (maxX - minX) / CGFloat(width),
                height: (maxY - minY) / CGFloat(height)
            )
        }

        // 上段の各文字ボックス（X=40 から 28px 刻み）
        let baselineText = "通常テキストはそのまま出力される"
        let baselineCharBoxes: [CGRect?] = (0..<baselineText.count).map { idx in
            let x0 = CGFloat(40 + idx * 28)
            return makeBox(minX: x0, maxX: x0 + 28, minY: 132, maxY: 172)
        }
        let baselineBlock = BoldTextDetector.BlockInput(
            text: baselineText,
            observationBoundingBox: makeBox(minX: 40, maxX: 40 + CGFloat(baselineText.count * 28), minY: 132, maxY: 172),
            characterBoundingBoxes: baselineCharBoxes
        )

        // 下段の "と" の文字ボックスを意図的に右隣のチップ領域 (X=80..<108) まで大きく食い込ませる
        let targetBlock = BoldTextDetector.BlockInput(
            text: "とA",
            observationBoundingBox: makeBox(minX: 38, maxX: 240, minY: 44, maxY: 86),
            characterBoundingBoxes: [
                makeBox(minX: 38, maxX: 108, minY: 44, maxY: 86),  // "と"（右端がチップへ 28px 食い込む）
                makeBox(minX: 90, maxX: 120, minY: 44, maxY: 86)   // "A"（チップ内・除外対象）
            ]
        )

        let boldDetector = BoldTextDetector()
        // チップ領域を除外しない場合は食い込んだチップ背景の影響で "と" が誤って太字判定されること
        let detectedWithoutChipExclusion = boldDetector.detectBoldRanges(
            in: cgImage,
            blocks: [baselineBlock, targetBlock],
            excludedRanges: [[], [1..<2]],
            excludedPixelXRuns: []
        )
        #expect(detectedWithoutChipExclusion == [[], [0..<1]])

        let detectedWithChipExclusion = boldDetector.detectBoldRanges(
            in: cgImage,
            blocks: [baselineBlock, targetBlock],
            excludedRanges: [[], [1..<2]],
            excludedPixelXRuns: [[], [80..<240]]
        )

        // チップの水平ピクセル区間 (80..<240) を除外することで、"と" が太字誤検出されないこと
        #expect(detectedWithChipExclusion == [[], []])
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
