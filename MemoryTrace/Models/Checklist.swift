import Foundation
import SwiftData

/// 清单：一套可以逐项拍照确认的事项集合（如「出门清单」「睡前清单」）
@Model
final class Checklist {
    var id: UUID = UUID()
    var name: String = ""
    var emoji: String = ""
    var colorHex: String = "#0A84FF"
    var sortOrder: Int = 0

    init(id: UUID = UUID(), name: String, emoji: String = "", colorHex: String = "#0A84FF", sortOrder: Int = 0) {
        self.id = id
        self.name = name
        self.emoji = emoji
        self.colorHex = colorHex
        self.sortOrder = sortOrder
    }
}
