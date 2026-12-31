import Foundation
import Compression

/// 极简 ZIP 读写：无第三方依赖，仅使用系统 Foundation + Compression。
/// - 写入：STORE（不压缩，照片本身已是 JPEG），标准 ZIP 结构，所有 ZIP 工具和 iOS「文件」均可解压；
/// - 读取：支持 STORE 与 DEFLATE，带 CRC32 校验，跳过不安全的条目，兼容常见压缩工具写出的
///   盘符路径 / 绝对路径 / 反斜杠 / `./` / 系统附加文件 / 错误目录位 / 错误条目数。
enum ZipArchive {
    enum ZipError: LocalizedError {
        case invalidArchive(String)
        case writeFailed(String)
        case tooManyEntries
        case entryTooLarge(String)
        case archiveTooLarge
        case unsupportedCompression(UInt16)
        case encryptedEntry(String)
        case pathTraversal(String)
        case duplicateEntry(String)
        case unsupportedEntryType(String)
        case crcMismatch(String)
        case decompressionFailed(String)
        case entryNotFound

        var errorDescription: String? {
            switch self {
            case .invalidArchive(let reason): return "ZIP 文件无效：\(reason)"
            case .writeFailed(let reason): return "ZIP 写入失败：\(reason)"
            case .tooManyEntries: return "ZIP 内文件数量过多"
            case .entryTooLarge(let name): return "ZIP 内文件过大：\(name)"
            case .archiveTooLarge: return "ZIP 解压后总大小超出限制"
            case .unsupportedCompression(let method): return "不支持的 ZIP 压缩方式（\(method)）"
            case .encryptedEntry(let name): return "不支持加密的 ZIP 条目：\(name)"
            case .pathTraversal(let name): return "ZIP 包含不安全的文件路径：\(name)"
            case .duplicateEntry(let name): return "ZIP 包含重复文件：\(name)"
            case .unsupportedEntryType(let name): return "ZIP 包含不支持的文件类型：\(name)"
            case .crcMismatch(let name): return "ZIP 文件校验失败：\(name)"
            case .decompressionFailed(let name): return "ZIP 解压失败：\(name)"
            case .entryNotFound: return "ZIP 中没有找到目标文件"
            }
        }
    }

    struct WriteEntry {
        /// ZIP 内的相对路径，例如 manifest.json、Photos/xxx.jpg
        let path: String
        /// 磁盘上的源文件
        let url: URL
    }

    /// 解压结果统计，供上层在找不到备份文件时给出可排查的错误信息
    struct ExtractionReport {
        var totalEntries: Int
        var extractedFiles: [String]
        var skippedReasons: [String]
    }

    private static let maxEntryCount = 10_000
    private static let maxEntrySize: UInt64 = 512 * 1024 * 1024
    private static let maxTotalSize: UInt64 = 4 * 1024 * 1024 * 1024
    private static let utf8Flag: UInt16 = 0x0800

    // MARK: - 写入

    /// 按显式文件列表打成一个标准 ZIP。导出备份使用这个入口，不依赖目录遍历，路径与条目完全确定。
    static func createZip(entries: [WriteEntry], to destination: URL) throws {
        let fm = FileManager.default
        var normalized: [(path: String, url: URL)] = []
        for entry in entries {
            guard let path = normalizedZipPath(entry.path) else {
                throw ZipError.writeFailed("文件名无效：\(entry.path)")
            }
            normalized.append((path, entry.url))
        }
        normalized.sort { $0.path < $1.path }
        guard normalized.count <= maxEntryCount, normalized.count <= Int(UInt16.max) else {
            throw ZipError.tooManyEntries
        }

        var totalSize: UInt64 = 0
        for entry in normalized {
            let attributes = (try? fm.attributesOfItem(atPath: entry.url.path)) ?? [:]
            let size = (attributes[.size] as? NSNumber)?.uint64Value ?? 0
            totalSize += size
        }
        guard totalSize <= UInt64(UInt32.max) else {
            throw ZipError.archiveTooLarge
        }

        if fm.fileExists(atPath: destination.path) {
            try? fm.removeItem(at: destination)
        }
        guard fm.createFile(atPath: destination.path, contents: nil) else {
            throw ZipError.writeFailed("无法创建 ZIP 文件")
        }
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }

