import AppKit
import OCRftCore
import SwiftUI
import UniformTypeIdentifiers

/// OCRft のメインドロワー UI（フォーマット切替・画像プレビュー・コード編集・ステータス・コピー操作）
struct DrawerView: View {
    /// 画像クリアボタンに使用する SF Symbols アイコン名
    static let clearImageSymbolName = "trash"
    /// パネルを閉じるボタンに使用する SF Symbols アイコン名
    static let closeButtonSymbolName = "xmark"

    /// ドロワーの状態を管理する ViewModel
    @Bindable var viewModel: OCRDrawerViewModel
    /// Copy & Close 実行時のコールバック
    let onCopyAndClose: () -> Void
    /// 画像ファイル選択ダイアログを開くコールバック
    let onOpenFile: () -> Void
    /// 設定ウィンドウを開くコールバック
    let onOpenSettings: () -> Void
    /// パネルを閉じるコールバック
    let onClose: () -> Void

    /// ドラッグ＆ドロップのホバー状態
    @State private var isDropTargeted: Bool = false

    /// ドロップを受け付ける UTType 一覧（ドロップタブと共通定義を使用）
    private let supportedDropTypes: [UTType] = ImageDropPayloadExtractor.supportedDropUTTypes
    /// Markdown / HTML プレビュー用の安全な HTML ドキュメントビルダー
    private let previewHTMLBuilder = PreviewHTMLBuilder()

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
                languageManager: viewModel.languageManager,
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
        .padding(.top, 12)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.locale, viewModel.languageManager.currentLocale)
    }

    /// 補助アクションおよび閉じるボタンを備えたヘッダー領域
    /// - Returns: ヘッダービュー
    private var headerSection: some View {
        let lang = viewModel.languageManager
        return HStack(alignment: .center, spacing: 8) {
            Spacer()

            Button {
                onOpenFile()
            } label: {
                Image(systemName: "folder")
            }
            .buttonStyle(.borderless)
            .help(lang.localizedString("drawer.help.open_file"))
            .accessibilityLabel(lang.localizedString("drawer.help.open_file"))

            Button {
                viewModel.pasteFromClipboard()
            } label: {
                Image(systemName: "doc.on.clipboard")
            }
            .buttonStyle(.borderless)
            .help(lang.localizedString("drawer.help.paste_clipboard"))
            .accessibilityLabel(lang.localizedString("drawer.help.paste_clipboard"))

            Button {
                viewModel.clearCurrentImage()
            } label: {
                Image(systemName: Self.clearImageSymbolName)
            }
            .buttonStyle(.borderless)
            .disabled(!viewModel.hasClearableContent)
            .help(lang.localizedString("drawer.help.clear_image"))
            .accessibilityLabel(lang.localizedString("drawer.help.clear_image"))

            Button {
                onOpenSettings()
            } label: {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.borderless)
            .help(lang.localizedString("drawer.help.settings"))
            .accessibilityLabel(lang.localizedString("drawer.help.settings"))

            // 補助操作ボタン群と閉じるボタンを視覚的に分離する細い区切り線
            Divider()
                .frame(height: 14)
                .padding(.horizontal, 2)

            Button {
                onClose()
            } label: {
                Image(systemName: Self.closeButtonSymbolName)
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help(lang.localizedString("drawer.help.close"))
            .accessibilityLabel(lang.localizedString("drawer.help.close"))
        }
    }

    /// 画像選択エリア直下に配置する出力フォーマット切り替えセグメント領域
    /// - Returns: Markdown / HTML / Text 切り替えセグメントとショートカット案内を含むビュー
    private var formatPickerSection: some View {
        HStack(spacing: 8) {
            Picker(
                viewModel.languageManager.localizedString("drawer.format.label"),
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

    /// 等幅フォントで抽出結果を編集、または Markdown / HTML をレンダリングプレビューできる出力領域
    /// - Returns: モード切り替えヘッダーと TextEditor / RenderedPreviewView を備えた出力ビュー
    private var codePreviewSection: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return VStack(spacing: 0) {
            if viewModel.supportsPreview {
                outputViewModeHeaderBar
                Divider()
            }

            if viewModel.isShowingPreview {
                renderedPreviewBody
            } else {
                TextEditor(text: $viewModel.editableText)
                    .font(.system(.body, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(
            shape.fill(Color(nsColor: .textBackgroundColor))
        )
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(Color.secondary.opacity(0.22), lineWidth: 1)
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Markdown / HTML 選択時にテキストエリア上部に表示する「編集 / プレビュー」切り替えバー
    /// - Returns: コンパクトなモード切り替えボタン群を備えたヘッダーバービュー
    private var outputViewModeHeaderBar: some View {
        let lang = viewModel.languageManager
        return HStack(spacing: 6) {
            Text(viewModel.selectedFormat.displayName)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            Spacer(minLength: 8)

            HStack(spacing: 2) {
                outputModeSegmentButton(
                    mode: .source,
                    title: lang.localizedString("drawer.view_mode.source"),
                    symbolName: "chevron.left.forwardslash.chevron.right",
                    helpText: lang.localizedString("drawer.view_mode.source.help")
                )
                outputModeSegmentButton(
                    mode: .preview,
                    title: lang.localizedString("drawer.view_mode.preview"),
                    symbolName: "eye",
                    helpText: lang.localizedString("drawer.view_mode.preview.help")
                )
            }
            .padding(2)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            )
            .accessibilityElement(children: .contain)
            .accessibilityLabel(lang.localizedString("drawer.view_mode.label"))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.025))
    }

    /// 出力表示モード切り替え用の個別セグメントボタンを構築する
    /// - Parameter mode: ボタンに対応する表示モード
    /// - Parameter title: ローカライズ済みボタンラベル
    /// - Parameter symbolName: ボタン左側に表示する SF Symbols 名
    /// - Parameter helpText: ホバー時に表示するツールチップ文言
    /// - Returns: 選択状態に応じたスタイルを持つ切り替えボタンビュー
    private func outputModeSegmentButton(
        mode: OutputViewMode,
        title: String,
        symbolName: String,
        helpText: String
    ) -> some View {
        let isSelected = viewModel.outputViewMode == mode
        return Button {
            if mode == .preview {
                // TextEditor のフォーカスを解除し、プレビュー表示中に Return 単体で Copy & Close が機能するようにする
                NSApp.keyWindow?.makeFirstResponder(nil)
            }
            viewModel.selectOutputViewMode(mode)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: symbolName)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.caption.weight(isSelected ? .semibold : .regular))
            }
            .foregroundStyle(isSelected ? Color.primary : Color.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .fill(isSelected ? Color(nsColor: .controlBackgroundColor) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .strokeBorder(
                        isSelected ? Color.primary.opacity(0.12) : Color.clear,
                        lineWidth: 0.5
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(helpText)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    /// プレビュー表示時の本文領域（空テキスト時は案内プレースホルダー、非空時は WKWebView を表示）
    /// - Returns: プレビュー表示ビュー
    @ViewBuilder
    private var renderedPreviewBody: some View {
        if viewModel.editableText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 20))
                    .foregroundStyle(.tertiary)
                Text(viewModel.languageManager.localizedString("drawer.preview.empty"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            RenderedPreviewView(
                htmlDocument: previewHTMLBuilder.buildDocument(
                    content: viewModel.editableText,
                    format: viewModel.selectedFormat
                )
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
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
                Text(viewModel.languageManager.localizedString("drawer.copy_and_close.button"))
                    .font(.callout.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .disabled(!viewModel.canCopy || viewModel.isAnalyzing)
            .help(viewModel.languageManager.localizedString("drawer.copy_and_close.help"))
        }
    }

    /// ドラッグ＆ドロップされた NSItemProvider から画像ファイル URL または画像データを読み込む
    /// - Parameter providers: ドロップされたアイテムプロバイダ配列
    /// - Returns: 読み込み処理を受け付けた場合は true
    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        ImageDropPayloadExtractor.loadFirstImage(from: providers) { source in
            viewModel.applyDroppedImageSource(source)
        }
    }
}
