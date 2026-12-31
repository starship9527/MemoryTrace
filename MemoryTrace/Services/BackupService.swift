import Foundation
import SwiftData
import CryptoKit

/// 备份与恢复：
/// - 导出：单个 ZIP（manifest.json + records.json + Photos/），通过系统分享面板保存；
/// - 导入：支持新版 ZIP，也兼容旧版「backup.json + Photos」文件夹；
/// - 所有校验（结构、版本、JSON、数量、照片清单/大小/SHA-256）都在改动数据之前完成；
/// - 恢复写入阶段沿用「暂存照片 + 快照数据库 + 移走旧照片」的回滚机制，失败时恢复原数据与原照片。
enum BackupService {
    static let zipFormat = "memorytrace-backup-zip"
    static let currentFormatVersion = 2
    static let manifestFileName = "manifest.json"
    static let recordsFileName = "records.json"
    static let legacyFileName = "backup.json"
    static let photosFolderName = "Photos"

    enum BackupError: LocalizedError {
        case fileNotFound
        case unsupportedFile
        case invalidStructure(String)
        case unsupportedVersion(Int)
        case invalidManifest(String)
        case invalidPhotoName(String)
        case recordsIntegrityMismatch
        case countMismatch
        case photoFileMissing(String)
        case photoIntegrityMismatch(String)
        case restoreFailed(String)

        var errorDescription: String? {
            switch self {
            case .fileNotFound: return "找不到所选的备份文件"
            case .unsupportedFile: return "所选文件不是有效的 .zip 备份，请选择由本 App 导出的 .zip 备份文件"
            case .invalidStructure(let reason): return "备份结构不完整：\(reason)"
            case .unsupportedVersion(let version): return "不支持的备份版本：\(version)"
            case .invalidManifest(let reason): return "备份校验信息无效：\(reason)"
            case .invalidPhotoName(let name): return "备份包含不安全的照片文件名：\(name)"
            case .recordsIntegrityMismatch: return "records.json 校验失败，备份可能已损坏"
            case .countMismatch: return "备份记录数量与清单不一致，备份可能不完整"
            case .photoFileMissing(let name): return "备份缺少照片文件：\(name)"
            case .photoIntegrityMismatch(let name): return "照片校验失败（内容与清单不一致）：\(name)"
            case .restoreFailed(let reason): return "恢复失败，已保留原有数据：\(reason)"
            }
        }
    }

    struct BackupFile: Codable {
        var version: Int
        var exportedAt: Date
        var presets: [PresetDTO]
        var checklists: [ChecklistDTO]
        var items: [ItemDTO]
        var confirmations: [ConfirmationDTO]
        var completions: [CompletionDTO]
    }

    struct BackupManifest: Codable {
        var format: String
        var version: Int
        var exportedAt: Date
        var appVersion: String
        var appBuild: String
        var recordCount: Int
        var presetCount: Int
        var checklistCount: Int
        var itemCount: Int
        var completionCount: Int
        var recordsSHA256: String
        var photos: [BackupPhotoEntry]
        var missingPhotos: [String]
    }

    struct BackupPhotoEntry: Codable {
        var name: String
        var byteSize: Int
        var sha256: String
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

