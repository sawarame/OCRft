import CoreGraphics
import Foundation
import ImageIO
import Vision

/// Vision OCR 処理で発生するエラーを表す列挙型
public enum VisionOCRError: Error, LocalizedError, Sendable, Equatable {
    /// 画像データのデコードに失敗した場合のエラー
    case invalidImage
    /// Vision テキスト認識リクエストの実行に失敗した場合のエラー
    case recognitionFailed(String)

    /// ユーザー向けの日本語エラーメッセージ
    /// - Returns: ローカライズされたエラー説明文
    public var errorDescription: String? {
        switch self {
        case .invalidImage:
            return "画像を読み込めませんでした。対応形式（PNG / JPEG / TIFF / WebP 等）の画像を指定してください。"
        case .recognitionFailed(let reason):
            return "文字認識に失敗しました: \(reason)"
        }
    }
}

/// Apple 純正 Vision フレームワークを用いてオフライン文字認識を行うサービス
public struct VisionOCRService: Sendable {
    /// アプリが対応する全 5 ロケール向けの標準認識言語コード一覧
    public static let allSupportedRecognitionLanguages: [String] = [
        "ja-JP",
        "en-US",
        "zh-Hans",
        "zh-Hant",
        "ko-KR"
    ]

    /// 認識対象言語の優先リスト
    public let recognitionLanguages: [String]
    /// 言語補正を有効にするかどうか
    public let usesLanguageCorrection: Bool

    /// VisionOCRService を初期化する
    /// - Parameter recognitionLanguages: 認識言語コード配列（デフォルトは日本語・英語）
    /// - Parameter usesLanguageCorrection: 言語補正の有効/無効（デフォルトは true）
    /// - Returns: 初期化された VisionOCRService インスタンス
    public init(
        recognitionLanguages: [String] = ["ja-JP", "en-US"],
        usesLanguageCorrection: Bool = true
    ) {
        self.recognitionLanguages = recognitionLanguages
        self.usesLanguageCorrection = usesLanguageCorrection
    }

    /// 呼び出し時に指定された上書き認識言語リストを考慮し、実際に使用する認識言語配列を返す
    /// - Parameter overrideLanguages: 呼び出しごとの認識言語リスト（nil または空配列の場合は既定値を使用）
    /// - Returns: Vision リクエストへ渡す認識言語コード配列
    public func effectiveRecognitionLanguages(override overrideLanguages: [String]?) -> [String] {
        if let overrideLanguages, !overrideLanguages.isEmpty {
            return overrideLanguages
        }
        return recognitionLanguages
    }

    /// Vision 座標系（左下原点・正規化 0.0〜1.0）の矩形を左上原点（正規化 0.0〜1.0）へ変換する
    /// - Parameter visionRect: VNRecognizeTextObservation が返す左下原点の正規化 CGRect
    /// - Returns: 左上原点に変換・クランプされた正規化 CGRect
    public static func convertVisionBoundingBoxToTopLeft(_ visionRect: CGRect) -> CGRect {
        let clampedX = min(max(visionRect.origin.x, 0.0), 1.0)
        let rawTopY = 1.0 - visionRect.origin.y - visionRect.size.height
        let clampedY = min(max(rawTopY, 0.0), 1.0)
        let clampedWidth = min(max(visionRect.size.width, 0.0), 1.0 - clampedX)
        let clampedHeight = min(max(visionRect.size.height, 0.0), 1.0 - clampedY)
        return CGRect(x: clampedX, y: clampedY, width: clampedWidth, height: clampedHeight)
    }