        let (dosTime, dosDate) = dosDateTime(Date())
        var offset: UInt64 = 0
        var centralDirectory = Data()

        for entry in normalized {
            let nameData = Data(entry.path.utf8)
            guard nameData.count <= Int(UInt16.max) else {
                throw ZipError.writeFailed("文件名过长")
            }
            let (crc, size) = try crc32AndSize(of: entry.url)
            guard size <= UInt64(UInt32.max) else {
                throw ZipError.entryTooLarge(entry.path)
            }
            let localOffset = offset

            var localHeader = Data()
            localHeader.appendLE32(0x04034b50)
            localHeader.appendLE16(20)              // version needed
            localHeader.appendLE16(utf8Flag)
            localHeader.appendLE16(0)               // method: store
            localHeader.appendLE16(dosTime)
            localHeader.appendLE16(dosDate)
            localHeader.appendLE32(crc)
            localHeader.appendLE32(UInt32(size))
            localHeader.appendLE32(UInt32(size))
            localHeader.appendLE16(UInt16(nameData.count))
            localHeader.appendLE16(0)               // extra length
            localHeader.append(nameData)
            try output.write(contentsOf: localHeader)
            offset += UInt64(localHeader.count)

            let input = try FileHandle(forReadingFrom: entry.url)
            defer { try? input.close() }
            while true {
                let chunk = try input.read(upToCount: 256 * 1024) ?? Data()
                if chunk.isEmpty { break }
                try output.write(contentsOf: chunk)
                offset += UInt64(chunk.count)
            }

            var cd = Data()
            cd.appendLE32(0x02014b50)
            cd.appendLE16(20)                       // version made by
            cd.appendLE16(20)                       // version needed
            cd.appendLE16(utf8Flag)
            cd.appendLE16(0)                        // method: store
            cd.appendLE16(dosTime)
            cd.appendLE16(dosDate)
            cd.appendLE32(crc)
            cd.appendLE32(UInt32(size))
            cd.appendLE32(UInt32(size))
            cd.appendLE16(UInt16(nameData.count))
            cd.appendLE16(0)                        // extra
            cd.appendLE16(0)                        // comment
            cd.appendLE16(0)                        // disk start
            cd.appendLE16(0)                        // internal attrs
            cd.appendLE32(0)                        // external attrs
            cd.appendLE32(UInt32(localOffset))
            cd.append(nameData)
            centralDirectory.append(cd)
        }

        guard offset <= UInt64(UInt32.max), UInt64(centralDirectory.count) <= UInt64(UInt32.max) else {
            throw ZipError.archiveTooLarge
        }
        let cdOffset = UInt32(offset)
        try output.write(contentsOf: centralDirectory)

