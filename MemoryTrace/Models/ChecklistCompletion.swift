import Foundation
import SwiftData

/// 清单在某一天「全部确认」的完成记录。checklistName 存快照，清单改名或删除后历史仍可读
@Model
final class ChecklistCompletion {
    var id: UUID = UUID()
    var checklistId: UUID = UUID()
    var checklistName: String = ""
    /// 所属自然日（当天 0 点）
    var day: Date = Date()
    var completedAt: Date = Date()

    init(id: UUID = UUID(), checklistId: UUID, checklistName: String, day: Date, completedAt: Date) {
        self.id = id
        self.checklistId = checklistId
        self.checklistName = checklistName
        self.day = day
        self.completedAt = completedAt
    }
}
