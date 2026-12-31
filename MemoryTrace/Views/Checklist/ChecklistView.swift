import SwiftUI
import SwiftData
import UIKit

/// 清单页：顶部胶囊点击选择清单（末尾带「＋」新建），整页上下滚动，逐项拍照确认。
/// 右下角按钮跟随当前清单状态：未全部确认 → 清单强调色（默认黄）相机，一口气连续拍完整套清单；
/// 全部确认且尚未点完成 → 绿色「全部完成」，点击在原界面上放一轮烟花后按钮消失（不弹摘要）；
/// 已完成的事项左滑可重置回「未拍照」。
struct ChecklistView: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Query(sort: \Checklist.sortOrder) private var checklists: [Checklist]
    @Query(sort: \ChecklistItem.sortOrder) private var allItems: [ChecklistItem]
    @Query(sort: \Confirmation.capturedAt, order: .reverse) private var allConfirmations: [Confirmation]
    @Query private var completions: [ChecklistCompletion]

    @AppStorage(AppSettings.checklistAccentKey) private var checklistHex = ThemePalette.defaultChecklistHex

    @State private var selectedId: UUID?
    @State private var captureRequest: ChecklistCaptureRequest?
    @State private var viewingItem: PhotoViewerItem?
    @State private var openItemId: UUID?
    @State private var rowSwipeActive = false
    @State private var showAddSheet = false
    @State private var addingChecklist = false
    @State private var showFireworks = false
    @State private var fireworksKey = UUID()
    @State private var fireworksTask: Task<Void, Never>?
    /// 防止连续点击「全部完成」重复插入完成记录、重复播烟花
    @State private var isCompleting = false
    @Namespace private var photoNamespace

    private var checklistAccent: Color { Color(hex: checklistHex) }
    private var checklistAccentText: Color { Color.accentText(hex: checklistHex, scheme: colorScheme) }

    private var effectiveSelectedId: UUID? {
        if let selectedId, checklists.contains(where: { $0.id == selectedId }) {
            return selectedId
        }
        return checklists.first?.id
    }

    private var currentChecklist: Checklist? {
        guard let id = effectiveSelectedId else { return nil }
        return checklists.first { $0.id == id }
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottomTrailing) {
                Color(.systemGroupedBackground)
                    .ignoresSafeArea()

                if checklists.isEmpty {
                    emptyChecklists
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        header
                            .padding(.horizontal, 20)
                            .padding(.top, 12)
                        selectorRow
                        if let checklist = currentChecklist {
                            checklistPage(checklist)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

                    bottomAction
                }

                if showFireworks {
                    FireworksView(accent: checklistAccent) { }
                        .id(fireworksKey)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .ignoresSafeArea()
                }
            }
            .simultaneousGesture(
                TapGesture().onEnded {
                    // 点页面任意空白 / 其他区域都收起展开的左滑行
                    NotificationCenter.default.post(name: .collapseSwipeRows, object: nil)
                }
            )
            .toolbar(.hidden, for: .navigationBar)
            .onAppear {
                applyPendingFocus()
            }
            .onChange(of: router.focusChecklistId) { _, _ in
                applyPendingFocus()
            }
            .onChange(of: checklists.count) { _, _ in
                if let selectedId, !checklists.contains(where: { $0.id == selectedId }) {
                    self.selectedId = checklists.first?.id
                }
            }
            .onChange(of: effectiveSelectedId) { _, _ in
                openItemId = nil
                rowSwipeActive = false
                // 切换清单时停止当前烟花，避免残留到另一套清单上
                stopFireworks()
                NotificationCenter.default.post(name: .collapseSwipeRows, object: nil)
            }
            .onDisappear {
                // 离开页面时彻底收掉烟花并清空状态，回来时不会再次播放
                stopFireworks()
                rowSwipeActive = false
            }
            .fullScreenCover(item: $captureRequest) { request in
                ChecklistCaptureFlow(checklistId: request.checklistId, startItemId: request.itemId)
            }
            .fullScreenCover(item: $viewingItem) { item in
                PhotoViewer(item: item)
                    .navigationTransition(.zoom(sourceID: item.id, in: photoNamespace))
            }
            .sheet(isPresented: $showAddSheet, onDismiss: {
                guard addingChecklist else { return }
                addingChecklist = false
                if let newest = checklists.last {
                    withAnimation(.snappy) {
                        selectedId = newest.id
                    }
                }
            }) {
                ChecklistEditorView(checklist: nil)
            }
        }
    }

    // MARK: - 顶部

    private var header: some View {
        PageTitle(title: "清单", subtitle: "每天自动重置，整套连续拍完就是全部完成")
    }

    private var selectorRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(checklists) { checklist in
                    let isSelected = currentChecklist?.id == checklist.id
                    let items = orderedItems(for: checklist)
                    let done = Queries.confirmedCount(for: checklist, items: items, confirmations: allConfirmations)
                    let finished = !items.isEmpty && done == items.count
                    Button {
                        Haptics.impact(.light)
                        withAnimation(.snappy) {
                            selectedId = checklist.id
                        }
                    } label: {
                        Group {
                            if isSelected {
                                checklistChipLabel(checklist, isSelected: true, finished: finished)
                                    .background(finished ? Color.green : checklistAccent, in: Capsule())
                            } else if finished {
                                checklistChipLabel(checklist, isSelected: false, finished: true)
                                    .background(Color.green.opacity(0.15), in: Capsule())
                            } else {
                                checklistChipLabel(checklist, isSelected: false, finished: false)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                        }
                        .overlay(
                            Capsule()
                                .stroke(
                                    isSelected
                                        ? Color.clear
                                        : (finished ? Color.green.opacity(0.55) : Color(.separator).opacity(0.5)),
                                    lineWidth: 1
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }

                Button {
                    Haptics.impact(.light)
                    addingChecklist = true
                    showAddSheet = true
                } label: {
                    Image(systemName: "plus")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(checklistAccentText)
                        .frame(width: 34, height: 34)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: Circle())
                .accessibilityLabel("新增清单")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 2)
        }
    }

    private func checklistChipLabel(_ checklist: Checklist, isSelected: Bool, finished: Bool) -> some View {
        HStack(spacing: 6) {
            Text(displayEmoji(checklist.emoji, name: checklist.name, fallback: "📋"))
            Text(checklist.name)
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(
            isSelected
                ? (finished ? Color.white : Color.contrastingText(on: checklistHex))
                : (finished ? Color.green : Color.primary)
        )
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    // MARK: - 清单内容

    private func checklistPage(_ checklist: Checklist) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                progressHeader(checklist)
                itemList(checklist)
            }
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 130)
        }
        .scrollIndicators(.hidden)
        .scrollDisabled(rowSwipeActive)
    }

    // MARK: - 进度

    private func progressHeader(_ checklist: Checklist) -> some View {
        let items = orderedItems(for: checklist)
        let done = Queries.confirmedCount(for: checklist, items: items, confirmations: allConfirmations)
        let total = items.count
        let allDone = total > 0 && done == total
        let existing = Queries.completion(for: checklist.id, on: Date(), in: completions)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(done)/\(total)")
                    .font(.system(.title, design: .rounded, weight: .bold).monospacedDigit())
                    .foregroundStyle(allDone ? Color.green : Color.primary)
                Text("已完成")
                    .font(.subheadline)
                    .foregroundStyle(allDone ? Color.green : Color.secondary)
                Spacer()
                if let existing {
                    Text("✓ 完成于 \(Fmt.time.string(from: existing.completedAt))")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.green)
                }
            }
            ProgressView(value: total == 0 ? 0 : Double(done) / Double(total))
                .tint((allDone || existing != nil) ? Color.green : checklistAccent)
        }
        .padding(16)
        .cardBackground(cornerRadius: 20)
    }

    // MARK: - 事项列表

    private func itemList(_ checklist: Checklist) -> some View {
        let items = orderedItems(for: checklist)
        return Group {
            if items.isEmpty {
                EmptyStateView(
                    systemImage: "checklist",
                    title: "这个清单还没有事项",
                    message: "到「设置 → 检查清单管理」里给「\(checklist.name)」添加事项吧。"
                )
                .cardBackground(cornerRadius: 20)
            } else {
                VStack(spacing: 10) {
                    ForEach(items) { item in
                        itemRow(item, checklist: checklist)
                    }
                }
            }
        }
    }

    private func itemRow(_ item: ChecklistItem, checklist: Checklist) -> some View {
        let record = Queries.todayConfirmation(for: item, in: allConfirmations)
        return Group {
            if let record {
                // 已完成事项：两段式左滑 —— 第一下滑出「重置」，再向左滑一下触发重置
                SwipeActionRow(
                    rowId: item.id,
                    openID: $openItemId,
                    actions: [
                        SwipeAction(title: "重置", systemImage: "arrow.uturn.backward", tint: .red) {
                            Haptics.impact(.medium)
                            ConfirmationActions.resetTodayConfirmation(for: item, context: modelContext)
                        }
                    ],
                    onDraggingChange: { active in
                        rowSwipeActive = active
                    }
                ) {
                    itemRowContent(item, record: record)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("\(item.name)，已确认")
                        .accessibilityHint("轻点缩略图查看大图；左滑可重置为未拍照")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction {
                            viewingItem = PhotoViewerItem(from: record)
                        }
                }
            } else {
                // 未确认事项：只有右侧「拍照确认」按钮可点，点行内其他区域不进入拍照
                itemRowContent(item, record: nil) {
                    Haptics.impact(.light)
                    captureRequest = ChecklistCaptureRequest(checklistId: checklist.id, itemId: item.id)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("\(item.name)，未确认")
            }
        }
    }

    /// 事项行内容（纯展示；未确认时仅右侧「拍照确认」按钮响应点击）
    private func itemRowContent(
        _ item: ChecklistItem,
        record: Confirmation?,
        onCapture: @escaping () -> Void = {}
    ) -> some View {
        HStack(spacing: 14) {
            thumbnail(for: item, record: record)

            VStack(alignment: .leading, spacing: 4) {
                Text(item.name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                if let record {
                    Text("已确认 \(Fmt.time.string(from: record.capturedAt))")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.green)
                } else {
                    Text("待确认")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 0)

            if record != nil {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.green)
            } else {
                Button(action: onCapture) {
                    Text("拍照确认")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(checklistAccentText)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(checklistAccent.opacity(0.18), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("拍照确认 \(item.name)")
                .accessibilityHint("轻点拍摄该事项")
            }
        }
        .padding(12)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .cardBackground(cornerRadius: 18)
    }

    @ViewBuilder
    private func thumbnail(for item: ChecklistItem, record: Confirmation?) -> some View {
        if let record {
            // 带右上角放大示意小图标，提示可点看大图；作为缩放转场的起点
            // 已完成事项只有点缩略图才看大图；行展开时禁用点击，让整行点击只负责收起
            RecordPhotoThumbnail(fileName: record.photoFileName, size: 56, cornerRadius: 14)
                .matchedTransitionSource(id: record.id, in: photoNamespace)
                .allowsHitTesting(openItemId == nil)
                .onTapGesture {
                    guard openItemId == nil else { return }
                    Haptics.impact(.light)
                    viewingItem = PhotoViewerItem(from: record)
                }
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(.tertiarySystemFill))
                Text(displayEmoji(item.emoji, name: item.name, fallback: "📌"))
                    .font(.title3)
            }
            .frame(width: 56, height: 56)
        }
    }

    // MARK: - 右下角按钮：未完成 → 连续拍照；已拍完未点完成 → 全部完成；点完消失

    @ViewBuilder
    private var bottomAction: some View {
        if let checklist = currentChecklist {
            let items = orderedItems(for: checklist)
            let done = Queries.confirmedCount(for: checklist, items: items, confirmations: allConfirmations)
            let total = items.count
            if total > 0 {
                if done == total {
                    // 当天已经点过「全部完成」就不再显示按钮
                    if Queries.completion(for: checklist.id, on: Date(), in: completions) == nil {
                        completeButton(checklist)
                    }
                } else {
                    captureFAB(checklist)
                }
            }
        }
    }

    private func captureFAB(_ checklist: Checklist) -> some View {
        Button {
            Haptics.impact(.light)
            captureRequest = ChecklistCaptureRequest(checklistId: checklist.id, itemId: nil)
        } label: {
            Image(systemName: "camera.fill")
                .font(.system(size: 23, weight: .semibold))
                .foregroundStyle(Color.contrastingText(on: checklistHex))
                .frame(width: 62, height: 62)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(checklistAccent).interactive(), in: Circle())
        .padding(.trailing, 22)
        .padding(.bottom, 18)
        .accessibilityLabel("连续拍照确认「\(checklist.name)」")
        .accessibilityHint("从头到尾拍完整套清单的未确认事项")
        .transition(.scale.combined(with: .opacity))
    }

    private func completeButton(_ checklist: Checklist) -> some View {
        Button {
            completeAll(checklist)
        } label: {
            Label("全部完成", systemImage: "checkmark.seal.fill")
                .font(.headline)
                .padding(.vertical, 4)
        }
        .buttonStyle(.glassProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .tint(.green)
        .padding(.trailing, 20)
        .padding(.bottom, 16)
        .accessibilityLabel("全部完成，完成\(checklist.name)")
        .accessibilityHint("在原界面上放一轮烟花")
        .transition(.scale.combined(with: .opacity))
    }

    private func completeAll(_ checklist: Checklist) {
        guard !isCompleting else { return }
        let items = orderedItems(for: checklist)
        guard !items.isEmpty else { return }
        let now = Date()
        let day = Calendar.current.startOfDay(for: now)
        // 当天已经点过「全部完成」就不再重复处理
        guard Queries.completion(for: checklist.id, on: now, in: completions) == nil else { return }
        isCompleting = true

        let completion = ChecklistCompletion(
            checklistId: checklist.id,
            checklistName: checklist.name,
            day: day,
            completedAt: now
        )
        modelContext.insert(completion)
        do {
            try modelContext.save()
        } catch {
            modelContext.delete(completion)
            isCompleting = false
            return
        }
        Haptics.success()

        // 只在按下「全部完成」按钮后播放一轮烟花，不弹完成摘要
        if UIAccessibility.isReduceMotionEnabled {
            isCompleting = false
            return
        }
        fireworksTask?.cancel()
        fireworksKey = UUID()
        withAnimation(.easeInOut(duration: 0.2)) {
            showFireworks = true
        }
        fireworksTask = Task {
            try? await Task.sleep(nanoseconds: 1_950_000_000)
            guard !Task.isCancelled else { return }
            showFireworks = false
            isCompleting = false
            fireworksTask = nil
        }
    }

    /// 立即停止并清除烟花状态（离开页面 / 切换清单时）
    private func stopFireworks() {
        fireworksTask?.cancel()
        fireworksTask = nil
        showFireworks = false
        isCompleting = false
    }

    // MARK: - 空状态

    private var emptyChecklists: some View {
        VStack(spacing: 16) {
            EmptyStateView(
                systemImage: "checklist",
                title: "还没有清单",
                message: "新建一套清单，比如「出门清单」「睡前清单」，再给它添加要确认的事项。"
            )
            Button {
                Haptics.impact(.light)
                addingChecklist = true
                showAddSheet = true
            } label: {
                Label("新建清单", systemImage: "plus")
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.top, 60)
    }

    // MARK: - 辅助

    private func orderedItems(for checklist: Checklist) -> [ChecklistItem] {
        allItems
            .filter { $0.checklistId == checklist.id }
            .sorted { $0.sortOrder < $1.sortOrder }
    }

    private func displayEmoji(_ emoji: String, name: String, fallback: String) -> String {
        emoji.isEmpty ? EmojiMatcher.match(name, fallback: fallback) : emoji
    }

    private func applyPendingFocus() {
        if let focusId = router.focusChecklistId, checklists.contains(where: { $0.id == focusId }) {
            selectedId = focusId
            router.focusChecklistId = nil
        }
    }
}