    /// 把当前数据库内容整理成与备份相同的结构（导出与恢复失败回滚共用）
    static func snapshot(context: ModelContext) throws -> BackupFile {
        let presets = try context.fetch(FetchDescriptor<PresetItem>()).sorted { $0.sortOrder < $1.sortOrder }
        let checklists = try context.fetch(FetchDescriptor<Checklist>()).sorted { $0.sortOrder < $1.sortOrder }
        let items = try context.fetch(FetchDescriptor<ChecklistItem>()).sorted { $0.sortOrder < $1.sortOrder }
        let confirmations = try context.fetch(FetchDescriptor<Confirmation>()).sorted { $0.capturedAt < $1.capturedAt }
        let completions = try context.fetch(FetchDescriptor<ChecklistCompletion>()).sorted { $0.completedAt < $1.completedAt }

        return BackupFile(
            version: currentFormatVersion,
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

    // MARK: - 导出（ZIP）

    /// 导出全部数据为单个 ZIP 文件，返回临时目录中的 ZIP URL，供系统分享面板保存。
    /// 目录结构：manifest.json + records.json + Photos/<原照片文件名>。
    static func exportBackup(context: ModelContext) throws -> URL {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("memorytrace-export-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let photosFolder = root.appendingPathComponent(photosFolderName, isDirectory: true)
        try fm.createDirectory(at: photosFolder, withIntermediateDirectories: true)

        let backup = try snapshot(context: context)

        var photoEntries: [BackupPhotoEntry] = []
        var missingPhotos: [String] = []
        var zipEntries: [ZipArchive.WriteEntry] = []
        var handled = Set<String>()
        for confirmation in backup.confirmations {
            let name = confirmation.photoFileName
            guard !handled.contains(name) else { continue }
            handled.insert(name)
            guard isSafePhotoFileName(name) else {
                // 非安全文件名不会触碰文件系统，按缺图登记
                if !name.isEmpty { missingPhotos.append(name) }
                continue
            }
            guard let source = PhotoStore.existingURL(for: name) else {
                missingPhotos.append(name)
                continue
            }
            let destination = photosFolder.appendingPathComponent(name)
            try fm.copyItem(at: source, to: destination)
            let attributes = try fm.attributesOfItem(atPath: destination.path)
            let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
            let hash = try sha256Hex(of: destination)
            photoEntries.append(BackupPhotoEntry(name: name, byteSize: size, sha256: hash))
            zipEntries.append(ZipArchive.WriteEntry(path: "\(photosFolderName)/\(name)", url: destination))
        }
        photoEntries.sort { $0.name < $1.name }
        missingPhotos.sort()

        let encoder = makeEncoder()
        let recordsData = try encoder.encode(backup)
        let recordsURL = root.appendingPathComponent(recordsFileName)
        try recordsData.write(to: recordsURL, options: .atomic)

        let manifest = BackupManifest(
            format: zipFormat,
            version: currentFormatVersion,
            exportedAt: backup.exportedAt,
            appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "",
            appBuild: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "",
            recordCount: backup.confirmations.count,
            presetCount: backup.presets.count,
            checklistCount: backup.checklists.count,
            itemCount: backup.items.count,
            completionCount: backup.completions.count,
            recordsSHA256: sha256Hex(data: recordsData),
            photos: photoEntries,
            missingPhotos: missingPhotos
        )
        let manifestData = try encoder.encode(manifest)
        let manifestURL = root.appendingPathComponent(manifestFileName)
        try manifestData.write(to: manifestURL, options: .atomic)

        let stamp = Fmt.fileStamp.string(from: Date())
        let zipURL = fm.temporaryDirectory.appendingPathComponent("记忆回溯备份-\(stamp).zip")
        if fm.fileExists(atPath: zipURL.path) {
            try? fm.removeItem(at: zipURL)
        }
        // 显式指定 ZIP 条目，不依赖目录遍历，确保 manifest / records / 照片一定被打包
        zipEntries.append(ZipArchive.WriteEntry(path: manifestFileName, url: manifestURL))
        zipEntries.append(ZipArchive.WriteEntry(path: recordsFileName, url: recordsURL))
        try ZipArchive.createZip(entries: zipEntries, to: zipURL)
        return zipURL
    }

    // MARK: - 导入入口（统一分发 ZIP / 旧版文件夹）

    /// 导入备份：支持新版 .zip 与旧版备份文件夹，返回恢复的确认记录条数
    static func importBackup(from url: URL, context: ModelContext) throws -> Int {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw BackupError.fileNotFound
        }
        if isDirectory.boolValue {
            return try restoreLegacyFolder(from: url, context: context)
        }
        if url.pathExtension.lowercased() == "zip" || looksLikeZip(url) {
            return try restoreZip(from: url, context: context)
        }
        throw BackupError.unsupportedFile
    }

    // MARK: - ZIP 恢复

    private static func restoreZip(from zipURL: URL, context: ModelContext) throws -> Int {
        let fm = FileManager.default
        let extracted = fm.temporaryDirectory.appendingPathComponent("memorytrace-import-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: extracted) }
        try fm.createDirectory(at: extracted, withIntermediateDirectories: true)
        let report = try ZipArchive.extract(zipURL, to: extracted)

        let root = try locateBackupRoot(in: extracted, report: report)
        let manifestURL = root.appendingPathComponent(manifestFileName)
        let recordsURL = root.appendingPathComponent(recordsFileName)
        let legacyURL = root.appendingPathComponent(legacyFileName)
        let photosFolder = root.appendingPathComponent(photosFolderName, isDirectory: true)

        if fm.fileExists(atPath: manifestURL.path) {
            // 新版 ZIP 格式
            guard fm.fileExists(atPath: recordsURL.path) else {
                throw BackupError.invalidStructure("缺少 records.json")
            }
            let manifest = try decode(BackupManifest.self, from: manifestURL)
            guard manifest.format == zipFormat else {
                throw BackupError.invalidManifest("格式标识不是 \(zipFormat)")
            }
            guard manifest.version == currentFormatVersion else {
                throw BackupError.unsupportedVersion(manifest.version)
            }
            let backup = try decode(BackupFile.self, from: recordsURL)
            guard backup.version >= 1, backup.version <= currentFormatVersion else {
                throw BackupError.unsupportedVersion(backup.version)
            }
            let recordsData = try Data(contentsOf: recordsURL)
            try validateZipBackup(backup: backup, manifest: manifest, recordsData: recordsData, photosFolder: photosFolder)
            return try performRestore(backup: backup, photosFolder: photosFolder, context: context)
        } else if fm.fileExists(atPath: legacyURL.path) {
            // 兼容：旧版备份文件夹打成 ZIP
            let backup = try decode(BackupFile.self, from: legacyURL)
            guard backup.version >= 1, backup.version <= currentFormatVersion else {
                throw BackupError.unsupportedVersion(backup.version)
            }
            return try performRestore(backup: backup, photosFolder: photosFolder, context: context)
        } else {
            throw BackupError.invalidStructure("ZIP 中没有 manifest.json 或 backup.json")
        }
    }

    /// 新版 ZIP 的完整校验：版本、JSON 哈希、记录数量、照片清单/大小/哈希、记录引用的照片均被登记
    private static func validateZipBackup(
        backup: BackupFile,
        manifest: BackupManifest,
        recordsData: Data,
        photosFolder: URL
    ) throws {
        guard sha256Hex(data: recordsData).lowercased() == manifest.recordsSHA256.lowercased() else {
            throw BackupError.recordsIntegrityMismatch
        }
        guard backup.confirmations.count == manifest.recordCount,
              backup.presets.count == manifest.presetCount,
              backup.checklists.count == manifest.checklistCount,
              backup.items.count == manifest.itemCount,
              backup.completions.count == manifest.completionCount else {
            throw BackupError.countMismatch
        }

        var listed = [String: BackupPhotoEntry]()
        for entry in manifest.photos {
            guard isSafePhotoFileName(entry.name) else {
                throw BackupError.invalidPhotoName(entry.name)
            }
            guard listed[entry.name] == nil else {
                throw BackupError.invalidManifest("照片清单存在重复文件：\(entry.name)")
            }
            guard entry.byteSize >= 0,
                  entry.sha256.count == 64,
                  entry.sha256.allSatisfy({ $0.isHexDigit }) else {
                throw BackupError.invalidManifest("照片校验信息无效：\(entry.name)")
            }
            listed[entry.name] = entry
        }

        var missing = Set<String>()
        for name in manifest.missingPhotos {
            guard isSafePhotoFileName(name) else {
                throw BackupError.invalidPhotoName(name)
            }
            guard listed[name] == nil else {
                throw BackupError.invalidManifest("照片同时出现在已导出与缺失清单中：\(name)")
            }
            guard missing.insert(name).inserted else {
                throw BackupError.invalidManifest("缺失照片清单存在重复项：\(name)")
            }
        }

        let fm = FileManager.default
        for entry in manifest.photos {
            let fileURL = photosFolder.appendingPathComponent(entry.name)
            guard fm.fileExists(atPath: fileURL.path) else {
                throw BackupError.photoFileMissing(entry.name)
            }
            let attributes = try fm.attributesOfItem(atPath: fileURL.path)
            let size = (attributes[.size] as? NSNumber)?.intValue ?? -1
            guard size == entry.byteSize else {
                throw BackupError.photoIntegrityMismatch(entry.name)
            }
            let hash = try sha256Hex(of: fileURL)
            guard hash.lowercased() == entry.sha256.lowercased() else {
                throw BackupError.photoIntegrityMismatch(entry.name)
            }
        }

        for name in missing {
            let fileURL = photosFolder.appendingPathComponent(name)
            if fm.fileExists(atPath: fileURL.path) {
                throw BackupError.invalidManifest("标记为缺失的照片却存在于压缩包中：\(name)")
            }
        }

        for confirmation in backup.confirmations {
            let name = confirmation.photoFileName
            if !isSafePhotoFileName(name) { continue }
            if listed[name] != nil || missing.contains(name) { continue }
            throw BackupError.invalidManifest("记录引用的照片未在清单中登记：\(name)")
        }
    }

    // MARK: - 旧版文件夹恢复（兼容）

    static func restoreLegacyFolder(from folder: URL, context: ModelContext) throws -> Int {
        let fm = FileManager.default
        let backupURL = folder.appendingPathComponent(legacyFileName)
        guard fm.fileExists(atPath: backupURL.path) else {
            throw BackupError.invalidStructure("文件夹中没有 backup.json")
        }
        let backup = try decode(BackupFile.self, from: backupURL)
        guard backup.version >= 1, backup.version <= currentFormatVersion else {
            throw BackupError.unsupportedVersion(backup.version)
        }
        let photosFolder = folder.appendingPathComponent(photosFolderName, isDirectory: true)
        return try performRestore(backup: backup, photosFolder: photosFolder, context: context)
    }

    // MARK: - 恢复核心（ZIP 与旧版文件夹共用）

    /// 用备份数据覆盖当前全部数据：先校验/暂存照片与快照数据库、移走旧照片，失败则回滚原数据与原照片
    private static func performRestore(backup: BackupFile, photosFolder: URL, context: ModelContext) throws -> Int {
        let fm = FileManager.default

        // 1. 把备份里的照片先拷贝到临时暂存目录，此阶段不改动任何现有数据库和照片
        let stagingRoot = fm.temporaryDirectory.appendingPathComponent("memorytrace-restore-staging-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stagingRoot) }
        var stagedPhotos: [String: URL] = [:]
        for dto in backup.confirmations where stagedPhotos[dto.photoFileName] == nil {
            // 文件名必须是单级普通文件名，避免旧备份中混入路径穿越
            guard isSafePhotoFileName(dto.photoFileName) else { continue }
            let source = photosFolder.appendingPathComponent(dto.photoFileName)
            // 备份里本来就没有这张照片：允许恢复，记录保留，之后按缺图提示处理
            guard fm.fileExists(atPath: source.path) else { continue }
            let dest = stagingRoot.appendingPathComponent(dto.photoFileName)
            try fm.copyItem(at: source, to: dest)
            stagedPhotos[dto.photoFileName] = dest
        }

        // 2. 快照当前数据库，用于写回失败时回滚
        let previous: BackupFile
        do {
            previous = try snapshot(context: context)
        } catch {
            throw BackupError.restoreFailed(error.localizedDescription)
        }

        // 3. 现有照片整体移到临时回滚目录（不直接删除）；失败则保留原状并中止
        guard let rollbackRoot = PhotoStore.detachAllPhotosForRestore() else {
            throw BackupError.restoreFailed("无法暂存当前照片，已保留原有数据")
        }
        PhotoStore.deleteAll()

        do {
            try wipeDatabase(context: context)
            // 恢复的照片统一写入新目录 Application Support/Photos，保留原文件名
            for (fileName, staged) in stagedPhotos {
                try PhotoStore.copy(from: staged, fileName: fileName)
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
            throw BackupError.restoreFailed(error.localizedDescription)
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
        resetSettings()
    }

    /// 清空数据时一并恢复默认设置并取消已排程的每日提醒，保证“清空全部数据”名副其实
    private static func resetSettings() {
        let defaults = UserDefaults.standard
        let keys = [
            AppSettings.watermarkKey,
            AppSettings.reminderEnabledKey,
            AppSettings.reminderMinutesKey,
            AppSettings.accentColorKey,
            AppSettings.checklistAccentKey,
            AppSettings.appearanceKey
        ]
        for key in keys {
            defaults.removeObject(forKey: key)
        }
        NotificationService.cancel()
    }

    // MARK: - 辅助

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    private static func decode<T: Decodable>(_ type: T.Type, from url: URL) throws -> T {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(type, from: data)
        } catch {
            throw BackupError.invalidStructure("\(url.lastPathComponent) 不是有效的 JSON：\(error.localizedDescription)")
        }
    }

    /// 定位解压后的备份根目录：允许文件直接在 ZIP 根目录、包在任意层级的文件夹里
    /// （部分压缩工具会保存完整路径或多包几层；不再限制层数），按目录层级从浅到深查找
    private static func locateBackupRoot(in extracted: URL, report: ZipArchive.ExtractionReport) throws -> URL {
        let fm = FileManager.default
        let primaryMarkers = [manifestFileName, legacyFileName]
        let secondaryMarkers = [recordsFileName]
        func contains(_ dir: URL, _ names: [String]) -> Bool {
            names.contains { fm.fileExists(atPath: dir.appendingPathComponent($0).path) }
        }

        var directories: [URL] = [extracted]
        if let enumerator = fm.enumerator(
            at: extracted,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let url as URL in enumerator {
                if url.lastPathComponent == "__MACOSX" {
                    enumerator.skipDescendants()
                    continue
                }
                if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    directories.append(url)
                }
            }
        }
        let ordered = directories.sorted {
            let lhs = $0.standardizedFileURL.pathComponents.count
            let rhs = $1.standardizedFileURL.pathComponents.count
            return lhs == rhs ? $0.path < $1.path : lhs < rhs
        }
        if let root = ordered.first(where: { contains($0, primaryMarkers) }) { return root }
        if let root = ordered.first(where: { contains($0, secondaryMarkers) }) { return root }

        // 搜集已解压出来的文件路径（报告里的只是部分，实际以目录扫描为准）
        let fm2 = FileManager.default
        var names: [String] = []
        var total = 0
        let rootPath = extracted.standardizedFileURL.path
        if let enumerator = fm2.enumerator(
            at: extracted,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let url as URL in enumerator {
                let values = try? url.resourceValues(forKeys: [.isRegularFileKey])
                guard values?.isRegularFile == true else { continue }
                total += 1
                if names.count < 8 {
                    let full = url.standardizedFileURL.path
                    let relative = full.hasPrefix(rootPath + "/") ? String(full.dropFirst(rootPath.count + 1)) : full
                    names.append(relative)
                }
            }
        }
        var detail: String
        if total > 0 {
            let more = total > names.count ? " 等共 \(total) 个文件" : ""
            detail = "压缩包内包含：\(names.joined(separator: "、"))\(more)。"
        } else {
            detail = "压缩包共 \(report.totalEntries) 个条目，没有可读取的文件"
            if report.skippedReasons.isEmpty {
                detail += "。"
            } else {
                detail += "，已跳过：\(report.skippedReasons.joined(separator: "；"))。"
            }
        }
        throw BackupError.invalidStructure(
            "ZIP 中没有找到备份文件（manifest.json / records.json / backup.json）。\(detail)"
        )
    }

    private static func looksLikeZip(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 4)) ?? Data()
        let bytes = [UInt8](head)
        return bytes.count == 4 && bytes[0] == 0x50 && bytes[1] == 0x4B
            && ((bytes[2] == 0x03 && bytes[3] == 0x04) || (bytes[2] == 0x05 && bytes[3] == 0x06))
    }

    /// 只允许单级普通文件名（照片文件名为 UUID.jpg 之类）
    private static func isSafePhotoFileName(_ name: String) -> Bool {
        guard !name.isEmpty, name != ".", name != "..", name.count <= 255 else { return false }
        guard !name.contains("/"), !name.contains("\\"), !name.contains("\0"), !name.contains(":") else { return false }
        return name == (name as NSString).lastPathComponent
    }

    private static func sha256Hex(data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func sha256Hex(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 256 * 1024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
