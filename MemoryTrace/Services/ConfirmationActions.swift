import Foundation
import SwiftData

/// 确认记录的重命名 / 删除（记录页、动态页、清单页共用）
enum ConfirmationActions {
    /// 重命名记录：只改这条记录的显示标题，不影响清单事项 / 预设名称
    static func rename(_ record: Confirmation, to rawTitle: String, context: ModelContext) {
        let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        record.title = title
        try? context.save()
    }

    /// 删除记录并删除照片文件；若它是清单事项的确认记录，对应清单当天已记的「全部完成」也一并回退
    static func delete(_ record: Confirmation, context: ModelContext) {
        let fileName = record.photoFileName
        let isChecklist = record.source == .checklist
        let checklistId = record.checklistId
        let day = record.capturedAt

        context.delete(record)
        if isChecklist, let checklistId {
            let completions = (try? context.fetch(FetchDescriptor<ChecklistCompletion>())) ?? []
            if let completion = Queries.completion(for: checklistId, on: day, in: completions) {
                context.delete(completion)
            }
        }
        do {
            try context.save()
            PhotoStore.delete(fileName)
        } catch {
            // 保存失败时撤销 context 里的删除，照片也保留，避免出现“记录还在但照片没了”
            context.rollback()
        }
    }

    /// 清单页把某个事项重置回「未拍照」：删掉今天这个事项的确认记录（连同照片）
    static func resetTodayConfirmation(for item: ChecklistItem, context: ModelContext) {
        let records = (try? context.fetch(FetchDescriptor<Confirmation>())) ?? []
        guard let record = Queries.todayConfirmation(for: item, in: records) else { return }
        delete(record, context: context)
    }
}
