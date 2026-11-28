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
        // 画像として妥当かを ImageIO で事前検証する
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              CGImageSourceGetCount(source) > 0 else {
            throw VisionOCRError.invalidImage
        }

        let languages = effectiveRecognitionLanguages(override: overrideLanguages)
        let correction = usesLanguageCorrection

        return try await Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let handler = VNImageRequestHandler(data: imageData, options: [:])
            return try Self.performRecognition(
                with: handler,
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
            let handler = VNImageRequestHandler(cgImage: sendableImage.image, options: [:])
            return try Self.performRecognition(
                with: handler,
                recognitionLanguages: languages,
                usesLanguageCorrection: correction
            )
        }.value
    }

    /// VNImageRequestHandler に対して VNRecognizeTextRequest を同期実行する内部ヘルパー
    /// - Parameter handler: 実行対象の VNImageRequestHandler
    /// - Parameter recognitionLanguages: 認識言語コード配列
    /// - Parameter usesLanguageCorrection: 言語補正の有効/無効
    /// - Returns: 認識された RecognizedBlock の配列
    private static func performRecognition(
        with handler: VNImageRequestHandler,
        recognitionLanguages: [String],
        usesLanguageCorrection: Bool
    ) throws -> [RecognizedBlock] {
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

        return observations.compactMap { observation in
            guard let topCandidate = observation.topCandidates(1).first else {
                return nil
            }
            let trimmed = topCandidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                return nil
            }
            let normalizedBox = convertVisionBoundingBoxToTopLeft(observation.boundingBox)
            return RecognizedBlock(
                text: trimmed,
                boundingBox: normalizedBox,
                estimatedFontHeight: normalizedBox.height,
                confidence: topCandidate.confidence
            )
        }
    }
}

/// Swift 6 の Sendable 制約下で不変オブジェクトである CGImage を安全に受け渡す内部ラッパー
private struct UncheckedSendableImage: @unchecked Sendable {
    /// ラップ対象の CGImage
    let image: CGImage
}
