import UIKit
import ImageIO

/// 照片文件存储：原图放在 Documents/Photos/，数据库只记文件名
enum PhotoStore {
    private static let thumbnailCache = NSCache<NSString, UIImage>()
    /// 记录实际使用过的缩略图尺寸，删除照片时一并清掉对应缓存 key
    private static let cacheLock = NSLock()
    private static var cachedPixelSizes: Set<Int> = []

    static var directory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Photos", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    static func url(for fileName: String) -> URL {
        directory.appendingPathComponent(fileName)
    }

    /// 保存原图为 JPEG，返回文件名
    static func save(_ image: UIImage, quality: CGFloat = 0.86) throws -> String {
        guard let data = image.jpegData(compressionQuality: quality) else {
            throw NSError(domain: "MemoryTrace.PhotoStore", code: 1, userInfo: [NSLocalizedDescriptionKey: "照片编码失败"])
        }
        let fileName = UUID().uuidString + ".jpg"
        try data.write(to: url(for: fileName), options: .atomic)
        return fileName
    }

    /// 读取原图（全屏查看用）
    static func image(named fileName: String) -> UIImage? {
        UIImage(contentsOfFile: url(for: fileName).path)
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
        let fileURL = url(for: fileName)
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
        try? FileManager.default.removeItem(at: url(for: fileName))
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
        let fm = FileManager.default
        if let contents = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            for file in contents {
                try? fm.removeItem(at: file)
            }
        }
    }

    /// 从备份目录拷贝照片进来（覆盖同名文件）
    static func copy(from source: URL, fileName: String) {
        let destination = url(for: fileName)
        try? FileManager.default.removeItem(at: destination)
        try? FileManager.default.copyItem(at: source, to: destination)
    }
}
