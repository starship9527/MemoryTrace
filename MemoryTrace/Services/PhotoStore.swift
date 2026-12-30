import UIKit
import ImageIO

/// 照片文件存储：
/// - 新位置：Library/Application Support/Photos/（与 SwiftData 默认数据库同一容器区域）
/// - 旧位置：Documents/Photos/（历史版本使用；读取仍兼容，并在启动后自动迁移）
/// 迁移只移动照片文件，不会删除任何 Confirmation 记录；某个文件迁移失败时保留原始文件。
enum PhotoStore {
    struct MigrationReport {
        var migratedCount: Int = 0
        var failedFileNames: [String] = []
    }

    private static let fileManager = FileManager.default
    private static let thumbnailCache = NSCache<NSString, UIImage>()
    /// 记录实际使用过的缩略图尺寸，删除照片时一并清掉对应缓存 key
    private static let cacheLock = NSLock()
    private static var cachedPixelSizes: Set<Int> = []
    private static let migrationLock = NSLock()
    private static var storedMigrationReport: MigrationReport?

    /// 新位置目录（与 SwiftData 默认库同属 Application Support）
    static var supportDirectory: URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Photos", isDirectory: true)
        ensureDirectory(dir)
        return dir
    }

    /// 旧位置目录（只读兼容用，不主动创建）
    static var legacyDirectory: URL {
        let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("Photos", isDirectory: true)
    }

    /// 兼容旧调用：新照片统一写入新位置
    static var directory: URL { supportDirectory }

    static var lastMigrationReport: MigrationReport? {
        migrationLock.lock()
        defer { migrationLock.unlock() }
        return storedMigrationReport
    }

    private static func ensureDirectory(_ dir: URL) {
        if !fileManager.fileExists(atPath: dir.path) {
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    static func primaryURL(for fileName: String) -> URL {
        supportDirectory.appendingPathComponent(fileName)
    }

    static func legacyURL(for fileName: String) -> URL {
        legacyDirectory.appendingPathComponent(fileName)
    }

    /// 读取时优先新位置，其次兼容旧位置；返回实际存在的文件 URL，都不存在返回 nil
    static func existingURL(for fileName: String) -> URL? {
        let primary = primaryURL(for: fileName)
        if fileManager.fileExists(atPath: primary.path) { return primary }
        let legacy = legacyURL(for: fileName)
        if fileManager.fileExists(atPath: legacy.path) { return legacy }
        return nil
    }

    /// 供导出等复用：文件存在则返回存在的路径，否则返回新位置路径
    static func url(for fileName: String) -> URL {
        existingURL(for: fileName) ?? primaryURL(for: fileName)
    }

    static func fileExists(named fileName: String) -> Bool {
        existingURL(for: fileName) != nil
    }

    /// 保存原图为 JPEG，返回文件名
    static func save(_ image: UIImage, quality: CGFloat = 0.86) throws -> String {
        guard let data = image.jpegData(compressionQuality: quality) else {
            throw NSError(domain: "MemoryTrace.PhotoStore", code: 1, userInfo: [NSLocalizedDescriptionKey: "照片编码失败"])
        }
        let fileName = UUID().uuidString + ".jpg"
        try data.write(to: primaryURL(for: fileName), options: .atomic)
        return fileName
    }

    /// 读取原图（全屏查看用）
    static func image(named fileName: String) -> UIImage? {
        guard let fileURL = existingURL(for: fileName) else { return nil }
        return UIImage(contentsOfFile: fileURL.path)
    }

    /// 缩略图：用 ImageIO 下采样，避免把整张原图读进内存（线程安全，可在后台线程调用）
    static func thumbnail(named fileName: String, maxPixel: Int = 240) -> UIImage? {
        let key = "\(fileName)-\(maxPixel)" as NSString
        cacheLock.lock()
        if let cached = thumbnailCache.object(forKey: key) {
            cacheLock.unlock()
            return cached
        }
        cachedPixelSizes.insert(maxPixel)
        cacheLock.unlock()
        guard let fileURL = existingURL(for: fileName) else { return nil }
        guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = UIImage(cgImage: cgImage)
        thumbnailCache.setObject(image, forKey: key)
        return image
    }

    static func delete(_ fileName: String) {
        for candidate in [primaryURL(for: fileName), legacyURL(for: fileName)] {
            if fileManager.fileExists(atPath: candidate.path) {
                try? fileManager.removeItem(at: candidate)
            }
        }
        cacheLock.lock()
        let sizes = cachedPixelSizes
        cacheLock.unlock()
        for size in sizes {
            thumbnailCache.removeObject(forKey: "\(fileName)-\(size)" as NSString)
        }
        thumbnailCache.removeObject(forKey: "\(fileName)-240" as NSString)
    }

    static func deleteAll() {
        thumbnailCache.removeAllObjects()
        for dir in [supportDirectory, legacyDirectory] {
            if let contents = try? fileManager.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                for file in contents {
                    try? fileManager.removeItem(at: file)
                }
            }
        }
    }

    /// 从备份目录拷贝照片进来（覆盖同名文件）
    static func copy(from source: URL, fileName: String) {
        let destination = primaryURL(for: fileName)
        try? fileManager.removeItem(at: destination)
        try? fileManager.removeItem(at: legacyURL(for: fileName))
        try? fileManager.copyItem(at: source, to: destination)
    }

    // MARK: - 备份恢复用的照片暂存 / 回滚（不直接删除原始文件）

    /// 把现有新旧两个目录里的全部照片移动到临时回滚目录，返回该目录；
    /// 任何一个文件移动失败都会把已移动的文件搬回原位并返回 nil，保证原照片不被破坏。
    static func detachAllPhotosForRestore() -> URL? {
        let fm = fileManager
        let root = fm.temporaryDirectory.appendingPathComponent("memorytrace-restore-rollback-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
        } catch {
            return nil
        }
        var moved: [(original: URL, backup: URL)] = []
        for (index, dir) in [supportDirectory, legacyDirectory].enumerated() {
            guard fm.fileExists(atPath: dir.path) else { continue }
            let entries = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [])) ?? []
            for source in entries {
                let dest = root.appendingPathComponent("\(index)-\(source.lastPathComponent)")
                do {
                    try fm.moveItem(at: source, to: dest)
                    moved.append((source, dest))
                } catch {
                    for item in moved.reversed() {
                        try? fm.moveItem(at: item.backup, to: item.original)
                    }
                    try? fm.removeItem(at: root)
                    return nil
                }
            }
        }
        return root
    }

    /// 恢复失败时把之前移走的原照片搬回原目录
    static func restoreDetachedPhotos(from root: URL) {
        let fm = fileManager
        guard let entries = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: []) else { return }
        let dirs = [supportDirectory, legacyDirectory]
        for item in entries {
            let name = item.lastPathComponent
            guard let dash = name.firstIndex(of: "-"),
                  let index = Int(name[name.startIndex..<dash]),
                  index >= 0, index < dirs.count else { continue }
            let originalName = String(name[name.index(after: dash)...])
            let target = dirs[index].appendingPathComponent(originalName)
            if fm.fileExists(atPath: target.path) {
                try? fm.removeItem(at: target)
            }
            try? fm.moveItem(at: item, to: target)
        }
    }

    /// 恢复成功后删除回滚目录里的旧照片
    static func discardDetachedPhotos(at root: URL) {
        try? fileManager.removeItem(at: root)
    }

    // MARK: - 旧照片迁移（只迁移照片文件，不删除任何记录；失败保留原始文件）

    /// 把 Documents/Photos 的照片搬到 Application Support/Photos。
    /// 只有在新位置文件与原始文件内容完全一致后，才会移除旧文件；任何失败都保留旧文件，
    /// 并且读取逻辑始终兼容旧路径，所以失败不会导致照片不可用。
    @discardableResult
    static func migrateLegacyPhotosIfNeeded() -> MigrationReport {
        let fm = fileManager
        let legacyDir = legacyDirectory
        let destDir = supportDirectory
        var report = MigrationReport()
        guard fm.fileExists(atPath: legacyDir.path) else {
            migrationLock.lock()
            storedMigrationReport = report
            migrationLock.unlock()
            return report
        }
        // 清理上一次迁移被强杀时残留的临时文件（它们只是未完成的拷贝，不是原照片）
        if let leftovers = try? fm.contentsOfDirectory(
            at: destDir,
            includingPropertiesForKeys: nil,
            options: []
        ) {
            for item in leftovers where item.lastPathComponent.hasPrefix(".migrating-") {
                try? fm.removeItem(at: item)
            }
        }

        let entries = (try? fm.contentsOfDirectory(
            at: legacyDir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        for source in entries {
            // 只迁移普通文件，目录 / 符号链接等原样保留，不参与迁移
            let isRegular = (try? source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
            guard isRegular else { continue }
            let name = source.lastPathComponent
            let dest = destDir.appendingPathComponent(name)
            var tempURL: URL?
            do {
                if fm.fileExists(atPath: dest.path) {
                    if fm.contentsEqual(atPath: source.path, andPath: dest.path) {
                        // 新位置已有完全相同的文件，移除旧副本
                        try fm.removeItem(at: source)
                        report.migratedCount += 1
                    } else {
                        // 新旧内容不一致：两边都保留，标记失败供诊断
                        report.failedFileNames.append(name)
                    }
                    continue
                }
                let temp = destDir.appendingPathComponent(".migrating-\(UUID().uuidString).tmp")
                tempURL = temp
                try fm.copyItem(at: source, to: temp)
                guard fm.contentsEqual(atPath: source.path, andPath: temp.path) else {
                    throw NSError(
                        domain: "MemoryTrace.PhotoStore",
                        code: 2,
                        userInfo: [NSLocalizedDescriptionKey: "迁移校验不一致"]
                    )
                }
                try fm.moveItem(at: temp, to: dest)
                tempURL = nil
                // 再次确认新位置文件与原始文件一致后，才移除原始文件
                if fm.contentsEqual(atPath: source.path, andPath: dest.path) {
                    try? fm.removeItem(at: source)
                    report.migratedCount += 1
                } else {
                    try? fm.removeItem(at: dest)
                    report.failedFileNames.append(name)
                }
            } catch {
                if let tempURL {
                    try? fm.removeItem(at: tempURL)
                }
                report.failedFileNames.append(name)
            }
        }

        // 旧目录空了才删除旧目录本身；有失败文件就保留目录
        if let remaining = try? fm.contentsOfDirectory(atPath: legacyDir.path), remaining.isEmpty {
            try? fm.removeItem(at: legacyDir)
        }
        migrationLock.lock()
        storedMigrationReport = report
        migrationLock.unlock()
        return report
    }

    /// 诊断用：新位置照片文件数
    static var primaryPhotoCount: Int {
        photoFileCount(in: supportDirectory)
    }

    /// 诊断用：旧位置照片文件数（0 表示没有待迁移文件）
    static var legacyPhotoCount: Int {
        guard fileManager.fileExists(atPath: legacyDirectory.path) else { return 0 }
        return photoFileCount(in: legacyDirectory)
    }

    private static func photoFileCount(in dir: URL) -> Int {
        let names = (try? fileManager.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.filter { !$0.hasPrefix(".") }.count
    }
}
