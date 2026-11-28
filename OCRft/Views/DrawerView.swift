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
