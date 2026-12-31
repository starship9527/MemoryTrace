import SwiftUI
import UIKit

extension Notification.Name {
    /// 收起所有展开中的左滑行（点击空白处、切换页签、切换清单时发送）
    static let collapseSwipeRows = Notification.Name("MemoryTrace.collapseSwipeRows")
}

/// 左滑操作项：第一段左滑露出按钮后点击触发；展开状态下再向左滑一下，触发最右侧（数组最后一个）操作
struct SwipeAction {
    let title: String
    let systemImage: String
    let tint: Color
    let action: () -> Void
}

/// 列表行的左滑操作组件（ScrollView 内使用），两段式：
/// - 第一段：向左滑露出独立的白色矩形操作按钮（图标文字各自着色），带阻力与回弹；松手只吸附到展开状态，不会在这一次滑动里触发操作；
/// - 第二段：按钮已经展开时，再向左滑一下（超过阈值松手）触发最右侧操作（删除 / 重置）；向右滑则收起；
/// - 横向手势由 UIKit 手势识别器处理，只有明显的横向拖动才会接管，纵向拖动完全交给外层 ScrollView，
///   因此白色卡片区域也能正常上下滚动；
/// - 点击与拖动分开：滑动时不会误触发行内容点击；展开时轻点行内容只负责收起。
/// 同一时间只允许一行展开（通过 openID 绑定协调）。
struct SwipeActionRow<Content: View>: View {
    let rowId: UUID
    @Binding var openID: UUID?
    let actions: [SwipeAction]
    /// 开始 / 结束横向拖动时回调，页面可据此临时关闭纵向滚动
    var onDraggingChange: ((Bool) -> Void)? = nil
    /// 列表内容距屏幕左右边缘的留白（列表统一为 20）：最右侧操作按钮向右延伸到屏幕边缘，
    /// 去掉按钮外侧的灰色页边距；按钮内容区域宽度不变
    var edgeBleed: CGFloat = 20
    @ViewBuilder var content: () -> Content

    @State private var offset: CGFloat = 0
    @State private var rowHeight: CGFloat = 0
    @State private var isDragging = false
    @State private var startedOpen = false
    @State private var crossedOpen = false
    @State private var crossedTrigger = false
    @State private var triggerTask: Task<Void, Never>?

    private let actionWidth: CGFloat = 80
    /// 独立操作按钮之间的间隙，间隙透出页面背景，不共享整块底色
    private let actionSpacing: CGFloat = 8
    /// 第二段拖动超过这个距离（松手）就触发最右侧操作
    private let triggerDistance: CGFloat = 46
    /// 松手吸附用的弹簧，参考系统回弹手感
    private let snapAnimation: Animation = .spring(response: 0.42, dampingFraction: 0.82)
    private let settleAnimation: Animation = .spring(response: 0.52, dampingFraction: 0.88)

    /// 所有操作按钮加起来的宽度（按钮自身宽度 + 按钮之间的等宽间隙）
    private var totalActionsWidth: CGFloat {
        guard !actions.isEmpty else { return 0 }
        return CGFloat(actions.count) * actionWidth + CGFloat(actions.count - 1) * actionSpacing
    }

    /// 完全展开时内容卡片需要左移的距离：按钮总宽 + 与第一个按钮之间同样的间隙，
    /// 让「内容卡片 ↔ 第一个按钮 ↔ 第二个按钮」之间的空隙一样大
    private var openDistance: CGFloat {
        totalActionsWidth > 0 ? totalActionsWidth + actionSpacing : 0
    }

    /// 当前操作层已露出的宽度（限制在完全展开距离内）
    private var revealedWidth: CGFloat {
        min(max(-offset, 0), openDistance)
    }

    /// 某个按钮是否已经开始露出（露出的宽度超过右侧占据的按钮后，再多 6pt 就触发浮现动画）
    private func isRevealed(index: Int) -> Bool {
        guard !actions.isEmpty else { return false }
        let rightInset = CGFloat(actions.count - 1 - index) * (actionWidth + actionSpacing)
        return revealedWidth > rightInset + 6
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            // 中层：行内容卡片随手势平移（不再加投影，避免按钮区左边出现阴影）
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.height
                } action: { newHeight in
                    rowHeight = newHeight
                }
                .offset(x: offset)
                .contentShape(Rectangle())
                .simultaneousGesture(
                    TapGesture()
                        .onEnded {
                            // 有行展开时，轻点只负责收起
                            guard openID != nil else { return }
                            closeRow()
                        }
                )

