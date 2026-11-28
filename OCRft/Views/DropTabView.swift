import Observation
import SwiftUI

/// 画面端タブの表示モードを表す列挙型
enum DropTabMode: Equatable, Sendable {
    /// 画像ドラッグ＆ドロップ待機モード
    case dragDrop
    /// クリップボード画像検知時のワンクリック起動モード
    case clipboardPrompt
}

/// 画面端タブの描画状態（配置辺・表示モード・ホバー状態）を保持する状態モデル
@MainActor
@Observable
final class DropTabViewState {
    /// 画面端タブの表示位置（右端 / 左端）
    var edge: DropTabEdge
    /// 現在の表示モード（ドラッグドロップ / クリップボード起動）
    var mode: DropTabMode
    /// ドラッグ中のカーソルがタブ上へホバーしているかどうか
    var isTargeted: Bool
    /// クリップボード起動モード時にマウスカーソルがタブ上へホバーしているかどうか
    var isHovered: Bool

    /// DropTabViewState を初期化する
    /// - Parameter edge: 初期表示位置
    /// - Parameter mode: 初期表示モード
    /// - Parameter isTargeted: 初期ドラッグホバー状態
    /// - Parameter isHovered: 初期ポインタホバー状態
    init(
        edge: DropTabEdge = .defaultEdge,
        mode: DropTabMode = .dragDrop,
        isTargeted: Bool = false,
        isHovered: Bool = false
    ) {
        self.edge = edge
        self.mode = mode
        self.isTargeted = isTargeted
        self.isHovered = isHovered
    }
}

/// 画面端からスライドインして表示される Dropover 風ドロップ／クリップボード起動タブ UI
struct DropTabView: View {
    /// 画面端タブの表示状態
    let state: DropTabViewState
    /// 多言語表示を管理する言語マネージャ
    let languageManager: AppLanguageManager

    /// 現在のモードに応じて強調表示すべきかどうかを返す
    /// - Returns: ドラッグホバーまたはクリップボード起動モード時のポインタホバー中であれば true
    private var isHighlighted: Bool {
        switch state.mode {
        case .dragDrop:
            return state.isTargeted
        case .clipboardPrompt:
            return state.isHovered
        }
    }

    /// 現在のモードと状態に応じた SF Symbols アイコン名を返す
    /// - Returns: 表示するシンボル名
    private var symbolName: String {
        switch state.mode {
        case .dragDrop:
            return state.isTargeted ? "arrow.down.doc.fill" : "doc.text.viewfinder"
        case .clipboardPrompt:
            return "doc.text.viewfinder"
        }
    }

    /// 現在のモードと状態に応じたメインタイトルを返す
    /// - Returns: タブ中央に表示するタイトル文字列
    private var titleText: String {
        switch state.mode {
        case .dragDrop:
            return state.isTargeted ? languageManager.localizedString("drop_tab.targeted_title") : "OCRft"
        case .clipboardPrompt:
            return "OCRft"
        }
    }

    /// 現在のモードと状態に応じた補助案内テキストを返す
    /// - Returns: 補助テキスト（非表示時は nil）
    private var subtitleText: String? {
        switch state.mode {
        case .dragDrop:
            return state.isTargeted ? nil : languageManager.localizedString("drop_tab.drag_subtitle")
        case .clipboardPrompt:
            return languageManager.localizedString("drop_tab.clipboard_subtitle")
        }
    }

    /// 配置辺に応じて画面内側のみ角丸にしたタブ形状を構築する
    /// - Returns: 右端配置なら左側角丸、左端配置なら右側角丸の Shape
    private var tabShape: UnevenRoundedRectangle {
        let radius: CGFloat = 16
        switch state.edge {
        case .right:
            return UnevenRoundedRectangle(
                topLeadingRadius: radius,
                bottomLeadingRadius: radius,
                bottomTrailingRadius: 0,
                topTrailingRadius: 0,
                style: .continuous
            )
        case .left:
            return UnevenRoundedRectangle(
                topLeadingRadius: 0,
                bottomLeadingRadius: 0,
                bottomTrailingRadius: radius,
                topTrailingRadius: radius,
                style: .continuous
            )
        }
    }

    /// ビューの本体を構築する
    /// - Returns: 通常状態およびホバー強調状態を描画する画面端タブビュー
    var body: some View {
        ZStack {
            tabShape
                .fill(.regularMaterial)

            if isHighlighted {
                tabShape
                    .fill(Color.accentColor.opacity(0.24))
            }

            VStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(
                            isHighlighted
                                ? Color.accentColor
                                : Color.accentColor.opacity(0.14)
                        )
                        .frame(width: 40, height: 40)

                    Image(systemName: symbolName)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(isHighlighted ? Color.white : Color.accentColor)
                }

                Text(titleText)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isHighlighted ? Color.accentColor : Color.primary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)

                if let subtitleText {
                    Text(subtitleText)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(isHighlighted ? Color.accentColor.opacity(0.9) : Color.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 12)
        }
        .overlay(
            tabShape
                .strokeBorder(
                    isHighlighted ? Color.accentColor : Color.primary.opacity(0.14),
                    lineWidth: isHighlighted ? 2.2 : 1
                )
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeInOut(duration: 0.14), value: isHighlighted)
        .animation(.easeInOut(duration: 0.14), value: state.mode)
    }
}
