import UIKit
import ImageIO

/// 照片文件存储：统一保存在 Library/Application Support/Photos/（与 SwiftData 默认数据库同一容器区域）。
/// 不再兼容旧版 Documents/Photos 目录，读取、删除、导出和恢复都只针对这一处。
enum PhotoStore {
    private static let fileManager = FileManager.default
    private static let thumbnailCache = NSCache<NSString, UIImage>()
    /// 记录实际使用过的缩略图尺寸，删除照片时一并清掉对应缓存 key
    private static let cacheLock = NSLock()
    private static var cachedPixelSizes: Set<Int> = []

    /// 照片目录（与 SwiftData 默认库同属 Application Support）
    static var supportDirectory: URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Photos", isDirectory: true)
        ensureDirectory(dir)
        return dir
    }

    private static func ensureDirectory(_ dir: URL) {
        if !fileManager.fileExists(atPath: dir.path) {
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    static func primaryURL(for fileName: String) -> URL {
        supportDirectory.appendingPathComponent(fileName)
    }

    /// 返回实际存在的照片文件 URL，不存在返回 nil
    static func existingURL(for fileName: String) -> URL? {
        let url = primaryURL(for: fileName)
        return fileManager.fileExists(atPath: url.path) ? url : nil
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
        let candidate = primaryURL(for: fileName)
        if fileManager.fileExists(atPath: candidate.path) {
            try? fileManager.removeItem(at: candidate)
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
        let dir = supportDirectory
        if let contents = try? fileManager.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for file in contents {
                try? fileManager.removeItem(at: file)
            }
        }
    }

    /// 从备份目录拷贝照片进来（覆盖同名文件）
    static func copy(from source: URL, fileName: String) {
        let destination = primaryURL(for: fileName)
        try? fileManager.removeItem(at: destination)
        try? fileManager.copyItem(at: source, to: destination)
    }

    // MARK: - 备份恢复用的照片暂存 / 回滚（不直接删除原始文件）

    /// 把现有照片全部移动到临时回滚目录，返回该目录；
    /// 任何一个文件移动失败都会把已移动的文件搬回原位并返回 nil，保证原照片不被破坏。
    static func detachAllPhotosForRestore() -> URL? {
        let fm = fileManager
        let root = fm.temporaryDirectory.appendingPathComponent("memorytrace-restore-rollback-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
        } catch {
            return nil
        }
        let dir = supportDirectory
        guard fm.fileExists(atPath: dir.path) else { return root }
        let entries = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [])) ?? []
        var moved: [(original: URL, backup: URL)] = []
        for source in entries {
            let dest = root.appendingPathComponent(source.lastPathComponent)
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
        return root
    }

    /// 恢复失败时把之前移走的原照片搬回照片目录
    static func restoreDetachedPhotos(from root: URL) {
        let fm = fileManager
        guard let entries = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: []) else { return }
        let dir = supportDirectory
        for item in entries {
            let target = dir.appendingPathComponent(item.lastPathComponent)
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

    /// 诊断用：照片文件数
    static var primaryPhotoCount: Int {
        let names = (try? fileManager.contentsOfDirectory(atPath: supportDirectory.path)) ?? []
        return names.filter { !$0.hasPrefix(".") }.count
    }
}
