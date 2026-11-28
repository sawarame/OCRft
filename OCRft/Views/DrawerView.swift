import AppKit
import OCRftCore
import SwiftUI
import UniformTypeIdentifiers

/// OCRft のメインドロワー UI（フォーマット切替・画像プレビュー・コード編集・ステータス・コピー操作）
struct DrawerView: View {
    /// ドロワーの状態を管理する ViewModel
    @Bindable var viewModel: OCRDrawerViewModel
    /// Copy & Close 実行時のコールバック
    let onCopyAndClose: () -> Void
    /// 画像ファイル選択ダイアログを開くコールバック
    let onOpenFile: () -> Void
    /// 設定ウィンドウを開くコールバック
    let onOpenSettings: () -> Void

    /// ドラッグ＆ドロップのホバー状態
    @State private var isDropTargeted: Bool = false

    /// ドロップを受け付ける UTType 一覧
    private let supportedDropTypes: [UTType] = [
        .fileURL,
        .image,
        .png,
        .tiff,
        .jpeg
    ]

    /// ビューの本体を構築する
    /// - Returns: ヘッダー・画像プレビュー・出力フォーマット切替・コードプレビュー・フッターを備えたドロワー画面
    var body: some View {
        VStack(spacing: 12) {
            headerSection

            ImageOverlayPreview(
                image: viewModel.previewImage,
                blocks: viewModel.recognizedBlocks,
                isDropTargeted: isDropTargeted,
                isAnalyzing: viewModel.isAnalyzing,
                onOpenFile: onOpenFile
            )
            .onDrop(of: supportedDropTypes, isTargeted: $isDropTargeted) { providers in
                handleDrop(providers: providers)
            }

            formatPickerSection

            codePreviewSection

            footerSection
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    /// 補助アクションを備えたヘッダー領域
    /// - Returns: ヘッダービュー
    private var headerSection: some View {
        HStack(spacing: 8) {
            Spacer()

            Button {
                onOpenFile()
            } label: {
                Image(systemName: "folder")
            }
            .buttonStyle(.borderless)
            .help("画像ファイルを開く (⌘O)")

            Button {
                viewModel.pasteFromClipboard()
            } label: {
                Image(systemName: "doc.on.clipboard")
            }
            .buttonStyle(.borderless)
            .help("クリップボードの画像を解析 (⌘V)")

            Button {
                viewModel.clearCurrentImage()
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .disabled(!viewModel.hasClearableContent)
            .help("現在の画像をクリア")

            Button {
                onOpenSettings()
            } label: {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.borderless)
            .help("設定 (⌘,)")
        }
    }

    /// 画像選択エリア直下に配置する出力フォーマット切り替えセグメント領域
    /// - Returns: Markdown / HTML / Text 切り替えセグメントとショートカット案内を含むビュー
    private var formatPickerSection: some View {
        HStack(spacing: 8) {
            Picker(
                "出力フォーマット",
                selection: Binding(
                    get: { viewModel.selectedFormat },
                    set: { newFormat in
                        viewModel.selectFormat(newFormat)
                    }
                )
            ) {
                ForEach(OutputFormat.allCases) { format in
                    Text(format.displayName).tag(format)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Text("⌘1-3")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    /// 等幅フォントで抽出結果を表示・編集できるコードプレビュー領域
    /// - Returns: TextEditor を含むコードプレビュービュー
    private var codePreviewSection: some View {
        TextEditor(text: $viewModel.editableText)
            .font(.system(.body, design: .monospaced))
            .scrollContentBackground(.hidden)
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.secondary.opacity(0.22), lineWidth: 1)
            )
            .frame(maxHeight: .infinity)
    }

    /// 検出ステータスと Copy & Close メインボタンを備えたフッター領域
    /// - Returns: フッタービュー
    private var footerSection: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                if viewModel.isAnalyzing {
                    ProgressView()
                        .controlSize(.small)
                }
                Text(viewModel.statusMessage)
                    .font(.caption)
                    .foregroundStyle(viewModel.isErrorStatus ? Color.red : Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 8)

            Button {
                onCopyAndClose()
            } label: {
                Text("Copy & Close (⏎)")
                    .font(.callout.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .disabled(!viewModel.canCopy || viewModel.isAnalyzing)
            .help("クリップボードにコピーしてパネルを閉じる (⏎ / ⌘⏎)")
        }
    }

    /// ドラッグ＆ドロップされた NSItemProvider から画像ファイル URL または画像データを読み込む
    /// - Parameter providers: ドロップされたアイテムプロバイダ配列
    /// - Returns: 読み込み処理を受け付けた場合は true
    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }

        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let resolvedURL: URL?
                if let url = item as? URL {
                    resolvedURL = url
                } else if let data = item as? Data {
                    resolvedURL = URL(dataRepresentation: data, relativeTo: nil)
                } else if let path = item as? String {
                    resolvedURL = URL(string: path)
                } else {
                    resolvedURL = nil
                }

                guard let url = resolvedURL else { return }
                Task { @MainActor in
                    viewModel.loadImage(from: url)
                }
            }
            return true
        }

        let imageTypeIdentifiers = [
            UTType.png.identifier,
            UTType.tiff.identifier,
            UTType.jpeg.identifier,
            UTType.image.identifier
        ]
        for typeId in imageTypeIdentifiers where provider.hasItemConformingToTypeIdentifier(typeId) {
            provider.loadDataRepresentation(forTypeIdentifier: typeId) { data, _ in
                guard let data else { return }
                Task { @MainActor in
                    viewModel.loadImage(from: data)
                }
            }
            return true
        }

        return false
    }
}