        var end = Data()
        end.appendLE32(0x06054b50)
        end.appendLE16(0)                           // disk number
        end.appendLE16(0)                           // disk with central directory
        end.appendLE16(UInt16(normalized.count))
        end.appendLE16(UInt16(normalized.count))
        end.appendLE32(UInt32(centralDirectory.count))
        end.appendLE32(cdOffset)
        end.appendLE16(0)                           // comment length
        try output.write(contentsOf: end)
    }

    /// 把目录下的所有普通文件打成一个标准 ZIP（文件位于压缩包根目录下，使用相对路径）
    static func createZip(fromDirectory root: URL, to destination: URL) throws {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            throw ZipError.writeFailed("无法读取导出目录")
        }
        let rootComponents = root.standardizedFileURL.pathComponents
        var entries: [WriteEntry] = []
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values?.isSymbolicLink != true, values?.isRegularFile == true else { continue }
            let fullComponents = url.standardizedFileURL.pathComponents
            guard fullComponents.count > rootComponents.count,
                  Array(fullComponents.prefix(rootComponents.count)) == rootComponents else { continue }
            let relative = fullComponents.dropFirst(rootComponents.count).joined(separator: "/")
            guard normalizedZipPath(relative) != nil else { continue }
            entries.append(WriteEntry(path: relative, url: url))
        }
        try createZip(entries: entries, to: destination)
    }

    // MARK: - 读取 / 解压

    private struct CentralEntry {
        let rawName: String
        let versionMadeBy: UInt16
        let flags: UInt16
        let method: UInt16
        let crc: UInt32
        let compSize: UInt32
        let uncompSize: UInt32
        let localOffset: UInt32
        let externalAttrs: UInt32
    }

    /// 安全解压到空的临时目录：只写入位于目标目录内的普通文件，跳过不安全的条目
    @discardableResult
    static func extract(_ zipURL: URL, to destination: URL) throws -> ExtractionReport {
        let fm = FileManager.default
        let data = try Data(contentsOf: zipURL, options: [.mappedIfSafe])
        guard data.count >= 22 else {
            throw ZipError.invalidArchive("文件过小")
        }

        // 定位 End of Central Directory（允许末尾有注释，最多 65535 字节）
        var eocdOffset: Int?
        let minOffset = max(0, data.count - 22 - Int(UInt16.max))
        var scan = data.count - 22
        while scan >= minOffset {
            if (readLE32(data, scan) ?? 0) == 0x06054b50 {
                let commentLength = Int(readLE16(data, scan + 20) ?? 0)
                if scan + 22 + commentLength == data.count {
                    eocdOffset = scan
                    break
                }
            }
            scan -= 1
        }
        guard let eocd = eocdOffset else {
            throw ZipError.invalidArchive("找不到中央目录")
        }
        guard let diskNumber = readLE16(data, eocd + 4),
              let cdDisk = readLE16(data, eocd + 6),
              diskNumber == 0, cdDisk == 0 else {
            throw ZipError.invalidArchive("不支持分卷 ZIP")
        }
        guard let entriesOnDisk = readLE16(data, eocd + 8),
              let totalEntries = readLE16(data, eocd + 10),
              entriesOnDisk == totalEntries else {
            throw ZipError.invalidArchive("不支持分卷 ZIP")
        }
        guard let cdSize32 = readLE32(data, eocd + 12),
              let cdOffset32 = readLE32(data, eocd + 16) else {
            throw ZipError.invalidArchive("中央目录信息不完整")
        }
        guard cdSize32 != 0xFFFF_FFFF, cdOffset32 != 0xFFFF_FFFF else {
            throw ZipError.invalidArchive("暂不支持 ZIP64 格式")
        }
        guard Int(totalEntries) <= maxEntryCount else {
            throw ZipError.tooManyEntries
        }
        let cdOffset = Int(cdOffset32)
        let cdSize = Int(cdSize32)
        let cdEnd = cdOffset + cdSize
        guard cdOffset >= 0, cdSize >= 0, cdEnd <= eocd else {
            throw ZipError.invalidArchive("中央目录位置无效")
        }

        // 1. 先完整解析中央目录
        var entries: [CentralEntry] = []
        var cursor = cdOffset
        let declaredEntries = Int(totalEntries)
        // 个别压缩工具会写错条目数（例如写 0）；此时解析到中央目录结束为止
        while entries.count < declaredEntries || (declaredEntries == 0 && cursor < cdEnd) {
            if cursor >= cdEnd {
                if declaredEntries > 0 { throw ZipError.invalidArchive("中央目录条目损坏") }
                break
            }
            guard entries.count < maxEntryCount else { throw ZipError.tooManyEntries }
            guard cursor + 46 <= cdEnd, (readLE32(data, cursor) ?? 0) == 0x02014b50 else {
                if declaredEntries == 0 { break }
                throw ZipError.invalidArchive("中央目录条目损坏")
            }
            guard let versionMadeBy = readLE16(data, cursor + 4),
                  let flags = readLE16(data, cursor + 8),
                  let method = readLE16(data, cursor + 10),
                  let crc = readLE32(data, cursor + 16),
                  let compSize = readLE32(data, cursor + 20),
                  let uncompSize = readLE32(data, cursor + 24),
                  let nameLength = readLE16(data, cursor + 28),
                  let extraLength = readLE16(data, cursor + 30),
                  let commentLength = readLE16(data, cursor + 32),
                  let externalAttrs = readLE32(data, cursor + 38),
                  let localOffset = readLE32(data, cursor + 42) else {
                throw ZipError.invalidArchive("中央目录字段不完整")
            }
            guard compSize != 0xFFFF_FFFF, uncompSize != 0xFFFF_FFFF, localOffset != 0xFFFF_FFFF else {
                throw ZipError.invalidArchive("暂不支持 ZIP64 格式")
            }
            let nameStart = cursor + 46
            let next = nameStart + Int(nameLength) + Int(extraLength) + Int(commentLength)
            guard next <= cdEnd else {
                throw ZipError.invalidArchive("条目标识越界")
            }
            let nameData = data.subdata(in: nameStart..<(nameStart + Int(nameLength)))
            let rawName = String(data: nameData, encoding: .utf8)
                ?? String(data: nameData, encoding: .isoLatin1)
                ?? ""
            entries.append(CentralEntry(
                rawName: rawName,
                versionMadeBy: versionMadeBy,
                flags: flags,
                method: method,
                crc: crc,
                compSize: compSize,
                uncompSize: uncompSize,
                localOffset: localOffset,
                externalAttrs: externalAttrs
            ))
            cursor = next
        }

        // 2. 逐条解压写入
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        let baseURL = destination.standardizedFileURL
        let destComponents = baseURL.pathComponents
        var report = ExtractionReport(totalEntries: entries.count, extractedFiles: [], skippedReasons: [])
        var seenPaths = Set<String>()
        var totalUncompressed: UInt64 = 0
        func noteSkip(_ reason: String, _ name: String) {
            if report.skippedReasons.count < 16 {
                report.skippedReasons.append("\(reason)：\(name.isEmpty ? "（空文件名）" : name)")
            }
        }

        for entry in entries {
            let rawName = entry.rawName
            let uncompressedSize = UInt64(entry.uncompSize)
            let unixType = (entry.externalAttrs >> 16) & 0xF000
            let isUnixFile = entry.versionMadeBy >> 8 == 3
            let endsWithSlash = rawName.hasSuffix("/")
            let markedDirectory = (entry.externalAttrs & 0x10) != 0 || (isUnixFile && unixType == 0x4000)
            // 只有「名字以 / 结尾」或「标记为目录且内容为 0」才算目录，避免把带目录位的普通文件误跳过
            let isDirectory = endsWithSlash || (markedDirectory && uncompressedSize == 0)

            // 不安全的条目直接跳过、绝不写入磁盘（防路径穿越）；
            // `./`、反斜杠、盘符、绝对路径等无害写法会被规范化，系统附带文件直接忽略
            guard let components = sanitizedPathComponents(rawName, isDirectory: isDirectory) else {
                noteSkip("路径不安全", rawName)
                continue
            }
            guard !isIrrelevantSystemEntry(components) else {
                noteSkip("系统附带文件", rawName)
                continue
            }
            if isDirectory {
                noteSkip("目录", rawName)
                continue
            }
            if entry.flags & 0x0001 != 0 {
                noteSkip("加密条目", rawName)
                continue
            }
            // 只拒绝明确的符号链接 / 设备等特殊类型；仅带权限位（类型位为 0）的普通文件放行
            if isUnixFile, unixType != 0, unixType != 0x8000, unixType != 0x4000 {
                noteSkip("特殊文件类型", rawName)
                continue
            }
            let relativePath = components.joined(separator: "/")
            guard !seenPaths.contains(relativePath) else {
                noteSkip("重复条目", rawName)
                continue
            }
            let target = baseURL.appendingPathComponent(relativePath)
            // 用路径分量比较是否位于解压目录内（不用字符串前缀，避免尾斜杠/符号链接导致的误判）
            let targetComponents = target.standardizedFileURL.pathComponents
            guard targetComponents.count == destComponents.count + components.count,
                  Array(targetComponents.prefix(destComponents.count)) == destComponents else {
                noteSkip("路径越界", rawName)
                continue
            }
            seenPaths.insert(relativePath)

            guard uncompressedSize <= maxEntrySize else {
                throw ZipError.entryTooLarge(relativePath)
            }
            totalUncompressed += uncompressedSize
            guard totalUncompressed <= maxTotalSize else {
                throw ZipError.archiveTooLarge
            }

            // 定位并校验本地文件头
            let compressedSize = UInt64(entry.compSize)
            let localOffset = Int(entry.localOffset)
            guard localOffset >= 0, localOffset + 30 <= data.count,
                  (readLE32(data, localOffset) ?? 0) == 0x04034b50,
                  let localNameLength = readLE16(data, localOffset + 26),
                  let localExtraLength = readLE16(data, localOffset + 28) else {
                throw ZipError.invalidArchive("本地文件头损坏：\(relativePath)")
            }
            let dataStart64 = UInt64(localOffset + 30) + UInt64(localNameLength) + UInt64(localExtraLength)
            guard dataStart64 <= UInt64(data.count),
                  compressedSize <= UInt64(data.count) - dataStart64 else {
                throw ZipError.invalidArchive("文件数据越界：\(relativePath)")
            }
            let dataStart = Int(dataStart64)
            let dataEnd = dataStart + Int(compressedSize)
            let compressed = data.subdata(in: dataStart..<dataEnd)

            let content: Data
            switch entry.method {
            case 0:
                guard compressedSize == uncompressedSize else {
                    throw ZipError.invalidArchive("未压缩条目大小不一致：\(relativePath)")
                }
                content = compressed
            case 8:
                content = try inflate(compressed, uncompressedSize: Int(uncompressedSize), name: relativePath)
            default:
                throw ZipError.unsupportedCompression(entry.method)
            }
            guard crc32(seed: 0, data: content) == entry.crc else {
                throw ZipError.crcMismatch(relativePath)
            }
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try content.write(to: target, options: .atomic)
            if report.extractedFiles.count < 32 {
                report.extractedFiles.append(relativePath)
            }
        }
        return report
    }

    // MARK: - 校验辅助

    /// 写入 ZIP 时的路径校验：必须是干净的相对路径
    private static func normalizedZipPath(_ path: String) -> String? {
        guard !path.isEmpty, !path.contains("\\"), !path.contains("\0") else { return nil }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !parts.isEmpty else { return nil }
        for part in parts {
            if part.isEmpty || part == "." || part == ".." { return nil }
        }
        return parts.joined(separator: "/")
    }

    /// 规范化条目路径：允许 `./` 前缀、重复斜杠、Windows 反斜杠、盘符前缀；遇到 `..` 或空字节返回 nil
    private static func sanitizedPathComponents(_ rawName: String, isDirectory: Bool) -> [String]? {
        guard !rawName.isEmpty, !rawName.contains("\0") else { return nil }
        var unified = rawName.replacingOccurrences(of: "\\", with: "/")
        // 去掉 Windows 盘符前缀（如 C:/、D:/）
        if unified.count >= 2 {
            let chars = Array(unified.prefix(2))
            if chars[1] == ":", chars[0].isLetter {
                unified.removeFirst(2)
            }
        }
        let trimmedLeading = String(unified.drop(while: { $0 == "/" }))
        let stripped = isDirectory && trimmedLeading.hasSuffix("/")
            ? String(trimmedLeading.dropLast())
            : trimmedLeading
        let parts = stripped.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        var result: [String] = []
        for part in parts {
            if part.isEmpty || part == "." { continue }
            if part == ".." { return nil }
            // 冒号不是路径分隔符，文件名中的冒号替换为下划线，避免被文件系统拒绝
            let safe = part.replacingOccurrences(of: ":", with: "_")
            if !safe.isEmpty { result.append(safe) }
        }
        return result.isEmpty ? nil : result
    }

    /// 压缩工具自动附带、与备份内容无关的系统条目
    private static func isIrrelevantSystemEntry(_ components: [String]) -> Bool {
        guard let first = components.first, let last = components.last else { return true }
        if first == "__MACOSX" { return true }
        if last == ".DS_Store" || last == "Thumbs.db" || last.hasPrefix("._") { return true }
        return false
    }

    private static func inflate(_ compressed: Data, uncompressedSize: Int, name: String) throws -> Data {
        guard uncompressedSize > 0 else { return Data() }
        guard !compressed.isEmpty else {
            throw ZipError.decompressionFailed(name)
        }
        var output = Data(count: uncompressedSize)
        let decoded: Int = compressed.withUnsafeBytes { srcRaw in
            output.withUnsafeMutableBytes { dstRaw in
                guard let src = srcRaw.baseAddress?.assumingMemoryBound(to: UInt8.self),
                      let dst = dstRaw.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                    return 0
                }
                return compression_decode_buffer(dst, uncompressedSize, src, compressed.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard decoded == uncompressedSize else {
            throw ZipError.decompressionFailed(name)
        }
        return output
    }

    // MARK: - CRC32 / 工具

    private static let crcTable: [UInt32] = {
        var table = [UInt32](repeating: 0, count: 256)
        for i in 0..<256 {
            var c = UInt32(i)
            for _ in 0..<8 {
                c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
            }
            table[i] = c
        }
        return table
    }()

    static func crc32(seed: UInt32 = 0, data: Data) -> UInt32 {
        var c = seed ^ 0xFFFF_FFFF
        for byte in data {
            c = crcTable[Int((c ^ UInt32(byte)) & 0xFF)] ^ (c >> 8)
        }
        return c ^ 0xFFFF_FFFF
    }

    private static func crc32AndSize(of url: URL) throws -> (UInt32, UInt64) {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var crc: UInt32 = 0
        var size: UInt64 = 0
        while true {
            let chunk = try handle.read(upToCount: 256 * 1024) ?? Data()
            if chunk.isEmpty { break }
            crc = crc32(seed: crc, data: chunk)
            size += UInt64(chunk.count)
        }
        return (crc, size)
    }

    private static func dosDateTime(_ date: Date) -> (time: UInt16, date: UInt16) {
        let calendar = Calendar(identifier: .gregorian)
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = max(1980, min(2107, parts.year ?? 1980))
        let month = max(1, min(12, parts.month ?? 1))
        let day = max(1, min(31, parts.day ?? 1))
        let hour = max(0, min(23, parts.hour ?? 0))
        let minute = max(0, min(59, parts.minute ?? 0))
        let second = max(0, min(59, parts.second ?? 0))
        let dosTime = UInt16((hour << 11) | (minute << 5) | (second / 2))
        let dosDate = UInt16(((year - 1980) << 9) | (month << 5) | day)
        return (dosTime, dosDate)
    }

    private static func readLE16(_ data: Data, _ offset: Int) -> UInt16? {
        guard offset >= 0, offset + 2 <= data.count else { return nil }
        let base = data.startIndex + offset
        let b0 = UInt16(data[base])
        let b1 = UInt16(data[base + 1])
        return b0 | (b1 << 8)
    }

    private static func readLE32(_ data: Data, _ offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= data.count else { return nil }
        let base = data.startIndex + offset
        let b0 = UInt32(data[base])
        let b1 = UInt32(data[base + 1])
        let b2 = UInt32(data[base + 2])
        let b3 = UInt32(data[base + 3])
        return b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
    }
}

private extension Data {
    mutating func appendLE16(_ value: UInt16) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
    }

    mutating func appendLE32(_ value: UInt32) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8((value >> 16) & 0xFF))
        append(UInt8((value >> 24) & 0xFF))
    }
}
