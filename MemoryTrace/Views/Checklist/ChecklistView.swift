import SwiftUI
import SwiftData

/// 清单页的一次拍照目标（事项 + 所属清单）
struct CaptureTarget: Identifiable {
    let item: ChecklistItem
    let checklist: Checklist
    var id: UUID { item.id }
}

private enum ChecklistCaptureMode: Identifiable {
    case item(CaptureTarget)
    case free

    var id: String {
        switch self {
        case .item(let target): return target.id.uuidString
        case .free: return "free"
        }
    }
}

/// 清单页：顶部清单选择器、今日进度、逐项拍照确认；全部完成后右下浮出「全部确认」
struct ChecklistView: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Checklist.sortOrder) private var checklists: [Checklist]
    @Query(sort: \ChecklistItem.sortOrder) private var allItems: [ChecklistItem]
    @Query(sort: \Confirmation.capturedAt, order: .reverse) private var allConfirmations: [Confirmation]
    @Query private var completions: [ChecklistCompletion]

    @State private var selectedId: UUID?
    @State private var captureMode: ChecklistCaptureMode?
    @State private var summaryInfo: CompletionSummaryInfo?

    private var currentChecklist: Checklist? {
        if let selectedId, let match = checklists.first(where: { $0.id == selectedId }) {
            return match
        }
        return checklists.first
    }

    private var currentItems: [ChecklistItem] {
        guard let currentChecklist else { return [] }
        return allItems
            .filter { $0.checklistId == currentChecklist.id }
            .sorted { $0.sortOrder < $1.sortOrder }
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottomTrailing) {
                Color(.systemGroupedBackground)
                    .ignoresSafeArea()

                if checklists.isEmpty {
                    emptyChecklists
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            header
                            selectorRow
                            if let checklist = currentChecklist {
                                progressHeader(checklist)
                                itemList(checklist)
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 12)
                        .padding(.bottom, 130)
                    }

                    if let checklist = currentChecklist, shouldShowCompleteButton(checklist) {
                        completeAllButton(checklist)
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .onAppear {
                applyPendingFocus()
            }
            .onChange(of: router.focusChecklistId) { _, _ in
                applyPendingFocus()
            }
            .fullScreenCover(item: $captureMode) { mode in
                switch mode {
                case .item(let target):
                    ChecklistCaptureView(target: target)
                case .free:
                    ChecklistCaptureView(target: nil)
                }
            }
            .sheet(item: $summaryInfo) { info in
                CompletionSummaryView(info: info)
            }
        }
    }

    // MARK: - 顶部

    private var header: some View {
        PageTitle(title: "清单", subtitle: "每天自动重置，逐项拍照打勾")
    }

    private var selectorRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(checklists) { checklist in
                    let isSelected = currentChecklist?.id == checklist.id
                    Button {
                        Haptics.impact(.light)
                        withAnimation(.snappy) {
                            selectedId = checklist.id
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(checklist.emoji.isEmpty ? "📋" : checklist.emoji)
                            Text(checklist.name)
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(
                            isSelected ? Color(hex: checklist.colorHex) : Color(.secondarySystemGroupedBackground),
                            in: Capsule()
                        )
                        .overlay(
                            Capsule()
                                .stroke(isSelected ? Color.clear : Color(.separator).opacity(0.6), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 2)
        }
        .padding(.horizontal, -20)
    }

    // MARK: - 进度

    private func progressHeader(_ checklist: Checklist) -> some View {
        let items = currentItems
        let done = Queries.confirmedCount(for: checklist, items: items, confirmations: allConfirmations)
        let total = items.count
        let existing = Queries.completion(for: checklist.id, on: Date(), in: completions)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(done)/\(total)")
                    .font(.system(.title, design: .rounded, weight: .bold).monospacedDigit())
                Text("已完成")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                if let existing {
                    Text("✓ 完成于 \(Fmt.time.string(from: existing.completedAt))")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.green)
                }
            }
            ProgressView(value: total == 0 ? 0 : Double(done) / Double(total))
                .tint(existing == nil ? Color.blue : Color.green)
        }
        .padding(16)
        .cardBackground(cornerRadius: 20)
    }

    // MARK: - 事项列表

    private func itemList(_ checklist: Checklist) -> some View {
        let items = currentItems
        return Group {
            if items.isEmpty {
                EmptyStateView(
                    systemImage: "checklist",
                    title: "这个清单还没有事项",
                    message: "到「设置 → 清单管理」里给「\(checklist.name)」添加事项吧。"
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
        let statusText = record == nil ? "未确认" : "已确认"
        return Button {
            Haptics.impact(.light)
            captureMode = .item(CaptureTarget(item: item, checklist: checklist))
        } label: {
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
                    Text("拍照确认")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.blue)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Color.blue.opacity(0.12), in: Capsule())
                }
            }
            .padding(12)
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .cardBackground(cornerRadius: 18)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.name)，\(statusText)")
        .accessibilityHint(record == nil ? "轻点拍照确认" : "轻点重新拍照确认")
    }

    @ViewBuilder
    private func thumbnail(for item: ChecklistItem, record: Confirmation?) -> some View {
        if let record {
            PhotoThumbnail(fileName: record.photoFileName, size: 56, cornerRadius: 14)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(.tertiarySystemFill))
                if !item.emoji.isEmpty {
                    Text(item.emoji)
                        .font(.title3)
                } else {
                    Image(systemName: "camera")
                        .font(.system(size: 18, weight: .regular))
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(width: 56, height: 56)
        }
    }

    // MARK: - 全部确认

    private func shouldShowCompleteButton(_ checklist: Checklist) -> Bool {
        let items = currentItems
        guard !items.isEmpty else { return false }
        let done = Queries.confirmedCount(for: checklist, items: items, confirmations: allConfirmations)
        guard done == items.count else { return false }
        return Queries.completion(for: checklist.id, on: Date(), in: completions) == nil
    }

    private func completeAllButton(_ checklist: Checklist) -> some View {
        Button {
            completeAll(checklist)
        } label: {
            Label("全部确认", systemImage: "checkmark.seal.fill")
                .font(.headline)
                .padding(.vertical, 4)
        }
        .buttonStyle(.glassProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .tint(.green)
        .padding(.trailing, 20)
        .padding(.bottom, 16)
        .accessibilityLabel("全部确认，完成\(checklist.name)")
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func completeAll(_ checklist: Checklist) {
        let now = Date()
        let day = Calendar.current.startOfDay(for: now)

        let completion = ChecklistCompletion(
            checklistId: checklist.id,
            checklistName: checklist.name,
            day: day,
            completedAt: now
        )
        modelContext.insert(completion)
        try? modelContext.save()
        Haptics.success()

        let entries: [CompletionSummaryInfo.Entry] = currentItems.map { item in
            let record = Queries.todayConfirmation(for: item, in: allConfirmations)
            return CompletionSummaryInfo.Entry(
                id: item.id,
                name: item.name,
                emoji: item.emoji,
                photoFileName: record?.photoFileName,
                completedAt: record?.capturedAt
            )
        }
        withAnimation(.snappy) {
            summaryInfo = CompletionSummaryInfo(
                checklistId: checklist.id,
                checklistName: checklist.name,
                checklistEmoji: checklist.emoji,
                checklistColorHex: checklist.colorHex,
                completedAt: now,
                entries: entries
            )
        }
    }

    // MARK: - 空状态

    private var emptyChecklists: some View {
        VStack(spacing: 16) {
            EmptyStateView(
                systemImage: "checklist",
                title: "还没有清单",
                message: "到「设置 → 清单管理」里创建一套清单，比如「出门清单」「睡前清单」。"
            )
            Button("去设置创建") {
                router.selectedTab = .settings
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.top, 60)
    }

    private func applyPendingFocus() {
        if let focusId = router.focusChecklistId, checklists.contains(where: { $0.id == focusId }) {
            selectedId = focusId
            router.focusChecklistId = nil
        }
    }
}
