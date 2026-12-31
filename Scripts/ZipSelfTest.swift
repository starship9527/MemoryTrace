import Foundation
import Darwin

/// 构建前自测：验证 ZIP 打包 / 解压（STORE 与系统 zip 生成的 DEFLATE、文件夹、系统附加条目）
@main
struct ZipSelfTest {
    static func main() {
        do {
            try run()
            print("ZIP self-test OK")
        } catch {
            FileHandle.standardError.write(Data("ZIP self-test FAILED: \(error)\n".utf8))
            exit(1)
        }
    }

    static func run() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("zip-selftest-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: base) }
        try fm.createDirectory(at: base, withIntermediateDirectories: true)

        // 1) 自研 STORE ZIP：打包后解压，内容必须一致
        let src = base.appendingPathComponent("src", isDirectory: true)
        let photos = src.appendingPathComponent("Photos", isDirectory: true)
        try fm.createDirectory(at: photos, withIntermediateDirectories: true)
        let manifest = Data("{\"format\":\"memorytrace-backup-zip\"}".utf8)
        try manifest.write(to: src.appendingPathComponent("manifest.json"))
        let photo = Data((0..<20000).map { UInt8(($0 * 37 + 11) % 251) })
        try photo.write(to: photos.appendingPathComponent("abc.jpg"))
        let zipURL = base.appendingPathComponent("export.zip")
        try ZipArchive.createZip(fromDirectory: src, to: zipURL)
        let out = base.appendingPathComponent("out", isDirectory: true)
        try ZipArchive.extract(zipURL, to: out)
        guard try Data(contentsOf: out.appendingPathComponent("manifest.json")) == manifest else {
            throw NSError(domain: "ZipSelfTest", code: 1, userInfo: [NSLocalizedDescriptionKey: "manifest 内容不一致"])
        }
        guard try Data(contentsOf: out.appendingPathComponent("Photos/abc.jpg")) == photo else {
            throw NSError(domain: "ZipSelfTest", code: 2, userInfo: [NSLocalizedDescriptionKey: "照片内容不一致"])
        }

        // 2) 系统 zip 生成的 DEFLATE 包（带顶层文件夹、中文目录、系统附加文件）
        let folder = base.appendingPathComponent("folder", isDirectory: true)
        let nested = folder.appendingPathComponent("记忆回溯备份/Photos", isDirectory: true)
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        try manifest.write(to: folder.appendingPathComponent("记忆回溯备份/manifest.json"))
        try photo.write(to: nested.appendingPathComponent("abc.jpg"))
        try Data("junk".utf8).write(to: folder.appendingPathComponent(".DS_Store"))
        let meta = folder.appendingPathComponent("__MACOSX/记忆回溯备份", isDirectory: true)
        try fm.createDirectory(at: meta, withIntermediateDirectories: true)
        try Data("meta".utf8).write(to: meta.appendingPathComponent("._manifest.json"))
        let systemZip = base.appendingPathComponent("system.zip")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.arguments = ["-r", "-q", systemZip.path, "folder"]
        process.currentDirectoryURL = base
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw NSError(domain: "ZipSelfTest", code: 3, userInfo: [NSLocalizedDescriptionKey: "系统 zip 创建失败"])
        }
        let out2 = base.appendingPathComponent("out2", isDirectory: true)
        try ZipArchive.extract(systemZip, to: out2)
        let extractedRoot = out2.appendingPathComponent("folder/记忆回溯备份")
        guard try Data(contentsOf: extractedRoot.appendingPathComponent("manifest.json")) == manifest else {
            throw NSError(domain: "ZipSelfTest", code: 4, userInfo: [NSLocalizedDescriptionKey: "DEFLATE manifest 内容不一致"])
        }
        guard try Data(contentsOf: extractedRoot.appendingPathComponent("Photos/abc.jpg")) == photo else {
            throw NSError(domain: "ZipSelfTest", code: 5, userInfo: [NSLocalizedDescriptionKey: "DEFLATE 照片内容不一致"])
        }
        guard !fm.fileExists(atPath: out2.appendingPathComponent("folder/__MACOSX").path),
              !fm.fileExists(atPath: out2.appendingPathComponent("folder/.DS_Store").path) else {
            throw NSError(domain: "ZipSelfTest", code: 6, userInfo: [NSLocalizedDescriptionKey: "系统附加条目未被跳过"])
        }

