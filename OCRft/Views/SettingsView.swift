import SwiftUI

/// 表示言語・グローバルショートカット・画面端ドロップタブの設定を提供する設定画面ビュー
struct SettingsView: View {
    /// グローバルショートカット状態を管理するマネージャ
    let hotKeyManager: HotKeyManager
    /// 画面端ドロップタブ設定を管理するマネージャ
    @Bindable var dropTabSettingsManager: DropTabSettingsManager
    /// 表示言語および OCR 優先言語設定を管理するマネージャ
    @Bindable var languageManager: AppLanguageManager

    /// 設定画面の本体レイアウトを構築する
    /// - Returns: 表示言語・グローバルショートカット・画面端ドロップタブの設定フォームを含むビュー
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                languageSection

                Divider()
                    .padding(.vertical, 2)

                headerSection

                shortcutRecorderSection

                actionButtonsSection

                feedbackSection

                Divider()
                    .padding(.vertical, 2)

                dropTabSection
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(width: 480, height: 600, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.locale, languageManager.currentLocale)
    }

    /// アプリ表示言語および OCR 優先言語を切り替えるセクション
    /// - Returns: 言語選択セクションビュー
    private var languageSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(languageManager.localizedString("settings.language.title"))
                    .font(.headline)

                Text(languageManager.localizedString("settings.language.description"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 12) {
                Text(languageManager.localizedString("settings.language.picker_label"))
                    .font(.callout)

                Spacer()

                Picker(
                    languageManager.localizedString("settings.language.picker_label"),
                    selection: $languageManager.selection
                ) {
                    ForEach(AppLanguageSelection.allCases) { option in
                        Text(languageManager.displayName(for: option)).tag(option)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 210)
            }
        }
    }

    /// グローバルショートカット設定項目のタイトルと機能説明を表示するセクション
    /// - Returns: ヘッダービュー
    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(languageManager.localizedString("settings.hotkey.title"))
                .font(.headline)

            Text(languageManager.localizedString("settings.hotkey.description"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// ショートカット表示と録音切り替えを行うキーレコーダー領域
    /// - Returns: キーレコーダーセクションビュー
    private var shortcutRecorderSection: some View {
        HStack(spacing: 12) {
            Text(languageManager.localizedString("settings.hotkey.action_label"))
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)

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
                        Text(languageManager.localizedString("settings.hotkey.recording_placeholder"))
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
                .frame(minWidth: 160, minHeight: 28)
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
                    ? languageManager.localizedString("settings.hotkey.help_recording")
                    : languageManager.localizedString("settings.hotkey.help_idle")
            )
        }
    }

    /// デフォルト復元・クリア（無効化）ボタンを配置するセクション
    /// - Returns: 操作ボタン領域のビュー
    private var actionButtonsSection: some View {
        HStack(spacing: 10) {
            Spacer()

            Button(
                languageManager.localizedString(
                    "settings.hotkey.reset_default",
                    HotKeyShortcut.defaultShortcut.displayString
                )
            ) {
                hotKeyManager.resetToDefault()
            }
            .disabled(hotKeyManager.isDefaultShortcut && hotKeyManager.isRegistered && !hotKeyManager.isRecording)

            Button(languageManager.localizedString("settings.hotkey.clear")) {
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
                Text(languageManager.localizedString("settings.hotkey.hint_recording"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(languageManager.localizedString("settings.hotkey.hint_idle"))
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
                Text(languageManager.localizedString("settings.drop_tab.title"))
                    .font(.headline)

                Text(languageManager.localizedString("settings.drop_tab.description"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Toggle(
                languageManager.localizedString("settings.drop_tab.enable_drag_toggle"),
                isOn: $dropTabSettingsManager.isEnabled
            )
            .toggleStyle(.switch)
            .font(.callout)

            VStack(alignment: .leading, spacing: 4) {
                Toggle(
                    languageManager.localizedString("settings.drop_tab.enable_clipboard_toggle"),
                    isOn: $dropTabSettingsManager.isClipboardTabEnabled
                )
                .toggleStyle(.switch)
                .font(.callout)

                Text(languageManager.localizedString("settings.drop_tab.clipboard_description"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 12) {
                Text(languageManager.localizedString("settings.drop_tab.position_label"))
                    .font(.callout)
                    .foregroundStyle(dropTabSettingsManager.isAnyTabFeatureEnabled ? Color.primary : Color.secondary)

                Spacer()

                Picker(
                    languageManager.localizedString("settings.drop_tab.position_label"),
                    selection: $dropTabSettingsManager.edge
                ) {
                    ForEach(DropTabEdge.allCases) { edge in
                        Text(edge.displayName(using: languageManager)).tag(edge)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 160)
                .disabled(!dropTabSettingsManager.isAnyTabFeatureEnabled)
            }
        }
    }
}
