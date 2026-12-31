import SwiftUI
import SwiftData

/// 记录页：今日日期与进度、今日清单进度卡片、今日记录列表、右下角「随手拍」玻璃按钮（轻点直接随手拍）
struct RecordView: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Confirmation.capturedAt, order: .reverse) private var allConfirmations: [Confirmation]
    @Query(sort: \Checklist.sortOrder) private var checklists: [Checklist]
    @Query(sort: \ChecklistItem.sortOrder) private var allItems: [ChecklistItem]

    @AppStorage(AppSettings.accentColorKey) private var accentHex = ThemePalette.defaultAccentHex
    @State private var captureMode: RecordCaptureMode?
    @State private var viewingItem: PhotoViewerItem?
    @State private var openRecordId: UUID?
    @State private var renameTargetId: UUID?
    @State private var renameText = ""
    @State private var rowSwipeActive = false
    @Namespace private var photoNamespace

    private var accent: Color { Color(hex: accentHex) }

    private var todayRecords: [Confirmation] {
        Queries.confirmations(on: Date(), from: allConfirmations)
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottomTrailing) {
                Color(.systemGroupedBackground)
                    .ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        header
                        if !checklists.isEmpty {
                            checklistCard
                        }
                        recordsSection
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                    .padding(.bottom, 120)
                }
                .scrollDisabled(rowSwipeActive)

                captureButton
            }
            .simultaneousGesture(
                TapGesture().onEnded {
                    // 点页面任意空白 / 其他区域都收起展开的左滑行
                    NotificationCenter.default.post(name: .collapseSwipeRows, object: nil)
                }
            )
            .toolbar(.hidden, for: .navigationBar)
            .onDisappear {
                openRecordId = nil
                rowSwipeActive = false
            }
            .fullScreenCover(item: $captureMode) { mode in
                RecordCaptureFlow(initialMode: mode)
            }
            .fullScreenCover(item: $viewingItem) { item in
                PhotoViewer(item: item)
                    .navigationTransition(.zoom(sourceID: item.id, in: photoNamespace))
            }
            .alert("重命名记录", isPresented: renamePresented) {
                TextField("记录名称", text: $renameText)
                Button("取消", role: .cancel) {
                    renameTargetId = nil
                }
                Button("保存") {
                    commitRename()
                }
            }
        }
    }

    private var renamePresented: Binding<Bool> {
        Binding(
            get: { renameTargetId != nil },
            set: { isPresented in
                if !isPresented {
                    renameTargetId = nil
                }
            }
        )
    }

    // MARK: - 顶部日期与进度

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(Fmt.monthDayWeekday.string(from: Date()))
                .font(.system(.largeTitle, design: .rounded, weight: .bold))
            Text("今日已确认 \(todayRecords.count) 项")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 今日清单进度卡片

    private var checklistCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("今日清单")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                ForEach(checklists) { checklist in
                    checklistProgressRow(checklist)
                    if checklist.id != checklists.last?.id {
                        Divider()
                            .padding(.leading, 58)
                    }
                }
            }
            .padding(.vertical, 4)
            .cardBackground(cornerRadius: 22)
        }
    }

    private func checklistProgressRow(_ checklist: Checklist) -> some View {
        let items = allItems.filter { $0.checklistId == checklist.id }
        let done = Queries.confirmedCount(for: checklist, items: items, confirmations: allConfirmations)
        let total = items.count
        let finished = total > 0 && done == total

        return Button {
            Haptics.impact(.light)
            router.focusChecklistId = checklist.id
            router.selectedTab = .checklist
        } label: {
            HStack(spacing: 12) {
                Text(checklist.emoji.isEmpty ? "🗂️" : checklist.emoji)
                    .font(.title3)
                    .frame(width: 34, height: 34)
                    .background(accent.opacity(0.16), in: Circle())

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(checklist.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Spacer()
                        Text("\(done)/\(total)")
                            .font(.subheadline.weight(.medium).monospacedDigit())
                            .foregroundStyle(finished ? Color.green : Color.secondary)
                    }
                    ProgressView(value: total == 0 ? 0 : Double(done) / Double(total))
                        .tint(finished ? Color.green : accent)
                }

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(checklist.name)，已完成 \(done) 项，共 \(total) 项")
        .accessibilityHint("轻点前往清单页")
    }

    // MARK: - 今日记录

    private var recordsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("今日记录")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            if todayRecords.isEmpty {
                emptyCard
            } else {
                VStack(spacing: 10) {
                    ForEach(todayRecords) { record in
                        recordRow(record)
                    }
                }
            }
        }
    }

    private func recordRow(_ record: Confirmation) -> some View {
        SwipeActionRow(
            rowId: record.id,
            openID: $openRecordId,
            actions: [
                SwipeAction(title: "重命名", systemImage: "pencil", tint: .blue) {
                    renameText = record.title
                    renameTargetId = record.id
                },
                SwipeAction(title: "删除", systemImage: "trash", tint: .red) {
                    Haptics.impact(.medium)
                    ConfirmationActions.delete(record, context: modelContext)
                }
            ],
            onDraggingChange: { active in
                rowSwipeActive = active
            }
        ) {
            HStack(spacing: 14) {
                // 只有点缩略图才打开大图；点旁边空白不响应。行展开时让整行点击只负责收起
                RecordPhotoThumbnail(fileName: record.photoFileName, size: 58, cornerRadius: 14)
                    .matchedTransitionSource(id: record.id, in: photoNamespace)
                    .allowsHitTesting(openRecordId == nil)
                    .onTapGesture {
                        guard openRecordId == nil else { return }
                        viewingItem = PhotoViewerItem(from: record)
                    }

                VStack(alignment: .leading, spacing: 4) {
                    Text(record.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(Fmt.time.string(from: record.capturedAt))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(12)
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .cardBackground(cornerRadius: 18)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(record.title)，\(Fmt.time.string(from: record.capturedAt))")
            .accessibilityHint("轻点图片全屏查看；左滑可重命名或删除")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                viewingItem = PhotoViewerItem(from: record)
            }
        }
    }

    private func commitRename() {
        defer { renameTargetId = nil }
        guard let id = renameTargetId else { return }
        let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let record = allConfirmations.first(where: { $0.id == id }) else { return }
        ConfirmationActions.rename(record, to: trimmed, context: modelContext)
        Haptics.impact(.light)
    }

    private var emptyCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "camera.viewfinder")
                .font(.system(size: 38, weight: .light))
                .foregroundStyle(.tertiary)
            Text("今天还没有确认记录")
                .font(.headline)
                .foregroundStyle(.primary)
            Text("点右下角「随手拍」，拍一张照片\n就是一条可以回看的凭证")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .padding(.horizontal, 20)
        .cardBackground(cornerRadius: 22)
    }

    // MARK: - 右下角「随手拍」玻璃按钮（轻点直接随手拍，与清单页相机按钮样式一致）

    private var captureButton: some View {
        Button {
            Haptics.impact(.light)
            captureMode = .free
        } label: {
            Image(systemName: "camera.fill")
                .font(.system(size: 23, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 62, height: 62)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(accent).interactive(), in: Circle())
        .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
        .padding(.trailing, 22)
        .padding(.bottom, 18)
        .accessibilityLabel("随手拍")
        .accessibilityHint("轻点直接随手拍")
    }
}