        // 3) 手工构造带 Windows 盘符 / 绝对路径 / 反斜杠 / ./ 前缀的 ZIP，验证路径规范化后能正常解压
        let weirdZip = base.appendingPathComponent("weird.zip")
        let manifest2 = Data("{\"format\":\"memorytrace-backup-zip\",\"v\":3}".utf8)
        let photo2 = Data((0..<1234).map { UInt8(($0 * 13 + 7) % 251) })
        try makeStoreZip(
            at: weirdZip,
            entries: [
                ("C:\\Users\\me\\记忆回溯备份\\manifest.json", manifest2, 20, 0),
                ("C:\\Users\\me\\记忆回溯备份\\Photos\\abc.jpg", photo2, 20, 0),
                ("./extra/./note.txt", Data("ok".utf8), 20, 0),
                ("/var/mobile/backup/readme.txt", Data("abs".utf8), 20, 0),
                // Unix 只写权限位、不写 S_IFREG 类型的普通文件
                ("perm-only.txt", Data("perm".utf8), 0x0314, 0x01A4 << 16),
                // 误带 DOS 目录位但实际有内容的普通文件
                ("dirbit.txt", Data("dirbit".utf8), 20, 0x10)
            ]
        )
        let out3 = base.appendingPathComponent("out3", isDirectory: true)
        try ZipArchive.extract(weirdZip, to: out3)
        guard let foundManifest = findFile(named: "manifest.json", under: out3),
              try Data(contentsOf: foundManifest) == manifest2 else {
            throw NSError(domain: "ZipSelfTest", code: 7, userInfo: [NSLocalizedDescriptionKey: "盘符路径 manifest 未正确解压"])
        }
        guard let foundPhoto = findFile(named: "abc.jpg", under: out3),
              try Data(contentsOf: foundPhoto) == photo2 else {
            throw NSError(domain: "ZipSelfTest", code: 8, userInfo: [NSLocalizedDescriptionKey: "盘符路径照片未正确解压"])
        }
        guard findFile(named: "note.txt", under: out3) != nil,
              findFile(named: "readme.txt", under: out3) != nil else {
            throw NSError(domain: "ZipSelfTest", code: 9, userInfo: [NSLocalizedDescriptionKey: "./ 或绝对路径条目未解压"])
        }
        guard let permFile = findFile(named: "perm-only.txt", under: out3),
              try Data(contentsOf: permFile) == Data("perm".utf8) else {
            throw NSError(domain: "ZipSelfTest", code: 10, userInfo: [NSLocalizedDescriptionKey: "仅含权限位的普通文件被误跳过"])
        }
        guard let dirBitFile = findFile(named: "dirbit.txt", under: out3),
              try Data(contentsOf: dirBitFile) == Data("dirbit".utf8) else {
            throw NSError(domain: "ZipSelfTest", code: 11, userInfo: [NSLocalizedDescriptionKey: "带目录位但有内容的文件被误跳过"])
        }

        try testExplicitEntries(base: base)
    }

    static func testExplicitEntries(base: URL) throws {
        let fm = FileManager.default
        let w = base.appendingPathComponent("explicit-src", isDirectory: true)
        try fm.createDirectory(at: w, withIntermediateDirectories: true)
        let manifestData = Data("{\"explicit\":true}".utf8)
        let photoData = Data((0..<3333).map { UInt8(($0 * 29 + 3) % 251) })
        let manifestFile = w.appendingPathComponent("manifest.json")
        let photoFile = w.appendingPathComponent("photo.jpg")
        try manifestData.write(to: manifestFile)
        try photoData.write(to: photoFile)
        let zipURL = base.appendingPathComponent("explicit.zip")
        try ZipArchive.createZip(entries: [
            ZipArchive.WriteEntry(path: "Photos/abc.jpg", url: photoFile),
            ZipArchive.WriteEntry(path: "manifest.json", url: manifestFile)
        ], to: zipURL)
        // 目标目录 URL 故意带尾斜杠，验证不会因路径写法差异被判成“路径越界”
        let out = URL(fileURLWithPath: base.appendingPathComponent("explicit-out").path + "/", isDirectory: true)
        let report = try ZipArchive.extract(zipURL, to: out)
        guard report.extractedFiles.count == 2,
              try Data(contentsOf: out.appendingPathComponent("manifest.json")) == manifestData,
              try Data(contentsOf: out.appendingPathComponent("Photos/abc.jpg")) == photoData else {
            throw NSError(domain: "ZipSelfTest", code: 12, userInfo: [NSLocalizedDescriptionKey: "显式条目 ZIP 往返失败"])
        }
        guard report.totalEntries == 2, report.skippedReasons.isEmpty else {
            throw NSError(domain: "ZipSelfTest", code: 13, userInfo: [NSLocalizedDescriptionKey: "显式条目 ZIP 出现意外跳过"])
        }
    }

    static func findFile(named name: String, under root: URL) -> URL? {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]) else { return nil }
        for case let url as URL in enumerator {
            if url.lastPathComponent == name,
               (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                return url
            }
        }
        return nil
    }

    /// 用 STORE 方式写一个最小 ZIP（仅用于构造非标准条目名做测试）
    static func makeStoreZip(at url: URL, entries: [(String, Data, UInt16, UInt32)]) throws {
        func le16(_ v: UInt16) -> Data { Data([UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)]) }
        func le32(_ v: UInt32) -> Data { Data([UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)]) }
        var out = Data()
        var central = Data()
        for (name, content, versionMadeBy, externalAttrs) in entries {
            let nameData = Data(name.utf8)
            let crc = ZipArchive.crc32(data: content)
            let size = UInt32(content.count)
            let offset = UInt32(out.count)
            out.append(le32(0x04034b50)); out.append(le16(20)); out.append(le16(0x0800)); out.append(le16(0))
            out.append(le16(0)); out.append(le16(0)); out.append(le32(crc)); out.append(le32(size)); out.append(le32(size))
            out.append(le16(UInt16(nameData.count))); out.append(le16(0)); out.append(nameData); out.append(content)
            central.append(le32(0x02014b50)); central.append(le16(versionMadeBy)); central.append(le16(20)); central.append(le16(0x0800))
            central.append(le16(0)); central.append(le16(0)); central.append(le16(0)); central.append(le32(crc))
            central.append(le32(size)); central.append(le32(size)); central.append(le16(UInt16(nameData.count)))
            central.append(le16(0)); central.append(le16(0)); central.append(le16(0)); central.append(le16(0))
            central.append(le32(externalAttrs)); central.append(le32(offset)); central.append(nameData)
        }
        let cdOffset = UInt32(out.count)
        out.append(central)
        out.append(le32(0x06054b50)); out.append(le16(0)); out.append(le16(0))
        out.append(le16(UInt16(entries.count))); out.append(le16(UInt16(entries.count)))
        out.append(le32(UInt32(central.count))); out.append(le32(cdOffset)); out.append(le16(0))
        try out.write(to: url)
    }
}
