import AppKit
import OCRftCore
import SwiftUI

/// 読み込んだ画像と認識されたバウンディングボックスのオーバーレイを描画するプレビュービュー
struct ImageOverlayPreview: View {
    /// 表示対象の画像（未読み込み時は nil）
    let image: NSImage?
    /// 認識されたテキストブロック配列（左上原点正規化座標）
    let blocks: [RecognizedBlock]
    /// ドラッグ＆ドロップのホバー中かどうか
    let isDropTargeted: Bool
    /// OCR 解析中かどうか
    let isAnalyzing: Bool
    /// 多言語表示を管理する言語マネージャ
    let languageManager: AppLanguageManager
    /// ファイル選択ボタン押下時のコールバック
    let onOpenFile: () -> Void

    /// ビューの本体を構築する
    /// - Returns: 画像プレビューまたは空状態ビュー
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))

            if let image {
                GeometryReader { geometry in
                    let imageRect = fittedImageRect(
                        imageSize: image.size,
                        containerSize: geometry.size
                    )

                    ZStack(alignment: .topLeading) {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: imageRect.width, height: imageRect.height)
                            .position(x: imageRect.midX, y: imageRect.midY)

                        // 左上原点正規化座標を実描画矩形へマッピングして薄い枠線を表示する
                        ForEach(blocks) { block in
                            let box = block.boundingBox
                            let rectX = imageRect.minX + box.minX * imageRect.width
                            let rectY = imageRect.minY + box.minY * imageRect.height
                            let rectW = max(box.width * imageRect.width, 2)
                            let rectH = max(box.height * imageRect.height, 2)

                            Rectangle()
                                .fill(Color.accentColor.opacity(0.08))
                                .overlay(
                                    Rectangle()
                                        .stroke(Color.accentColor.opacity(0.65), lineWidth: 1)
                                )
                                .frame(width: rectW, height: rectH)
                                .offset(x: rectX, y: rectY)
                        }
                    }
                }
                .padding(8)
            } else {
                emptyPlaceholderView
            }

            if isAnalyzing {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.black.opacity(0.18))
                    ProgressView(languageManager.localizedString("preview.analyzing"))
                        .controlSize(.small)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.22),
                    style: StrokeStyle(
                        lineWidth: isDropTargeted ? 2 : 1,
                        dash: image == nil ? [6, 4] : []
                    )
                )
        )
        .frame(height: 210)
    }

    /// 画像未読み込み時に表示する空状態ガイドビュー
    /// - Returns: ドロップ・貼り付け・ファイル選択を案内するビュー
    private var emptyPlaceholderView: some View {
        VStack(spacing: 8) {
            Image(systemName: "photo.badge.plus")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.secondary)
            Text(languageManager.localizedString("preview.drop_prompt.title"))
                .font(.headline)
            Text(languageManager.localizedString("preview.drop_prompt.subtitle"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button(languageManager.localizedString("preview.select_file_button")) {
                onOpenFile()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .padding(.top, 2)
        }
        .padding(16)
    }

    /// アスペクト比を維持（fit）して描画される画像のコンテナ内矩形を算出する
    /// - Parameter imageSize: 元画像のピクセル／ポイントサイズ
    /// - Parameter containerSize: 親コンテナの描画領域サイズ
    /// - Returns: 親コンテナ座標系における画像の実描画矩形
    private func fittedImageRect(imageSize: CGSize, containerSize: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0,
              containerSize.width > 0, containerSize.height > 0 else {
            return .zero
        }
        let scale = min(containerSize.width / imageSize.width, containerSize.height / imageSize.height)
        let width = imageSize.width * scale
        let height = imageSize.height * scale
        let originX = (containerSize.width - width) / 2.0
        let originY = (containerSize.height - height) / 2.0
        return CGRect(x: originX, y: originY, width: width, height: height)
    }
}
