import Foundation
import SwiftData

/// 备份与恢复：导出一个文件夹（backup.json + Photos/），恢复时用它覆盖全部数据
enum BackupService {
    struct BackupFile: Codable {
        var version: Int
        var exportedAt: Date
        var presets: [PresetDTO]
        var checklists: [ChecklistDTO]
        var items: [ItemDTO]
        var confirmations: [ConfirmationDTO]
        var completions: [CompletionDTO]
    }

    struct PresetDTO: Codable {
        var id: UUID
        var name: String
        var emoji: String
        var sortOrder: Int
    }

    struct ChecklistDTO: Codable {
        var id: UUID
        var name: String
        var emoji: String
        var colorHex: String
        var sortOrder: Int
    }

    struct ItemDTO: Codable {
        var id: UUID
        var checklistId: UUID
        var name: String
        var emoji: String
        var sortOrder: Int
    }

    struct ConfirmationDTO: Codable {
        var id: UUID
        var title: String
        var photoFileName: String
        var capturedAt: Date
        var source: String
        var checklistId: UUID?
        var checklistItemId: UUID?
    }

    struct CompletionDTO: Codable {
        var id: UUID
        var checklistId: UUID
        var checklistName: String
        var day: Date
        var completedAt: Date
    }

    // MARK: - 快照

    /// 把当前数据库内容整理成与备份相同的结构（用于导出，也用于恢复失败时回滚）
    static func snapshot(context: ModelContext) throws -> BackupFile {
        let presets = try context.fetch(FetchDescriptor<PresetItem>()).sorted { $0.sortOrder < $1.sortOrder }
        let checklists = try context.fetch(FetchDescriptor<Checklist>()).sorted { $0.sortOrder < $1.sortOrder }
        let items = try context.fetch(FetchDescriptor<ChecklistItem>()).sorted { $0.sortOrder < $1.sortOrder }
        let confirmations = try context.fetch(FetchDescriptor<Confirmation>()).sorted { $0.capturedAt < $1.capturedAt }
        let completions = try context.fetch(FetchDescriptor<ChecklistCompletion>()).sorted { $0.completedAt < $1.completedAt }

        return BackupFile(
            version: 1,
            exportedAt: Date(),
            presets: presets.map { PresetDTO(id: $0.id, name: $0.name, emoji: $0.emoji, sortOrder: $0.sortOrder) },
            checklists: checklists.map { ChecklistDTO(id: $0.id, name: $0.name, emoji: $0.emoji, colorHex: $0.colorHex, sortOrder: $0.sortOrder) },
            items: items.map { ItemDTO(id: $0.id, checklistId: $0.checklistId, name: $0.name, emoji: $0.emoji, sortOrder: $0.sortOrder) },
            confirmations: confirmations.map {
                ConfirmationDTO(
                    id: $0.id,
                    title: $0.title,
                    photoFileName: $0.photoFileName,
                    capturedAt: $0.capturedAt,
                    source: $0.sourceRaw,
                    checklistId: $0.checklistId,
                    checklistItemId: $0.checklistItemId
                )
            },
            completions: completions.map {
                CompletionDTO(
                    id: $0.id,
                    checklistId: $0.checklistId,
                    checklistName: $0.checklistName,
                    day: $0.day,
                    completedAt: $0.completedAt
                )
            }
        )
    }

    /// 把备份结构写回数据库（调用方负责保存 context）
    private static func insert(_ backup: BackupFile, into context: ModelContext) {
        for dto in backup.presets {
            context.insert(PresetItem(id: dto.id, name: dto.name, emoji: dto.emoji, sortOrder: dto.sortOrder))
        }
        for dto in backup.checklists {
            context.insert(Checklist(id: dto.id, name: dto.name, emoji: dto.emoji, colorHex: dto.colorHex, sortOrder: dto.sortOrder))
        }
        for dto in backup.items {
            context.insert(ChecklistItem(id: dto.id, checklistId: dto.checklistId, name: dto.name, emoji: dto.emoji, sortOrder: dto.sortOrder))
        }
        for dto in backup.confirmations {
            let confirmation = Confirmation(
                id: dto.id,
                title: dto.title,
                photoFileName: dto.photoFileName,
                capturedAt: dto.capturedAt,
                source: ConfirmationSource(rawValue: dto.source) ?? .record,
                checklistId: dto.checklistId,
                checklistItemId: dto.checklistItemId
            )
            context.insert(confirmation)
        }
        for dto in backup.completions {
            context.insert(ChecklistCompletion(
                id: dto.id,
                checklistId: dto.checklistId,
                checklistName: dto.checklistName,
                day: dto.day,
                completedAt: dto.completedAt
            ))
        }
    }

    // MARK: - 导出

