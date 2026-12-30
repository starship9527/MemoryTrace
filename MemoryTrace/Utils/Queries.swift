import Foundation

/// 对 SwiftData 数据做的常用查询（数据量小，统一在内存里过滤，逻辑直观好改）
enum Queries {
    /// 某一天的全部确认记录，按拍摄时间倒序
    static func confirmations(on day: Date, from all: [Confirmation], calendar: Calendar = .current) -> [Confirmation] {
        all.filter { calendar.isDate($0.capturedAt, inSameDayAs: day) }
            .sorted { $0.capturedAt > $1.capturedAt }
    }

    /// 某清单事项在指定日期（默认今天）是否已有确认记录
    static func todayConfirmation(
        for item: ChecklistItem,
        in all: [Confirmation],
        on day: Date = Date(),
        calendar: Calendar = .current
    ) -> Confirmation? {
        all.first { record in
            guard record.source == .checklist, record.checklistId == item.checklistId else { return false }
            guard calendar.isDate(record.capturedAt, inSameDayAs: day) else { return false }
            return record.checklistItemId == item.id || record.title == item.name
        }
    }

    /// 某清单当天已确认的事项数
    static func confirmedCount(
        for checklist: Checklist,
        items: [ChecklistItem],
        confirmations: [Confirmation],
        on day: Date = Date()
    ) -> Int {
        items.reduce(0) { partial, item in
            partial + (todayConfirmation(for: item, in: confirmations, on: day) == nil ? 0 : 1)
        }
    }

    /// 某清单在某天的「全部确认」完成记录
    static func completion(
        for checklistId: UUID,
        on day: Date,
        in completions: [ChecklistCompletion],
        calendar: Calendar = .current
    ) -> ChecklistCompletion? {
        completions.first { $0.checklistId == checklistId && calendar.isDate($0.day, inSameDayAs: day) }
    }
}
