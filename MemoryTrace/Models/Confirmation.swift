import Foundation
import SwiftData

/// 确认记录的来源
enum ConfirmationSource: String, Codable {
    /// 记录页自由拍照
    case record
    /// 清单页按事项拍照确认
    case checklist
}

/// 一条确认记录：一张照片 + 事项名 + 拍摄时间。
/// 清单项的「今天是否完成」不单独存状态，而是按 日期 + 清单 + 事项 查询是否存在本记录，
/// 所以跨过 0 点后自然显示为未完成，无需定时器重置。
@Model
final class Confirmation {
    var id: UUID = UUID()
    var title: String = ""
    /// 照片文件名，原图保存在 Library/Application Support/Photos/ 下
    var photoFileName: String = ""
    var capturedAt: Date = Date()
    /// 用字符串存来源，避免 SwiftData 谓词对枚举支持不一致
    var sourceRaw: String = ConfirmationSource.record.rawValue
    var checklistId: UUID?
    var checklistItemId: UUID?

    var source: ConfirmationSource {
        get { ConfirmationSource(rawValue: sourceRaw) ?? .record }
        set { sourceRaw = newValue.rawValue }
    }

    init(
        id: UUID = UUID(),
        title: String,
        photoFileName: String,
        capturedAt: Date = Date(),
        source: ConfirmationSource = .record,
        checklistId: UUID? = nil,
        checklistItemId: UUID? = nil
    ) {
        self.id = id
        self.title = title
        self.photoFileName = photoFileName
        self.capturedAt = capturedAt
        self.sourceRaw = source.rawValue
        self.checklistId = checklistId
        self.checklistItemId = checklistItemId
    }
}
