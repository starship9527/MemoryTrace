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
    }
}