    /// 导出全部数据到 Documents/Exports/记忆回溯备份-时间/，返回该文件夹 URL
    static func exportAll(context: ModelContext) throws -> URL {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let exportsRoot = docs.appendingPathComponent("Exports", isDirectory: true)
        let folder = exportsRoot.appendingPathComponent("记忆回溯备份-\(Fmt.fileStamp.string(from: Date()))", isDirectory: true)
        let photosFolder = folder.appendingPathComponent("Photos", isDirectory: true)
        try fm.createDirectory(at: photosFolder, withIntermediateDirectories: true)

        let backup = try snapshot(context: context)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(backup)
        try data.write(to: folder.appendingPathComponent("backup.json"), options: .atomic)

        for confirmation in backup.confirmations {
            // PhotoStore.url 会先找新目录再兼容旧目录，新旧位置的照片都能导出
            let source = PhotoStore.url(for: confirmation.photoFileName)
            let destination = photosFolder.appendingPathComponent(confirmation.photoFileName)
            if fm.fileExists(atPath: source.path), !fm.fileExists(atPath: destination.path) {
                try? fm.copyItem(at: source, to: destination)
            }
        }
        return folder
    }

    // MARK: - 恢复

    /// 用备份文件夹覆盖当前全部数据，返回恢复的确认记录条数。
    /// 恢复流程先校验并把备份照片拷贝到临时目录、再把现有照片移到临时回滚目录，
    /// 任意一步失败都会恢复原有数据库快照和原照片，不会留下半成品或丢原数据。
    static func restore(from folder: URL, context: ModelContext) throws -> Int {
        // 1. 读取并解码备份 JSON（失败直接抛出，原数据完全未动）
        let data = try Data(contentsOf: folder.appendingPathComponent("backup.json"))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let backup = try decoder.decode(BackupFile.self, from: data)

        let fm = FileManager.default
        let photosFolder = folder.appendingPathComponent("Photos", isDirectory: true)

        // 2. 把备份里的照片先拷贝到临时暂存目录，此阶段不改动任何现有数据库和照片
        let stagingRoot = fm.temporaryDirectory.appendingPathComponent("memorytrace-restore-staging-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stagingRoot) }
        var stagedPhotos: [String: URL] = [:]
        for dto in backup.confirmations where stagedPhotos[dto.photoFileName] == nil {
            let source = photosFolder.appendingPathComponent(dto.photoFileName)
            // 备份里本来就没有这张照片：允许恢复，记录保留，之后按缺图提示处理
            guard fm.fileExists(atPath: source.path) else { continue }
            let dest = stagingRoot.appendingPathComponent(dto.photoFileName)
            try fm.copyItem(at: source, to: dest)
            stagedPhotos[dto.photoFileName] = dest
        }

        // 3. 快照当前数据库，用于写回失败时回滚
        let previous = try snapshot(context: context)

        // 4. 现有照片整体移到临时回滚目录（不直接删除）；失败则保留原状并中止
        guard let rollbackRoot = PhotoStore.detachAllPhotosForRestore() else {
            throw NSError(
                domain: "MemoryTrace.Backup",
                code: 10,
                userInfo: [NSLocalizedDescriptionKey: "无法暂存当前照片，已放弃恢复并保留原有数据"]
            )
        }
        PhotoStore.deleteAll()

        do {
            try wipeDatabase(context: context)
            // 恢复的照片统一写入新目录 Application Support/Photos，文件名保持备份里的原文件名
            for (fileName, staged) in stagedPhotos {
                PhotoStore.copy(from: staged, fileName: fileName)
            }
            insert(backup, into: context)
            try context.save()
            PhotoStore.discardDetachedPhotos(at: rollbackRoot)
            return backup.confirmations.count
        } catch {
            // 回滚：清掉写入一半的数据与照片，恢复原数据库快照与原照片
            try? wipeDatabase(context: context)
            insert(previous, into: context)
            try? context.save()
            PhotoStore.deleteAll()
            PhotoStore.restoreDetachedPhotos(from: rollbackRoot)
            PhotoStore.discardDetachedPhotos(at: rollbackRoot)
            throw error
        }
    }

    // MARK: - 清空

    /// 只清空数据库记录并保存（不碰照片文件）
    private static func wipeDatabase(context: ModelContext) throws {
        for record in try context.fetch(FetchDescriptor<Confirmation>()) {
            context.delete(record)
        }
        for item in try context.fetch(FetchDescriptor<ChecklistItem>()) {
            context.delete(item)
        }
        for checklist in try context.fetch(FetchDescriptor<Checklist>()) {
            context.delete(checklist)
        }
        for preset in try context.fetch(FetchDescriptor<PresetItem>()) {
            context.delete(preset)
        }
        for completion in try context.fetch(FetchDescriptor<ChecklistCompletion>()) {
            context.delete(completion)
        }
        try context.save()
    }

    static func wipeAll(context: ModelContext) throws {
        try wipeDatabase(context: context)
        PhotoStore.deleteAll()
    }
}
