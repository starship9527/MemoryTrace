import SwiftUI

/// 左滑操作项：向左滑出后点击触发；继续大幅向左滑过阈值松手，直接触发最右侧（数组最后一个）操作
struct SwipeAction {
    let title: String
    let systemImage: String
    let tint: Color
    let action: () -> Void
}

/// 列表行的左滑操作组件（ScrollView 内使用）：
/// - 向左滑露出操作按钮，手指松手后吸附到展开 / 收起位置；
/// - 展开状态下继续向左大幅滑动并松手，直接触发最右侧操作（删除 / 重置）；
/// - 同一时间只允许一行展开（通过 openID 绑定协调）。
/// 手势用 simultaneousGesture，并只在横向位移大于纵向时接管，纵向滚动不受影响。
struct SwipeActionRow<Content: View>: View {
    let rowId: UUID
    @Binding var openID: UUID?
    let actions: [SwipeAction]
    var onDraggingChange: ((Bool) -> Void)? = nil
    @ViewBuilder var content: () -> Content

    @State private var offset: CGFloat = 0
    @State private var startOffset: CGFloat = 0
    @State private var rowHeight: CGFloat = 0
    @State private var didDragHorizontally = false

    private let actionWidth: CGFloat = 80
    /// 超过「按钮总宽 + 该值」即视为整行滑到底，松手直接触发最右侧操作
    private let fullSwipeExtra: CGFloat = 50
    private let cornerRadius: CGFloat = 18

    private var totalActionsWidth: CGFloat { actionWidth * CGFloat(actions.count) }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                if !didDragHorizontally {
                    // 方向未定：竖向为主就交给纵向滚动，不接管
                    guard abs(value.translation.width) > abs(value.translation.height) * 1.2 else { return }
                    didDragHorizontally = true
                    startOffset = (openID == rowId) ? min(offset, 0) : 0
                    if openID != rowId {
                        openID = rowId
                    }
                    onDraggingChange?(true)
                }
                let lower = -(totalActionsWidth + fullSwipeExtra)
                let raw = startOffset + value.translation.width
                if raw < lower {
                    // 超过阈值的部分加阻尼，保留「滑到底」的手感
                    offset = lower + (raw - lower) * 0.2
                } else {
                    offset = min(0, raw)
                }
            }
            .onEnded { value in
                guard didDragHorizontally else { return }
                didDragHorizontally = false
                onDraggingChange?(false)

                let triggerThreshold = totalActionsWidth + fullSwipeExtra
                let predicted = startOffset + value.predictedEndTranslation.width
                let willTrigger = offset <= -triggerThreshold || predicted <= -triggerThreshold

                if willTrigger {
                    withAnimation(.snappy) {
                        offset = 0
                    }
                    openID = nil
                    actions.last?.action()
                    return
                }

                let shouldOpen = offset < -(totalActionsWidth * 0.45)
                withAnimation(.snappy) {
                    offset = shouldOpen ? -totalActionsWidth : 0
                }
                openID = shouldOpen ? rowId : nil
            }
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            actionButtons
                .frame(width: totalActionsWidth, height: max(rowHeight, 1))
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .opacity(offset < -1 ? 1 : 0)

            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.height
                } action: { newHeight in
                    rowHeight = newHeight
                }
                .offset(x: offset)
                .simultaneousGesture(drag)
        }
        .onChange(of: openID) { _, newValue in
            // 其他行展开时，本行自动收起
            if newValue != rowId, !didDragHorizontally, offset != 0 {
                withAnimation(.snappy) {
                    offset = 0
                }
            }
        }
        .onDisappear {
            // 行被移除（删除 / 重置 / 切换清单）时兜底复位拖动标记
            onDraggingChange?(false)
        }
    }

    private var actionButtons: some View {
        HStack(spacing: 0) {
            ForEach(actions.indices, id: \.self) { index in
                let action = actions[index]
                Button {
                    withAnimation(.snappy) {
                        offset = 0
                    }
                    openID = nil
                    action.action()
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: action.systemImage)
                            .font(.footnote.weight(.semibold))
                        Text(action.title)
                            .font(.footnote.weight(.semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.white)
                    .frame(width: actionWidth)
                    .frame(maxHeight: .infinity)
                    .background(action.tint)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(action.title)
            }
        }
    }
}