            // 操作层放在最上层并裁切到当前露出的宽度：白色独立矩形按钮从右侧浮现，
            // 点击时不会被上层卡片的手势挡住
            HStack(spacing: actionSpacing) {
                ForEach(actions.indices, id: \.self) { index in
                    let isRightmost = index == actions.count - 1
                    SwipeActionButton(
                        action: actions[index],
                        delay: Double((actions.count - 1) - index) * 0.055,
                        isRevealed: isRevealed(index: index),
                        width: actionWidth + (isRightmost ? edgeBleed : 0),
                        height: max(rowHeight, 1),
                        extendTrailing: isRightmost
                    ) {
                        guard !isDragging else { return }
                        Haptics.impact(.light)
                        openID = nil
                        withAnimation(snapAnimation) {
                            offset = 0
                            actions[index].action()
                        }
                    }
                }
            }
            .frame(width: totalActionsWidth + edgeBleed, height: max(rowHeight, 1))
            .frame(width: max(-offset, 1) + edgeBleed, height: max(rowHeight, 1), alignment: .trailing)
            .offset(x: edgeBleed)
            .clipped()
            .opacity(offset < -0.5 ? 1 : 0)
            .allowsHitTesting(offset <= -(openDistance - 1) && !isDragging)
            .zIndex(1)
        }
        // 不再用 clipShape 裁切整行：内容卡片整体向左移动，左边直接滑出屏幕外看不见的部分自然消失
        .background(
            RowPanObserver(
                onBegan: beginDrag,
                onChanged: updateDrag,
                onEnded: endDrag,
                onCancelled: cancelDrag
            )
            .allowsHitTesting(false)
        )
        .onChange(of: openID) { _, newValue in
            // 其他行展开时，本行平滑收起
            if newValue != rowId, !isDragging, offset != 0 {
                withAnimation(snapAnimation) {
                    offset = 0
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .collapseSwipeRows)) { _ in
            // 只收起已经展开的行，避免其他行在拖动过程中把 openID 清掉
            guard !isDragging else { return }
            if openID == rowId || offset != 0 {
                closeRow()
            }
        }
        .onDisappear {
            // 不复位 triggerTask：用户已经完成第二段左滑并松手时，即使页面刚好切走也应执行操作；
            // 新的拖动会在 beginDrag 中取消旧任务
            if isDragging {
                isDragging = false
                onDraggingChange?(false)
            }
        }
    }

    // MARK: - 手势状态

    private func beginDrag() {
        triggerTask?.cancel()
        isDragging = true
        onDraggingChange?(true)
        startedOpen = (openID == rowId)
        crossedOpen = startedOpen
        crossedTrigger = false
        if !startedOpen {
            openID = rowId
        }
    }

    private func updateDrag(translation: CGPoint, velocity: CGPoint) {
        let dx = translation.x

        if startedOpen {
            if dx < 0 {
                // 第二段：展开后继续向左滑，逐渐变沉
                let overpull = -dx
                offset = -openDistance - rubberBand(overpull, dimension: 150, coefficient: 0.55)
                if overpull >= triggerDistance, !crossedTrigger {
                    crossedTrigger = true
                    Haptics.impact(.medium)
                } else if overpull < triggerDistance * 0.75 {
                    crossedTrigger = false
                }
            } else {
                offset = min(0, -openDistance + dx)
            }
            return
        }

        if dx < 0 {
            let pulled = -dx
            if pulled <= openDistance {
                offset = -pulled
                if crossedOpen, pulled < openDistance * 0.7 {
                    crossedOpen = false
                }
            } else {
                // 第一段：滑过展开距离后阻力变大
                let over = pulled - openDistance
                offset = -openDistance - rubberBand(over, dimension: 160, coefficient: 0.5)
                if !crossedOpen, over > 4 {
                    crossedOpen = true
                    Haptics.impact(.light)
                }
            }
        } else {
            offset = 0
        }
    }

    private func endDrag(translation: CGPoint, velocity: CGPoint) {
        isDragging = false
        onDraggingChange?(false)
        let dx = translation.x

        if startedOpen {
            let pulledLeft = dx <= -triggerDistance
                || (velocity.x < -650 && dx < -18)
            if pulledLeft {
                triggerLastAction()
            } else {
                let closing = offset > -(openDistance * 0.55) || velocity.x > 420
                let target: CGFloat = closing ? 0 : -openDistance
                withAnimation(snapAnimation) {
                    offset = target
                }
                openID = closing ? nil : rowId
            }
            return
        }

        let rawOpen = max(0, -dx)
        let projectedOpen = rawOpen + max(0, -velocity.x) * 0.12
        let shouldOpen = offset < -(openDistance * 0.32)
            || projectedOpen > openDistance * 0.55
        let target: CGFloat = shouldOpen ? -openDistance : 0
        withAnimation(snapAnimation) {
            offset = target
        }
        openID = shouldOpen ? rowId : nil
    }

    private func cancelDrag() {
        isDragging = false
        onDraggingChange?(false)
        crossedTrigger = false
        let target: CGFloat = startedOpen ? -openDistance : 0
        withAnimation(snapAnimation) {
            offset = target
        }
        if !startedOpen {
            openID = nil
        }
    }

    /// 回弹吸附：拉得越远越沉，避免一下子滑出很长
    private func rubberBand(_ distance: CGFloat, dimension: CGFloat, coefficient: CGFloat) -> CGFloat {
        guard distance > 0 else { return 0 }
        return (distance * coefficient * dimension) / (dimension + coefficient * distance)
    }

    private func closeRow() {
        openID = nil
        withAnimation(snapAnimation) {
            offset = 0
        }
    }

    // MARK: - 第二段触发

    private func triggerLastAction() {
        guard let action = actions.last?.action else { return }
        crossedTrigger = false
        openID = nil
        // 先回弹收回，再执行删除 / 重置，避免松手瞬间整行消失
        withAnimation(settleAnimation) {
            offset = 0
        }
        triggerTask?.cancel()
        triggerTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(settleAnimation) {
                action()
            }
        }
    }
}

