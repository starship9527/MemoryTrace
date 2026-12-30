import Foundation
import SwiftData

/// 照片文件完整性检查与「用户手动触发」的缺图记录清理。
/// 注意：这里的所有删除方法都只会由用户明确点击后调用；App 启动时只做检测和提示，绝不自动删除记录。
enum PhotoHealth {
    /// 返回照片文件缺失的确认记录（保留原数组顺序）
    static func missingRecords(from records: [Confirmation]) -> [Confirmation] {
        records.filter { !PhotoStore.fileExists(named: $0.photoFileName) }
    }

    static func missingRecords(context: ModelContext) -> [Confirmation] {
        let records = (try? context.fetch(FetchDescriptor<Confirmation>())) ?? []
        return missingRecords(from: records)
    }

    /// 只删除照片文件缺失的记录（用户手动确认后调用）；复用正常删除逻辑，
    /// 清单来源的记录删除后对应事项会回到未确认。返回实际删除条数。
    @discardableResult
    static func deleteMissingRecords(_ records: [Confirmation], context: ModelContext) -> Int {
        let targets = records.filter { !PhotoStore.fileExists(named: $0.photoFileName) }
        guard !targets.isEmpty else { return 0 }
        for record in targets {
            ConfirmationActions.delete(record, context: context)
        }
        return targets.count
    }
}
