import SwiftUI

/// グローバルショートカットおよび画面端ドロップタブの設定を提供する設定画面ビュー
struct SettingsView: View {
    /// グローバルショートカット状態を管理するマネージャ
    let hotKeyManager: HotKeyManager
    /// 画面端ドロップタブ設定を管理するマネージャ
    @Bindable var dropTabSettingsManager: DropTabSettingsManager

    /// 設定画面の本体レイアウトを構築する
    /// - Returns: グローバルショートカットおよび画面端ドロップタブの設定フォームを含むビュー
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            headerSection

            shortcutRecorderSection

            actionButtonsSection

            feedbackSection

            Divider()
                .padding(.vertical, 2)

            dropTabSection

            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(width: 460, height: 470, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    /// 設定項目のタイトルと機能説明を表示するセクション
    /// - Returns: ヘッダービュー
    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("グローバルショートカット")
                .font(.headline)

            Text("どのアプリで作業中でもショートカットを押すとドロワーを前面表示し、クリップボードの新しい画像を自動で OCR 解析します。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// ショートカット表示と録音切り替えを行うキーレコーダー領域
    /// - Returns: キーレコーダーセクションビュー
    private var shortcutRecorderSection: some View {
        HStack(spacing: 12) {
            Text("ドロワー表示・自動解析")
                .font(.callout)

            Spacer()

            Button {
                if hotKeyManager.isRecording {
                    hotKeyManager.cancelRecording()
                } else {
                    hotKeyManager.beginRecording()
                }
            } label: {
                HStack(spacing: 6) {
                    if hotKeyManager.isRecording {
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 7, height: 7)
                        Text("キーを入力...")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(Color.accentColor)
                    } else {
                        Text(hotKeyManager.shortcutDisplayText)
                            .font(.system(.callout, design: .monospaced).weight(.semibold))
                            .foregroundStyle(
                                hotKeyManager.currentShortcut == nil ? Color.secondary : Color.primary
                            )
                    }
                }
                .frame(minWidth: 150, minHeight: 28)
                .padding(.horizontal, 12)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(
                            hotKeyManager.isRecording
                                ? Color.accentColor.opacity(0.12)
                                : Color(nsColor: .controlBackgroundColor)
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(
                            hotKeyManager.isRecording
                                ? Color.accentColor
                                : Color.secondary.opacity(0.35),
                            lineWidth: hotKeyManager.isRecording ? 1.5 : 1
                        )
                )
            }
            .buttonStyle(.plain)
            .help(
                hotKeyManager.isRecording
                    ? "新しいショートカットを押下（Esc でキャンセル / Delete で無効化）"
                    : "クリックしてショートカットを変更"
            )
        }
    }

    /// デフォルト復元・クリア（無効化）ボタンを配置するセクション
    /// - Returns: 操作ボタン領域のビュー
    private var actionButtonsSection: some View {
        HStack(spacing: 10) {
            Spacer()

            Button("デフォルトに戻す (\(HotKeyShortcut.defaultShortcut.displayString))") {
                hotKeyManager.resetToDefault()
            }
            .disabled(hotKeyManager.isDefaultShortcut && hotKeyManager.isRegistered && !hotKeyManager.isRecording)

            Button("クリア（無効化）") {
                hotKeyManager.clearShortcut()
            }
            .disabled(hotKeyManager.currentShortcut == nil && !hotKeyManager.isRecording)
        }
    }

    /// バリデーション案内・登録エラーまたは操作ヒントを表示するセクション
    /// - Returns: フィードバックおよびヒント表示ビュー
    private var feedbackSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let message = hotKeyManager.feedbackMessage {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(hotKeyManager.isErrorFeedback ? Color.red : Color.orange)
                        .font(.caption)
                        .padding(.top, 1)

                    Text(message)
                        .font(.caption)
                        .foregroundStyle(hotKeyManager.isErrorFeedback ? Color.red : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if hotKeyManager.isRecording {
                Text("⌘・⌥・⌃ のいずれかを含むキーの組み合わせを押してください（Esc でキャンセル、Delete で無効化）。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("ヒント: クリックして新しいショートカットを設定できます。⌘・⌥・⌃ のいずれか 1 つ以上の修飾キーが必要です。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// 画面端ドロップタブおよびクリップボード起動タブ機能の有効化・表示位置を設定するセクション
    /// - Returns: 画面端タブ設定セクションビュー
    private var dropTabSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("画面端タブ")
                    .font(.headline)

                Text("他アプリでの画像ドラッグ開始時や、スクリーンショット等の画像コピー検知時に画面端へタブを表示します。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Toggle("画面端ドロップタブを有効にする", isOn: $dropTabSettingsManager.isEnabled)
                .toggleStyle(.switch)
                .font(.callout)

            VStack(alignment: .leading, spacing: 4) {
                Toggle("クリップボード画像検知時に画面端タブを表示", isOn: $dropTabSettingsManager.isClipboardTabEnabled)
                    .toggleStyle(.switch)
                    .font(.callout)

                Text("⌘⌃⇧4 での画面キャプチャや画像のコピーを検知すると、起動タブを 5 秒間表示し、クリックで OCR 解析を開始します。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 12) {
                Text("表示位置")
                    .font(.callout)
                    .foregroundStyle(dropTabSettingsManager.isAnyTabFeatureEnabled ? Color.primary : Color.secondary)

                Spacer()

                Picker("表示位置", selection: $dropTabSettingsManager.edge) {
                    ForEach(DropTabEdge.allCases) { edge in
                        Text(edge.displayName).tag(edge)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 150)
                .disabled(!dropTabSettingsManager.isAnyTabFeatureEnabled)
            }
        }
    }
}
