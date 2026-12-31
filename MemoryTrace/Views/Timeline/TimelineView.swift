import SwiftUI
import SwiftData
import UIKit

/// 动态页：统计、月历、所选日期的完成卡片与确认记录（倒序，可搜索）
struct TimelinePageView: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage(AppSettings.accentColorKey) private var accentHex = ThemePalette.defaultAccentHex
    @Query(sort: \Confirmation.capturedAt, order: .reverse) private var allConfirmations: [Confirmation]
    @Query private var completions: [ChecklistCompletion]

    @State private var selectedDate: Date = Calendar.current.startOfDay(for: Date())
    @State private var displayedMonth: Date = {
        let cal = Calendar.current
        let comps = cal.dateComponents([.year, .month], from: Date())
        return cal.date(from: comps) ?? Date()
    }()
    @State private var searchText: String = ""
    @State private var viewingItem: PhotoViewerItem?
    @State private var openRecordId: UUID?
    @State private var renameTargetId: UUID?
    @State private var renameText = ""
    @State private var rowSwipeActive = false
    /// 是否跟随“今天”：用户没手动切到别的日期时，跨过 0 点自动把选中日期切到新的一天
    @State private var followToday = true
    @Namespace private var photoNamespace

    private var accent: Color { Color(hex: accentHex) }

    private var markedDays: Set<Date> {
        var set = Set<Date>()
        let cal = Calendar.current
        for record in allConfirmations {
            set.insert(cal.startOfDay(for: record.capturedAt))
        }
        for completion in completions {
            set.insert(cal.startOfDay(for: completion.day))
        }
        return set
    }

    private var dayRecords: [Confirmation] {
        let records = Queries.confirmations(on: selectedDate, from: allConfirmations)
        let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return records }
        return records.filter { $0.title.localizedCaseInsensitiveContains(keyword) }
    }

    private var dayCompletions: [ChecklistCompletion] {
        let cal = Calendar.current
        return completions
            .filter { cal.isDate($0.day, inSameDayAs: selectedDate) }
            .sorted { $0.completedAt < $1.completedAt }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color(.systemGroupedBackground)
                    .ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        PageTitle(title: "动态", subtitle: "回看每一天留下的凭证")
                        statsRow
                        calendarCard
                        completionSection
                        recordsSection
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                    .padding(.bottom, 120)
                }
                .scrollDisabled(rowSwipeActive)
            }
            .simultaneousGesture(
                TapGesture().onEnded {
                    // 点页面任意空白 / 其他区域都收起展开的左滑行
                    NotificationCenter.default.post(name: .collapseSwipeRows, object: nil)
                }
            )
            .toolbar(.hidden, for: .navigationBar)
            .onChange(of: searchText) { _, _ in
                // 搜索筛选掉展开中的行时先收起，避免筛选恢复后该行带着展开状态重新出现
                openRecordId = nil
            }
            .onChange(of: selectedDate) { _, newValue in
                followToday = Calendar.current.isDateInToday(newValue)
                openRecordId = nil
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                if followToday {
                    selectedDate = Calendar.current.startOfDay(for: Date())
                }
            }
            .onDisappear {
                openRecordId = nil
                rowSwipeActive = false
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

    // MARK: - 统计

    private var statsRow: some View {
        let cal = Calendar.current
        let now = Date()
        // 统计所有照片确认记录（随手拍 + 事项记录 + 清单事项拍照确认），按自然月 / 自然年计
        let monthCount = allConfirmations.reduce(0) { count, record in
            cal.isDate(record.capturedAt, equalTo: now, toGranularity: .month) ? count + 1 : count
        }
        let yearCount = allConfirmations.reduce(0) { count, record in
            cal.isDate(record.capturedAt, equalTo: now, toGranularity: .year) ? count + 1 : count
        }
        return HStack(spacing: 12) {
            statCard(title: "当月已确认", value: "\(monthCount) 次", systemImage: "calendar", tint: accent)
            statCard(title: "当年已确认", value: "\(yearCount) 次", systemImage: "calendar.circle.fill", tint: .orange)
        }
    }

    private func statCard(title: String, value: String, systemImage: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.title2.weight(.bold).monospacedDigit())
                .foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .cardBackground(cornerRadius: 20)
    }

    // MARK: - 月历

    private var calendarCard: some View {
        MonthCalendarView(
            selectedDate: $selectedDate,
            displayedMonth: $displayedMonth,
            markedDays: markedDays
        )
        .padding(16)
        .cardBackground(cornerRadius: 24)
    }

    // MARK: - 当天清单完成卡片

    @ViewBuilder
    private var completionSection: some View {
        if !dayCompletions.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(dayCompletions) { completion in
                    completionCard(completion)
                }
            }
        }
    }

    private func completionCard(_ completion: ChecklistCompletion) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.seal.fill")
                .font(.title3)
                .foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(completion.checklistName) 完成于 \(Fmt.time.string(from: completion.completedAt))")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("清单全部确认")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(
            Color.green.opacity(0.08),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.green.opacity(0.25), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
    }

    // MARK: - 所选日期的确认记录

    private var recordsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(selectedDayTitle)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(dayRecords.count) 条")
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 4)

            searchField

            if dayRecords.isEmpty {
                EmptyStateView(
                    systemImage: "photo.on.rectangle.angled",
                    title: "这一天没有记录",
                    message: "切换日期看看其他天，或者回到记录页拍一张。"
                )
                .cardBackground(cornerRadius: 20)
            } else {
                VStack(spacing: 10) {
                    ForEach(dayRecords) { record in
                        timelineRow(record)
                    }
                }
            }
        }
    }

    private var selectedDayTitle: String {
        let cal = Calendar.current
        if cal.isDate(selectedDate, inSameDayAs: Date()) {
            return "今天的记录"
        }
        return Fmt.monthDayWeekday.string(from: selectedDate) + "的记录"
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            TextField("在该日记录中搜索事项", text: $searchText)
                .font(.subheadline)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassEffect(.regular.interactive(), in: Capsule())
    }

    private func timelineRow(_ record: Confirmation) -> some View {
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
                RecordPhotoThumbnail(fileName: record.photoFileName, size: 54, cornerRadius: 13)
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
}
