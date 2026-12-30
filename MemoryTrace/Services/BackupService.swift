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

    // MARK: - 导出

    /// 导出全部数据到 Documents/Exports/记忆回溯备份-时间/，返回该文件夹 URL
    static func exportAll(context: ModelContext) throws -> URL {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let exportsRoot = docs.appendingPathComponent("Exports", isDirectory: true)
        let folder = exportsRoot.appendingPathComponent("记忆回溯备份-\(Fmt.fileStamp.string(from: Date()))", isDirectory: true)
        let photosFolder = folder.appendingPathComponent("Photos", isDirectory: true)
        try fm.createDirectory(at: photosFolder, withIntermediateDirectories: true)

        let presets = try context.fetch(FetchDescriptor<PresetItem>()).sorted { $0.sortOrder < $1.sortOrder }
        let checklists = try context.fetch(FetchDescriptor<Checklist>()).sorted { $0.sortOrder < $1.sortOrder }
        let items = try context.fetch(FetchDescriptor<ChecklistItem>()).sorted { $0.sortOrder < $1.sortOrder }
        let confirmations = try context.fetch(FetchDescriptor<Confirmation>()).sorted { $0.capturedAt < $1.capturedAt }
        let completions = try context.fetch(FetchDescriptor<ChecklistCompletion>()).sorted { $0.completedAt < $1.completedAt }

        let backup = BackupFile(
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

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(backup)
        try data.write(to: folder.appendingPathComponent("backup.json"), options: .atomic)

        for confirmation in confirmations {
            let source = PhotoStore.url(for: confirmation.photoFileName)
            let destination = photosFolder.appendingPathComponent(confirmation.photoFileName)
            if fm.fileExists(atPath: source.path), !fm.fileExists(atPath: destination.path) {
                try? fm.copyItem(at: source, to: destination)
            }
        }
        return folder
    }

    // MARK: - 恢复

    /// 用备份文件夹覆盖当前全部数据，返回恢复的确认记录条数
    static func restore(from folder: URL, context: ModelContext) throws -> Int {
        let data = try Data(contentsOf: folder.appendingPathComponent("backup.json"))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let backup = try decoder.decode(BackupFile.self, from: data)

        try wipeAll(context: context)

        let fm = FileManager.default
        let photosFolder = folder.appendingPathComponent("Photos", isDirectory: true)
        for dto in backup.confirmations {
            let source = photosFolder.appendingPathComponent(dto.photoFileName)
            if fm.fileExists(atPath: source.path) {
                PhotoStore.copy(from: source, fileName: dto.photoFileName)
            }
        }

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
        try context.save()
        return backup.confirmations.count
    }

    // MARK: - 清空

    static func wipeAll(context: ModelContext) throws {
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
        PhotoStore.deleteAll()
    }
}