/// 单个左滑操作按钮：露出后从略小、偏右下的位置带弹性浮现；
/// 用独立入场动画而不是只靠露出比例，快速左滑时也能清楚看到每个按钮逐个冒出。
private struct SwipeActionButton: View {
    let action: SwipeAction
    let delay: Double
    let isRevealed: Bool
    let width: CGFloat
    let height: CGFloat
    /// 最右侧按钮贴到屏幕边缘的那一侧不做圆角，避免露出灰色页边
    let extendTrailing: Bool
    let onTap: () -> Void

    @State private var appeared = false
    private var fillColor: Color { Color(.secondarySystemGroupedBackground) }
    private var cornerRadius: CGFloat { 16 }

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 5) {
                Image(systemName: action.systemImage)
                    .font(.system(size: 16, weight: .semibold))
                Text(action.title)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(action.tint)
            .frame(width: width, height: max(height, 1))
            .background {
                if extendTrailing {
                    UnevenRoundedRectangle(
                        topLeadingRadius: cornerRadius,
                        bottomLeadingRadius: cornerRadius,
                        bottomTrailingRadius: 0,
                        topTrailingRadius: 0,
                        style: .continuous
                    )
                    .fill(fillColor)
                } else {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(fillColor)
                }
            }
            .contentShape(Rectangle())
            .scaleEffect(appeared ? 1 : 0.8)
            .offset(x: appeared ? 0 : 14, y: appeared ? 0 : 6)
            .opacity(appeared ? 1 : 0)
        }
        .buttonStyle(SwipeActionPressStyle())
        .accessibilityLabel(action.title)
        .onAppear {
            if isRevealed { appeared = true }
        }
        .onChange(of: isRevealed) { _, visible in
            if visible {
                withAnimation(.spring(response: 0.36, dampingFraction: 0.74).delay(delay)) {
                    appeared = true
                }
            } else {
                withAnimation(.easeOut(duration: 0.14)) {
                    appeared = false
                }
            }
        }
    }
}

