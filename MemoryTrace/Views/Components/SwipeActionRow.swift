import SwiftUI

/// 左滑操作项：第一段左滑露出按钮后点击触发；展开状态下再向左滑一下，触发最右侧（数组最后一个）操作
struct SwipeAction {
    let title: String
    let systemImage: String
    let tint: Color
    let action: () -> Void
}

/// 列表行的左滑操作组件（ScrollView 内使用），两段式：
/// - 第一段：向左滑露出操作按钮，带较强阻尼（越滑越沉），松手只吸附到展开状态，不会在这一次滑动里触发操作；
/// - 第二段：按钮已经展开时，再向左滑一下（超过阈值松手）触发最右侧操作（删除 / 重置）；向右滑则收起；
/// - 滑动与点击由同一个 DragGesture 区分：滑动过程中不会触发点击，只有基本没移动的轻点才算点击。
/// 同一时间只允许一行展开（通过 openID 绑定协调）。
struct SwipeActionRow<Content: View>: View {
    let rowId: UUID
    @Binding var openID: UUID?
    let actions: [SwipeAction]
    var onDraggingChange: ((Bool) -> Void)? = nil
    /// 轻点内容时回调，附带点击位置（内容自身的本地坐标，未滑动时即行内坐标）
    var onTap: ((CGPoint) -> Void)? = nil
    @ViewBuilder var content: () -> Content

    @State private var offset: CGFloat = 0
    @State private var rowHeight: CGFloat = 0
    @State private var dragActive = false
    @State private var movedBeyondTap = false
    @State private var startedOpen = false
    @State private var triggerTask: Task<Void, Never>?

    private let actionWidth: CGFloat = 80
    /// 第一段滑过按钮宽度后的阻尼上限（额外最多只能拉出这么多）
    private let firstStageExtra: CGFloat = 44
    /// 第二段滑动的触发阈值（位移，向左为负方向）
    private let secondStageTrigger: CGFloat = 45
    /// 点击判定：手指移动不超过该距离才算点击
    private let tapSlop: CGFloat = 10
    private let cornerRadius: CGFloat = 18

    private var totalActionsWidth: CGFloat { actionWidth * CGFloat(actions.count) }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let dx = value.translation.width
                let dy = value.translation.height

                if !movedBeyondTap {
                    if abs(dx) < tapSlop && abs(dy) < tapSlop {
                        return
                    }
                    movedBeyondTap = true
                }

                if !dragActive {
                    // 竖向为主：交给列表滚动，不接管
                    guard abs(dx) > abs(dy) * 1.2 else { return }
                    dragActive = true
                    startedOpen = (openID == rowId)
                    if openID != rowId {
                        openID = rowId
                    }
                    onDraggingChange?(true)
                }

                if startedOpen {
                    // 第二段：按钮已展开
                    if dx < 0 {
                        // 继续向左：加阻尼，越滑越沉，视觉上最多再多移出 30pt
                        let damped = max(dx * 0.4, -30)
                        offset = -totalActionsWidth + damped
                    } else {
                        offset = min(0, -totalActionsWidth + dx)
                    }
                } else {
                    // 第一段：只负责把按钮拉出来
                    if dx < -totalActionsWidth {
                        let extra = max(dx + totalActionsWidth, -firstStageExtra / 0.18)
                        offset = -totalActionsWidth + extra * 0.18
                    } else {
                        offset = max(-totalActionsWidth, min(0, dx))
                    }
                }
            }
            .onEnded { value in
                let wasDrag = dragActive
                let moved = movedBeyondTap
                dragActive = false
                movedBeyondTap = false

                if wasDrag {
                    onDraggingChange?(false)
                    if startedOpen {
                        finishSecondStage(value: value)
                    } else {
                        finishFirstStage(value: value)
                    }
                } else if !moved {
                    // 真正的轻点（没有位移）：滑动过程不会走到这里
                    handleTap(at: value.location)
                }
            }
    }

    /// 第一段结束：只决定展开还是收起，绝不触发操作
    private func finishFirstStage(value: DragGesture.Value) {
        let shouldOpen = offset < -(totalActionsWidth * 0.3)
            || value.predictedEndTranslation.width < -(totalActionsWidth * 0.5)
        withAnimation(.snappy) {
            offset = shouldOpen ? -totalActionsWidth : 0
        }
        openID = shouldOpen ? rowId : nil
    }

    /// 第二段结束：继续向左滑过阈值触发最右侧操作；向右滑过一半收起；否则保持展开
    private func finishSecondStage(value: DragGesture.Value) {
        let dx = value.translation.width
        let shouldTrigger = dx <= -secondStageTrigger
            || value.predictedEndTranslation.width <= -(secondStageTrigger * 2)

        if shouldTrigger {
            // 先让整行以较缓的节奏回弹收起，稍后再真正执行删除 / 重置，
            // 避免一松手整行立刻消失的突兀感
            let action = actions.last?.action
            openID = nil
            withAnimation(.easeInOut(duration: 0.42)) {
                offset = 0
            }
            triggerTask?.cancel()
            triggerTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 260_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.3)) {
                    action?()
                }
            }
            return
        }

        let shouldClose = offset > -(totalActionsWidth * 0.5)
        withAnimation(.snappy) {
            offset = shouldClose ? 0 : -totalActionsWidth
        }
        openID = shouldClose ? nil : rowId
    }

    private func handleTap(at location: CGPoint) {
        // 有行处于展开状态时，轻点只负责收起，不触发其他动作
        if openID != nil {
            withAnimation(.snappy) {
                offset = 0
            }
            openID = nil
            return
        }
        onTap?(location)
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
                .contentShape(Rectangle())
                .simultaneousGesture(drag)
        }
        .onChange(of: openID) { _, newValue in
            // 其他行展开时，本行自动收起
            if newValue != rowId, !dragActive, offset != 0 {
                withAnimation(.snappy) {
                    offset = 0
                }
            }
        }
        .onDisappear {
            // 行被移除（删除 / 重置 / 切换清单）时兜底复位拖动标记并取消未执行的触发
            triggerTask?.cancel()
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
