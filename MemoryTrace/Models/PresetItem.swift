import Foundation
import SwiftData

/// 预设事项：记录页拍照后快捷选择的事项名称
@Model
final class PresetItem {
    var id: UUID = UUID()
    var name: String = ""
    var emoji: String = ""
    var sortOrder: Int = 0

    init(id: UUID = UUID(), name: String, emoji: String = "", sortOrder: Int = 0) {
        self.id = id
        self.name = name
        self.emoji = emoji
        self.sortOrder = sortOrder
    }
}