/// 左滑操作按钮的按压反馈：轻微缩小并变淡
private struct SwipeActionPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .opacity(configuration.isPressed ? 0.5 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - 横向拖动手势

/// 只负责识别「横向拖动」的 UIPanGestureRecognizer 桥接。
/// 挂到行所在页面的顶层容器上，通过手势代理判断：触点必须落在本行内，且拖动方向以横向为主；
/// 纵向拖动直接返回 false，不拦截 ScrollView 的滚动。
private struct RowPanObserver: UIViewRepresentable {
    var onBegan: () -> Void
    var onChanged: (CGPoint, CGPoint) -> Void
    var onEnded: (CGPoint, CGPoint) -> Void
    var onCancelled: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> HostView {
        let view = HostView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.onWindowChange = { [weak coordinator = context.coordinator, weak view] in
            guard let coordinator, let view else { return }
            coordinator.attach(rowView: view)
        }
        return view
    }

    func updateUIView(_ uiView: HostView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.attach(rowView: uiView)
    }

    static func dismantleUIView(_ uiView: HostView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class HostView: UIView {
        var onWindowChange: (() -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            onWindowChange?()
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: RowPanObserver
        private weak var rowView: UIView?
        private weak var pan: UIPanGestureRecognizer?
        private weak var lockedScrollView: UIScrollView?
        private var scrollPanWasEnabled = true
        private var startTranslation: CGPoint = .zero

        init(_ parent: RowPanObserver) {
            self.parent = parent
        }

        deinit {
            if let scrollView = lockedScrollView {
                scrollView.panGestureRecognizer.isEnabled = scrollPanWasEnabled
            }
        }

        func attach(rowView: UIView) {
            self.rowView = rowView
            guard rowView.window != nil else {
                detach()
                return
            }
            let host = topContainer(for: rowView)
            if pan?.view === host {
                return
            }
            detach()
            let recognizer = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            recognizer.maximumNumberOfTouches = 1
            recognizer.cancelsTouchesInView = true
            recognizer.delaysTouchesBegan = false
            recognizer.delegate = self
            host.addGestureRecognizer(recognizer)
            pan = recognizer
        }

        func detach() {
            unlockScroll()
            if let pan {
                pan.view?.removeGestureRecognizer(pan)
            }
            pan = nil
        }

        /// 找到行所在页面最顶层的非窗口祖先视图，作为手势挂载点；
        /// 这样全屏相机页等上层页面出现时，不会误触发下层列表的手势。
        private func topContainer(for view: UIView) -> UIView {
            var current = view
            while let parent = current.superview, !(parent is UIWindow) {
                current = parent
            }
            return current
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer,
                  let rowView,
                  rowView.window != nil,
                  let host = pan.view else { return false }
            guard rowView.bounds.width > 0, rowView.bounds.height > 0 else { return false }
            // 上层弹出全屏页 / 弹窗（相机、查看大图、重命名等）时，不让下层列表的行手势生效
            if hasPresentedController(from: rowView) { return false }
            let point = pan.location(in: rowView)
            guard rowView.bounds.contains(point) else { return false }
            guard let window = rowView.window else { return false }
            let windowPoint = pan.location(in: window)
            guard isRowHitVisible(rowView, windowPoint: windowPoint) else { return false }

            let velocity = pan.velocity(in: host)
            let translation = pan.translation(in: host)
            let horizontalVelocity = abs(velocity.x) > abs(velocity.y) * 1.35
            let horizontalTranslation = abs(translation.x) > abs(translation.y) * 1.35
            let movingEnough = abs(velocity.x) > 12 || abs(translation.x) > 8
            let allowed = (horizontalVelocity || horizontalTranslation) && movingEnough
            guard allowed else { return false }
            // 触点落在底栏（标签栏）上时不接管：底栏浮在内容之上，行的 frame 可能延伸到底栏下方，
            // 在底栏上横向拖动图标时不能带动下方记录项的左滑
            if isPointOnTabBar(windowPoint, in: window) { return false }
            // 横向手势确认后立刻锁住所在滚动视图的拖动，避免左滑时页面跟着上下滚动
            lockScroll(from: rowView)
            return true
        }

        /// 判断触点是否落在底栏区域：优先看命中视图链，其次检查窗口中标签栏容器的实际显示区域
        private func isPointOnTabBar(_ windowPoint: CGPoint, in window: UIWindow) -> Bool {
            var hit: UIView? = window.hitTest(windowPoint, with: nil)
            while let view = hit, view !== window {
                if isTabBarContainer(view, in: window) { return true }
                hit = view.superview
            }
            var stack: [UIView] = window.subviews
            while let view = stack.popLast() {
                if isTabBarContainer(view, in: window) {
                    let frame = view.convert(view.bounds, to: window)
                    if frame.contains(windowPoint) { return true }
                }
                stack.append(contentsOf: view.subviews)
            }
            return false
        }

        /// 标签栏容器：系统 UITabBar，或类名含 TabBar 且只占据窗口底部一条的容器视图
        /// （排除占满全屏的 TabView 包装视图，避免把普通内容区误判成底栏）
        private func isTabBarContainer(_ view: UIView, in window: UIWindow) -> Bool {
            if view is UITabBar { return true }
            let name = String(describing: type(of: view)).lowercased()
            guard name.contains("tabbar") || name.contains("tab_bar") else { return false }
            let frame = view.convert(view.bounds, to: window)
            guard frame.height > 0, frame.height < window.bounds.height * 0.45 else { return false }
            guard frame.width > window.bounds.width * 0.3 else { return false }
            return frame.minY > window.bounds.height * 0.35
        }

        private func hasPresentedController(from view: UIView) -> Bool {
            var responder: UIResponder? = view
            while let current = responder {
                if let viewController = current as? UIViewController {
                    var candidate: UIViewController? = viewController
                    while let parent = candidate {
                        if parent.presentedViewController != nil { return true }
                        candidate = parent.parent
                    }
                    break
                }
                responder = current.next
            }
            var root = view.window?.rootViewController
            while let current = root {
                if current.presentedViewController != nil { return true }
                root = current.parent
            }
            return false
        }

        /// 判断触点对应的行当前确实可见：未被隐藏、在滚动区域可视范围内
        private func isRowHitVisible(_ rowView: UIView, windowPoint: CGPoint) -> Bool {
            guard let window = rowView.window, window.bounds.contains(windowPoint) else { return false }
            let rowRect = rowView.convert(rowView.bounds, to: window)
            guard rowRect.contains(windowPoint) else { return false }
            var current: UIView? = rowView
            while let view = current, view !== window {
                if view.isHidden || view.alpha < 0.01 { return false }
                current = view.superview
            }
            var ancestor = rowView.superview
            while let view = ancestor {
                if let scrollView = view as? UIScrollView {
                    let pointInScroll = scrollView.convert(windowPoint, from: nil)
                    if !scrollView.bounds.contains(pointInScroll) { return false }
                    break
                }
                if view is UIWindow { break }
                ancestor = view.superview
            }
            return true
        }

        private func lockScroll(from view: UIView) {
            guard lockedScrollView == nil else { return }
            var current = view.superview
            while let ancestor = current {
                if let scrollView = ancestor as? UIScrollView {
                    lockedScrollView = scrollView
                    scrollPanWasEnabled = scrollView.panGestureRecognizer.isEnabled
                    scrollView.panGestureRecognizer.isEnabled = false
                    return
                }
                if ancestor is UIWindow { break }
                current = ancestor.superview
            }
        }

        private func unlockScroll() {
            if let scrollView = lockedScrollView {
                scrollView.panGestureRecognizer.isEnabled = scrollPanWasEnabled
            }
            lockedScrollView = nil
        }

        /// 允许与滚动视图手势同时识别；纵向时本手势不会开始，横向时在 shouldBegin 中已锁住滚动视图
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }

        @objc private func handlePan(_ gestureRecognizer: UIPanGestureRecognizer) {
            guard let host = gestureRecognizer.view else { return }
            let translation = gestureRecognizer.translation(in: host)
            let velocity = gestureRecognizer.velocity(in: host)
            switch gestureRecognizer.state {
            case .began:
                startTranslation = translation
                parent.onBegan()
            case .changed:
                parent.onChanged(
                    CGPoint(
                        x: translation.x - startTranslation.x,
                        y: translation.y - startTranslation.y
                    ),
                    velocity
                )
            case .ended:
                let adjusted = CGPoint(
                    x: translation.x - startTranslation.x,
                    y: translation.y - startTranslation.y
                )
                unlockScroll()
                parent.onEnded(adjusted, velocity)
            case .cancelled, .failed:
                unlockScroll()
                parent.onCancelled()
            default:
                break
            }
        }
    }
}
