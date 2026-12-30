import SwiftUI
import UIKit

/// 浮在照片 / 相机取景画面上的玻璃圆形图标按钮。
/// 用 clear 变体（背景是照片这类富媒体），并带一层深色着色保证亮背景下的可读性。
struct GlassCircleIconButton: View {
    let systemName: String
    let label: String
    var tint: Color = .black.opacity(0.28)
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 46, height: 46)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.clear.tint(tint).interactive(), in: Circle())
        .accessibilityLabel(label)
    }
}

/// 内容层卡片背景：不透光的系统标准材质（内容层不使用液态玻璃）
struct CardBackground: ViewModifier {
    var cornerRadius: CGFloat = 20

    func body(content: Content) -> some View {
        content
            .background(
                Color(.secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
    }
}

extension View {
    func cardBackground(cornerRadius: CGFloat = 20) -> some View {
        modifier(CardBackground(cornerRadius: cornerRadius))
    }
}

/// 页面标题（四个主页面共用的大标题样式）
struct PageTitle: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(.largeTitle, design: .rounded, weight: .bold))
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
