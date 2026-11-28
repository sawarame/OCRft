import Observation
import SwiftUI

/// 画面端ドロップタブの描画状態（配置辺・ホバー状態）を保持する状態モデル
@MainActor
@Observable
final class DropTabViewState {
    /// ドロップタブの表示位置（右端 / 左端）
    var edge: DropTabEdge
    /// ドラッグ中のカーソルがタブ上へホバーしているかどうか
    var isTargeted: Bool

    /// DropTabViewState を初期化する
    /// - Parameter edge: 初期表示位置
    /// - Parameter isTargeted: 初期ホバー状態
    init(edge: DropTabEdge = .defaultEdge, isTargeted: Bool = false) {
        self.edge = edge
        self.isTargeted = isTargeted
    }
}

/// 画面端からスライドインして表示される Dropover 風ドロップタブ UI
struct DropTabView: View {
    /// ドロップタブの表示状態
    let state: DropTabViewState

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
    /// - Returns: 通常状態およびホバー強調状態を描画するドロップタブビュー
    var body: some View {
        ZStack {
            tabShape
                .fill(.regularMaterial)

            if state.isTargeted {
                tabShape
                    .fill(Color.accentColor.opacity(0.24))
            }

            VStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(
                            state.isTargeted
                                ? Color.accentColor
                                : Color.accentColor.opacity(0.14)
                        )
                        .frame(width: 40, height: 40)

                    Image(systemName: state.isTargeted ? "arrow.down.doc.fill" : "doc.text.viewfinder")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(state.isTargeted ? Color.white : Color.accentColor)
                }

                Text(state.isTargeted ? "ドロップして\nOCR" : "OCRft")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(state.isTargeted ? Color.accentColor : Color.primary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)

                if !state.isTargeted {
                    Text("ここにドロップ")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 12)
        }
        .overlay(
            tabShape
                .strokeBorder(
                    state.isTargeted ? Color.accentColor : Color.primary.opacity(0.14),
                    lineWidth: state.isTargeted ? 2.2 : 1
                )
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeInOut(duration: 0.14), value: state.isTargeted)
    }
}
