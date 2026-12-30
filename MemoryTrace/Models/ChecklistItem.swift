import Foundation
import SwiftData

/// 清单里的单个事项。用 checklistId 关联所属清单，避免 SwiftData 反向关系的坑
@Model
final class ChecklistItem {
    var id: UUID = UUID()
    var checklistId: UUID = UUID()
    var name: String = ""
    var emoji: String = ""
    var sortOrder: Int = 0

    init(id: UUID = UUID(), checklistId: UUID, name: String, emoji: String = "", sortOrder: Int = 0) {
        self.id = id
        self.checklistId = checklistId
        self.name = name
        self.emoji = emoji
        self.sortOrder = sortOrder
    }
}