    /// 画像バイナリデータから文字認識を実行し、左上原点正規化済みのブロック配列を返す
    /// - Parameter imageData: PNG / JPEG / TIFF / WebP 等の画像バイナリデータ
    /// - Parameter overrideLanguages: 今回の認識で使用する優先言語リスト（省略時はインスタンス既定値を使用）
    /// - Returns: 認識された RecognizedBlock の配列
    public func recognizeText(
        from imageData: Data,
        recognitionLanguages overrideLanguages: [String]? = nil
    ) async throws -> [RecognizedBlock] {
        // 画像として妥当かを ImageIO で事前検証し、EXIF オリエンテーション反映済みの CGImage を生成する
        guard let cgImage = Self.decodeOrientedCGImage(from: imageData) else {
            throw VisionOCRError.invalidImage
        }

        let languages = effectiveRecognitionLanguages(override: overrideLanguages)
        let correction = usesLanguageCorrection
        let sendableImage = UncheckedSendableImage(image: cgImage)

        return try await Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try Self.performRecognition(
                on: sendableImage.image,
                recognitionLanguages: languages,
                usesLanguageCorrection: correction
            )
        }.value
    }

    /// CGImage から文字認識を実行し、左上原点正規化済みのブロック配列を返す
    /// - Parameter cgImage: 認識対象の CGImage
    /// - Parameter overrideLanguages: 今回の認識で使用する優先言語リスト（省略時はインスタンス既定値を使用）
    /// - Returns: 認識された RecognizedBlock の配列
    public func recognizeText(
        in cgImage: CGImage,
        recognitionLanguages overrideLanguages: [String]? = nil
    ) async throws -> [RecognizedBlock] {
        let languages = effectiveRecognitionLanguages(override: overrideLanguages)
        let correction = usesLanguageCorrection
        let sendableImage = UncheckedSendableImage(image: cgImage)

        return try await Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try Self.performRecognition(
                on: sendableImage.image,
                recognitionLanguages: languages,
                usesLanguageCorrection: correction
            )
        }.value
    }

    /// 正立済み CGImage に対して VNRecognizeTextRequest とオフライン太字判定を同期実行する内部ヘルパー
    /// - Parameter cgImage: 認識およびピクセル解析対象の正立済み CGImage
    /// - Parameter recognitionLanguages: 認識言語コード配列
    /// - Parameter usesLanguageCorrection: 言語補正の有効/無効
    /// - Returns: 太字スパン情報を含む RecognizedBlock の配列
    private static func performRecognition(
        on cgImage: CGImage,
        recognitionLanguages: [String],
        usesLanguageCorrection: Bool
    ) throws -> [RecognizedBlock] {
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = recognitionLanguages
        request.usesLanguageCorrection = usesLanguageCorrection

        do {
            try handler.perform([request])
        } catch {
            throw VisionOCRError.recognitionFailed(error.localizedDescription)
        }

        guard let observations = request.results else {
            return []
        }

        // 有効な観測結果のみを抽出する
        var validEntries: [(candidate: VNRecognizedText, observationBox: CGRect, trimmedText: String)] = []
        validEntries.reserveCapacity(observations.count)

        for observation in observations {
            guard let topCandidate = observation.topCandidates(1).first else {
                continue
            }
            let trimmed = topCandidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                continue
            }
            validEntries.append((
                candidate: topCandidate,
                observationBox: observation.boundingBox,
                trimmedText: trimmed
            ))
        }

        guard !validEntries.isEmpty else {
            return []
        }

        // 入力画像のピクセル特徴から各ブロックの太字範囲をオフライン判定する
        let boldDetector = BoldTextDetector()
        let detectedBoldRanges = boldDetector.detectBoldRanges(
            in: cgImage,
            observations: validEntries
        )

        return validEntries.enumerated().map { index, entry in
            let normalizedBox = convertVisionBoundingBoxToTopLeft(entry.observationBox)
            let boldRanges = index < detectedBoldRanges.count ? detectedBoldRanges[index] : []
            return RecognizedBlock(
                text: entry.trimmedText,
                boundingBox: normalizedBox,
                estimatedFontHeight: normalizedBox.height,
                confidence: entry.candidate.confidence,
                boldRanges: boldRanges
            )
        }
    }

    /// 画像バイナリデータから EXIF オリエンテーションを適用した正立 CGImage をデコードする
    /// - Parameter imageData: PNG / JPEG / TIFF / WebP 等の画像バイナリデータ
    /// - Returns: デコードおよび正立化に成功した CGImage（不正データの場合は nil）
    private static func decodeOrientedCGImage(from imageData: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let baseImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }

        // EXIF オリエンテーションが未指定または通常（.up）であればコピーせずそのまま返す
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let rawOrientation = (properties?[kCGImagePropertyOrientation] as? UInt32) ?? 1
        guard let orientation = CGImagePropertyOrientation(rawValue: rawOrientation),
              orientation != .up else {
            return baseImage
        }

        return applyOrientation(orientation, to: baseImage) ?? baseImage
    }

    /// CGImage に EXIF オリエンテーション変換を適用して正立画像を生成する
    /// - Parameter orientation: 適用する CGImagePropertyOrientation
    /// - Parameter image: 変換元の CGImage
    /// - Returns: 正立化された CGImage（コンテキスト生成失敗時は nil）
    private static func applyOrientation(
        _ orientation: CGImagePropertyOrientation,
        to image: CGImage
    ) -> CGImage? {
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        let swapsDimensions = orientation == .left || orientation == .leftMirrored
            || orientation == .right || orientation == .rightMirrored
        let targetWidth = Int(swapsDimensions ? height : width)
        let targetHeight = Int(swapsDimensions ? width : height)
        guard targetWidth > 0, targetHeight > 0 else { return nil }

        let colorSpace = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: targetWidth,
            height: targetHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        var transform = CGAffineTransform.identity
        switch orientation {
        case .up:
            break
        case .upMirrored:
            transform = transform.translatedBy(x: width, y: 0).scaledBy(x: -1, y: 1)
        case .down:
            transform = transform.translatedBy(x: width, y: height).rotated(by: .pi)
        case .downMirrored:
            transform = transform.translatedBy(x: 0, y: height).scaledBy(x: 1, y: -1)
        case .leftMirrored:
            transform = transform.translatedBy(x: height, y: width).scaledBy(x: -1, y: 1).rotated(by: -.pi / 2)
        case .left:
            transform = transform.translatedBy(x: 0, y: width).rotated(by: -.pi / 2)
        case .rightMirrored:
            transform = transform.scaledBy(x: -1, y: 1).rotated(by: .pi / 2)
        case .right:
            transform = transform.translatedBy(x: height, y: 0).rotated(by: .pi / 2)
        }

        context.concatenate(transform)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}

/// Swift 6 の Sendable 制約下で不変オブジェクトである CGImage を安全に受け渡す内部ラッパー
private struct UncheckedSendableImage: @unchecked Sendable {
    /// ラップ対象の CGImage
    let image: CGImage
}
