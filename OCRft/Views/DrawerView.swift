import AppKit
import OCRftCore
import SwiftUI
import UniformTypeIdentifiers

/// OCRft のメインドロワー UI（フォーマット切替・画像プレビュー・コード編集・リッチテキストプレビュー編集・ステータス・コピー操作）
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
    /// 表示モード切り替えボタン上で現在ホバー中のモード
    @State private var hoveredViewMode: OutputViewMode?
    /// WKWebView 内のリッチテキスト編集ブリッジを制御するコントローラ
    @State private var richTextController = RichTextEditorController()
    /// リンク URL 入力ポップオーバーの表示状態
    @State private var isShowingLinkPopover: Bool = false
    /// リンクポップオーバー内の入力 URL 文字列
    @State private var linkURLInput: String = ""
    /// リンクポップオーバー内のバリデーションエラーメッセージ
    @State private var linkURLErrorMessage: String?

    /// ドロップを受け付ける UTType 一覧（ドロップタブと共通定義を使用）
    private let supportedDropTypes: [UTType] = ImageDropPayloadExtractor.supportedDropUTTypes
    /// Markdown / HTML プレビュー用の安全な HTML ドキュメントビルダー
    private let previewHTMLBuilder = PreviewHTMLBuilder()

    /// ビューの本体を構築する
    /// - Returns: ヘッダー・画像プレビュー・出力フォーマット切替・コード／リッチ編集プレビュー・フッターを備えたドロワー画面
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
        .onAppear {
            let controller = richTextController
            viewModel.richTextFlushHandler = {
                await controller.flushPendingChanges()
            }
        }
        .onDisappear {
            viewModel.richTextFlushHandler = nil
            isShowingLinkPopover = false
        }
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
                isShowingLinkPopover = false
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
                        isShowingLinkPopover = false
                        if viewModel.isShowingPreview, viewModel.richTextFlushHandler != nil {
                            Task { @MainActor in
                                await viewModel.selectFormatWithRichTextFlush(newFormat)
                            }
                        } else {
                            viewModel.selectFormat(newFormat)
                        }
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

    /// 等幅フォントでソース編集、または Markdown / HTML をリッチテキストプレビュー編集できる出力領域
    /// - Returns: モード切り替えヘッダー・書式ツールバーと TextEditor / RenderedPreviewView を備えた出力ビュー
    private var codePreviewSection: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return VStack(spacing: 0) {
            if viewModel.supportsPreview {
                outputViewModeHeaderBar
                Divider()
            }

            if viewModel.shouldShowRichTextToolbar {
                richTextFormatToolbar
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

    /// Markdown / HTML 選択時にテキストエリア上部に表示する「ソース / プレビュー」切り替えバー
    /// - Returns: コンパクトなモード切り替えボタン群を備えたヘッダーバービュー
    private var outputViewModeHeaderBar: some View {
        let lang = viewModel.languageManager
        return HStack(spacing: 6) {
            Text(viewModel.selectedFormat.displayName)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            Spacer(minLength: 8)

            HStack(spacing: 6) {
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
            .accessibilityElement(children: .contain)
            .accessibilityLabel(lang.localizedString("drawer.view_mode.label"))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.025))
    }

    /// 出力表示モード切り替え用の個別ボタンを構築する（未選択側も押下可能なボタンとして視認しやすい立体スタイルを適用）
    /// - Parameter mode: ボタンに対応する表示モード
    /// - Parameter title: ローカライズ済みボタンラベル
    /// - Parameter symbolName: ボタン左側に表示する SF Symbols 名
    /// - Parameter helpText: ホバー時に表示するツールチップ文言
    /// - Returns: 選択状態およびホバー状態に応じた明確なボタンスタイルを持つ切り替えボタンビュー
    private func outputModeSegmentButton(
        mode: OutputViewMode,
        title: String,
        symbolName: String,
        helpText: String
    ) -> some View {
        let isSelected = viewModel.outputViewMode == mode
        let isHovered = hoveredViewMode == mode

        let foregroundColor: Color = {
            if isSelected {
                return Color.white
            }
            return isHovered ? Color.accentColor : Color.primary
        }()

        let backgroundColor: Color = {
            if isSelected {
                return Color.accentColor
            }
            return isHovered ? Color.accentColor.opacity(0.12) : Color(nsColor: .controlBackgroundColor)
        }()

        let borderColor: Color = {
            if isSelected {
                return Color.accentColor.opacity(0.9)
            }
            return isHovered ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.24)
        }()

        return Button {
            if mode == .preview {
                // TextEditor のフォーカスを解除し、非編集中に Return 単体で Copy & Close が機能するようにする
                NSApp.keyWindow?.makeFirstResponder(nil)
                viewModel.selectOutputViewMode(.preview)
            } else {
                isShowingLinkPopover = false
                if viewModel.isShowingPreview {
                    // プレビュー側の未反映編集を確実にフラッシュ同期してからソース表示へ切り替える
                    Task { @MainActor in
                        await viewModel.flushRichTextChangesIfNeeded()
                        viewModel.selectOutputViewMode(.source)
                    }
                } else {
                    viewModel.selectOutputViewMode(.source)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: symbolName)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(title)
                    .font(.caption.weight(isSelected ? .semibold : .medium))
            }
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(backgroundColor)
                    .shadow(
                        color: isSelected ? Color.clear : Color.black.opacity(0.08),
                        radius: 1,
                        x: 0,
                        y: 0.5
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: isSelected ? 0.8 : 1.0)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                hoveredViewMode = mode
                if !isSelected {
                    NSCursor.pointingHand.set()
                }
            } else {
                if hoveredViewMode == mode {
                    hoveredViewMode = nil
                }
                NSCursor.arrow.set()
            }
        }
        .help(helpText)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    /// プレビュー編集時にモード切替バー直下へ表示するコンパクトな 1 行書式ツールバー
    /// - Returns: 見出しメニュー・インライン装飾・リスト・引用・リンク操作を備えたツールバービュー
    private var richTextFormatToolbar: some View {
        let lang = viewModel.languageManager
        let state = viewModel.richTextFormatState

        return HStack(spacing: 3) {
            headingMenuButton(currentStyle: state.blockStyle, lang: lang)

            toolbarDivider

            toolbarIconButton(
                symbolName: "bold",
                isActive: state.isBold,
                helpText: lang.localizedString("rich_text.toolbar.bold")
            ) {
                richTextController.execute(.toggleBold)
            }
            toolbarIconButton(
                symbolName: "italic",
                isActive: state.isItalic,
                helpText: lang.localizedString("rich_text.toolbar.italic")
            ) {
                richTextController.execute(.toggleItalic)
            }
            toolbarIconButton(
                symbolName: "strikethrough",
                isActive: state.isStrikethrough,
                helpText: lang.localizedString("rich_text.toolbar.strikethrough")
            ) {
                richTextController.execute(.toggleStrikethrough)
            }
            toolbarIconButton(
                symbolName: "chevron.left.forwardslash.chevron.right",
                isActive: state.isInlineCode,
                helpText: lang.localizedString("rich_text.toolbar.inline_code")
            ) {
                richTextController.execute(.toggleInlineCode)
            }

            toolbarDivider

            toolbarIconButton(
                symbolName: "list.bullet",
                isActive: state.isUnorderedList,
                helpText: lang.localizedString("rich_text.toolbar.unordered_list")
            ) {
                richTextController.execute(.toggleUnorderedList)
            }
            toolbarIconButton(
                symbolName: "list.number",
                isActive: state.isOrderedList,
                helpText: lang.localizedString("rich_text.toolbar.ordered_list")
            ) {
                richTextController.execute(.toggleOrderedList)
            }
            toolbarIconButton(
                symbolName: "text.quote",
                isActive: state.isBlockquote,
                helpText: lang.localizedString("rich_text.toolbar.blockquote")
            ) {
                richTextController.execute(.toggleBlockquote)
            }

            toolbarDivider

            toolbarIconButton(
                symbolName: "link",
                isActive: state.hasActiveLink,
                helpText: lang.localizedString("rich_text.toolbar.link")
            ) {
                openLinkPopover()
            }
            .popover(isPresented: $isShowingLinkPopover, arrowEdge: .bottom) {
                linkEditorPopoverContent
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.primary.opacity(0.018))
    }

    /// ツールバーのボタングループ間を区切る細い縦線ビュー
    /// - Returns: 区切り線ビュー
    private var toolbarDivider: some View {
        Divider()
            .frame(height: 14)
            .padding(.horizontal, 2)
    }

    /// 本文・見出し 1〜3 を選択するコンパクトなドロップダウンメニューボタンを構築する
    /// - Parameter currentStyle: 現在カーソル位置のブロック種別
    /// - Parameter lang: ローカライズ文字列を取得する言語マネージャ
    /// - Returns: 見出し切替メニュービュー
    private func headingMenuButton(
        currentStyle: RichTextBlockStyle,
        lang: AppLanguageManager
    ) -> some View {
        let isHeadingActive = currentStyle != .paragraph
        return Menu {
            ForEach(RichTextBlockStyle.allCases) { style in
                Button {
                    richTextController.execute(.setBlock(style))
                } label: {
                    if style == currentStyle {
                        Label(blockStyleTitle(for: style, lang: lang), systemImage: "checkmark")
                    } else {
                        Text(blockStyleTitle(for: style, lang: lang))
                    }
                }
            }
        } label: {
            HStack(spacing: 2) {
                Text(currentStyle.shortLabel)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .frame(minWidth: 16)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
            }
            .foregroundStyle(isHeadingActive ? Color.accentColor : Color.primary)
            .padding(.horizontal, 6)
            .frame(height: 22)
            .background(
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .fill(isHeadingActive ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.05))
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(lang.localizedString("rich_text.toolbar.heading"))
        .accessibilityLabel(lang.localizedString("rich_text.toolbar.heading"))
    }

    /// ブロック種別に対応するローカライズ済みメニュー項目タイトルを返す
    /// - Parameter style: 対象のブロック種別
    /// - Parameter lang: 言語マネージャ
    /// - Returns: ローカライズ済みタイトル文字列
    private func blockStyleTitle(
        for style: RichTextBlockStyle,
        lang: AppLanguageManager
    ) -> String {
        switch style {
        case .paragraph:
            return lang.localizedString("rich_text.block.paragraph")
        case .heading1:
            return lang.localizedString("rich_text.block.heading1")
        case .heading2:
            return lang.localizedString("rich_text.block.heading2")
        case .heading3:
            return lang.localizedString("rich_text.block.heading3")
        }
    }

    /// ツールバー上の単一アイコン書式ボタンを構築する
    /// - Parameter symbolName: 表示する SF Symbols 名
    /// - Parameter isActive: 現在のカーソル・選択位置で該当書式が有効かどうか
    /// - Parameter helpText: ホバー時のツールチップおよびアクセシビリティラベル
    /// - Parameter action: 押下時の処理
    /// - Returns: アクティブ状態に応じたスタイルを持つボタンビュー
    private func toolbarIconButton(
        symbolName: String,
        isActive: Bool,
        helpText: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbolName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isActive ? Color.accentColor : Color.primary)
                .frame(width: 24, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                        .fill(isActive ? Color.accentColor.opacity(0.16) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(helpText)
        .accessibilityLabel(helpText)
        .accessibilityAddTraits(isActive ? [.isSelected] : [])
    }

    /// リンク挿入・編集ポップオーバーを開く前に選択範囲を退避して初期値をセットする
    private func openLinkPopover() {
        richTextController.captureSelectionForPopover()
        linkURLInput = viewModel.richTextFormatState.activeLinkURL ?? ""
        linkURLErrorMessage = nil
        isShowingLinkPopover = true
    }

    /// リンク URL の入力・適用・解除を行う小型ポップオーバーの中身を構築する
    /// - Returns: URL 入力フォームおよび操作ボタンを備えたビュー
    private var linkEditorPopoverContent: some View {
        let lang = viewModel.languageManager
        let hasExistingLink = viewModel.richTextFormatState.hasActiveLink

        return VStack(alignment: .leading, spacing: 8) {
            Text(lang.localizedString("rich_text.link.title"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            TextField(
                lang.localizedString("rich_text.link.placeholder"),
                text: $linkURLInput
            )
            .textFieldStyle(.roundedBorder)
            .font(.callout)
            .onSubmit {
                submitLinkPopover()
            }
            .onChange(of: linkURLInput) { _, _ in
                if linkURLErrorMessage != nil {
                    linkURLErrorMessage = nil
                }
            }

            if let errorMessage = linkURLErrorMessage {
                Text(errorMessage)
                    .font(.caption2)
                    .foregroundStyle(Color.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 6) {
                if hasExistingLink {
                    Button(role: .destructive) {
                        isShowingLinkPopover = false
                        richTextController.execute(.removeLink)
                    } label: {
                        Text(lang.localizedString("rich_text.link.remove"))
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                }

                Spacer(minLength: 4)

                Button {
                    isShowingLinkPopover = false
                } label: {
                    Text(lang.localizedString("rich_text.link.cancel"))
                        .font(.caption)
                }
                .controlSize(.small)

                Button {
                    submitLinkPopover()
                } label: {
                    Text(lang.localizedString("rich_text.link.apply"))
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(12)
        .frame(width: 260)
    }

    /// リンクポップオーバーで入力された URL の安全性を検証し、有効であればリンクを適用する
    private func submitLinkPopover() {
        let trimmed = linkURLInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard PreviewHTMLBuilder.isSafeLinkURL(trimmed) else {
            linkURLErrorMessage = viewModel.languageManager.localizedString("rich_text.link.invalid_url")
            return
        }
        linkURLErrorMessage = nil
        isShowingLinkPopover = false
        richTextController.execute(.applyLink(url: trimmed))
    }

    /// プレビュー表示時の本文領域（空テキスト時は案内プレースホルダー、非空時は編集可能な WKWebView を表示）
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
                    format: viewModel.selectedFormat,
                    editable: true
                ),
                sourceText: viewModel.editableText,
                reloadExcludedSourceText: viewModel.lastRichTextSyncedText,
                isEditable: true,
                controller: richTextController,
                onHTMLChanged: { updatedHTML in
                    viewModel.applyRichTextHTML(updatedHTML)
                },
                onFormatStateChanged: { newState in
                    viewModel.updateRichTextFormatState(newState)
                }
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
