import Foundation
import Security
import SwiftData

/// 本地存储的固定路径（全部位于 App 私有沙盒内，卸载 App 时随沙盒一起删除）
enum StorePaths {
    static let storeFileName = "default.store"
    static let photosDirectoryName = "Photos"
    static let fingerprintFileName = "memorytrace-install-fingerprint.json"

    static var applicationSupportDirectory: URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        if !fm.fileExists(atPath: base.path) {
            try? fm.createDirectory(at: base, withIntermediateDirectories: true)
        }
        return base
    }

    /// SwiftData 数据库固定放在 App 沙盒的 Library/Application Support/default.store，
    /// 与 Photos 目录处于同一个沙盒容器内。
    static var storeURL: URL {
        applicationSupportDirectory.appendingPathComponent(storeFileName)
    }

    static var photosDirectoryURL: URL {
        applicationSupportDirectory.appendingPathComponent(photosDirectoryName, isDirectory: true)
    }

    static var fingerprintFileURL: URL {
        applicationSupportDirectory.appendingPathComponent(fingerprintFileName)
    }
}

/// 读取当前签名携带的 App Groups entitlement（仅用于诊断旧版数据来源与一次性迁移）。
/// iOS 公开 SDK 头文件未声明 SecTask，但 Security.framework 在系统中导出这些符号；
/// 本项目通过第三方签名侧载安装，不经过 App Store 审核，这里只读取自身 entitlement。
enum AppEntitlements {
    enum AppGroupState {
        case groups([String])
        case none
        case unreadable
    }

    private static let lock = NSLock()
    private static var cachedState: AppGroupState?

    static func appGroupState() -> AppGroupState {
        lock.lock()
        defer { lock.unlock() }
        if let cachedState { return cachedState }
        let state = readAppGroupState()
        cachedState = state
        return state
    }

    static func appGroupIdentifiers() -> [String] {
        if case .groups(let ids) = appGroupState() { return ids }
        return []
    }

    static func diagnosticText() -> String {
        switch appGroupState() {
        case .groups(let ids):
            return ids.isEmpty ? "无（未携带 App Groups）" : ids.joined(separator: "\n")
        case .none:
            return "无（未携带 App Groups）"
        case .unreadable:
            return "读取失败（系统限制）"
        }
    }

    private static func readAppGroupState() -> AppGroupState {
        guard let task = mtSecTaskCreateFromSelf(nil) else { return .unreadable }
        var errorPtr: UnsafeMutableRawPointer?
        let value = mtSecTaskCopyValueForEntitlement(
            task,
            "com.apple.security.application-groups" as CFString,
            &errorPtr
        )
        // 返回 NULL 且没有错误，说明签名里没有该 entitlement；返回 NULL 且带错误，说明系统不允许读取
        if errorPtr != nil {
            return .unreadable
        }
        guard let value else { return .none }
        let ids = (value as? NSArray)?.compactMap { $0 as? String } ?? []
        return ids.isEmpty ? .none : .groups(ids)
    }
}

@_silgen_name("SecTaskCreateFromSelf")
private func mtSecTaskCreateFromSelf(_ allocator: CFAllocator?) -> OpaquePointer?

@_silgen_name("SecTaskCopyValueForEntitlement")
private func mtSecTaskCopyValueForEntitlement(
    _ task: OpaquePointer,
    _ entitlement: CFString,
    _ error: UnsafeMutablePointer<UnsafeMutableRawPointer?>?
) -> CFTypeRef?

/// 旧版在第三方签名注入 App Groups entitlement 时，SwiftData 的默认 store 会落到 App Group 共享容器里，
/// 卸载 App 不会清掉这个容器，重装后出现“记录还在、照片缺失”。
/// 新版把 store 固定在 App 沙盒内；只有“覆盖升级”（沙盒里已有旧安装痕迹）时才把旧 App Group 容器里的
/// 数据库一次性复制回沙盒。全新安装 / 卸载重装（沙盒里没有任何旧痕迹）绝不迁移，避免旧记录再次回来。
enum StoreMigrator {
    enum Outcome: Equatable {
        case notChecked
        case skippedExistingStore
        case skippedFreshInstall
        case skippedNoAppGroups
        case skippedNoLegacyStore
        case migrated(source: String)
        case failed(String)

        var diagnosticText: String {
            switch self {
            case .notChecked:
                return "未检查"
            case .skippedExistingStore:
                return "无需迁移（当前沙盒已有数据库）"
            case .skippedFreshInstall:
                return "无需迁移（全新安装，不读取旧容器）"
            case .skippedNoAppGroups:
                return "无需迁移（当前签名未携带 App Groups）"
            case .skippedNoLegacyStore:
                return "无需迁移（旧 App Group 容器中没有数据库）"
            case .migrated(let source):
                return "已从旧 App Group 容器复制到沙盒：\(source)"
            case .failed(let reason):
                return "迁移失败（旧数据未改动）：\(reason)"
            }
        }
    }

    private static let fm = FileManager.default
    private static let sidecarSuffixes = ["-wal", "-shm"]
    private static let lock = NSLock()
    private static var storedOutcome: Outcome = .notChecked

    static var lastOutcome: Outcome {
        lock.lock()
        defer { lock.unlock() }
        return storedOutcome
    }

    /// 必须在 InstallFingerprintStore.recordLaunch() 之前调用：
    /// 全新安装时沙盒里还没有指纹文件，才能判断为“全新安装、不迁移”。
    @discardableResult
    static func migrateFromLegacyAppGroupIfNeeded() -> Outcome {
        let outcome = performMigration()
        lock.lock()
        storedOutcome = outcome
        lock.unlock()
        return outcome
    }

    private static func performMigration() -> Outcome {
        let sandboxStore = StorePaths.storeURL
        if fm.fileExists(atPath: sandboxStore.path) {
            return .skippedExistingStore
        }
        guard hasLegacyInstallTrace() else {
            return .skippedFreshInstall
        }
        let groupIds = AppEntitlements.appGroupIdentifiers()
        let candidates = legacyStoreCandidates(groupIds: groupIds)
        let existing = candidates.filter { fm.fileExists(atPath: $0.path) }
        guard let source = existing.max(by: { modificationDate(of: $0) < modificationDate(of: $1) }) else {
            return groupIds.isEmpty ? .skippedNoAppGroups : .skippedNoLegacyStore
        }
        do {
            try copyStore(from: source, to: sandboxStore)
            return .migrated(source: source.path)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// 旧安装痕迹：沙盒里已有安装指纹文件，或 Photos 目录里已有照片文件。
    /// 全新安装 / 卸载重装后沙盒为空，两者都不存在，因此不会迁移旧 App Group 数据。
    private static func hasLegacyInstallTrace() -> Bool {
        if fm.fileExists(atPath: StorePaths.fingerprintFileURL.path) {
            return true
        }
        let photosDir = StorePaths.photosDirectoryURL
        guard let contents = try? fm.contentsOfDirectory(
            at: photosDir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return false
        }
        return contents.contains { url in
            (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
    }

    private static func legacyStoreCandidates(groupIds: [String]) -> [URL] {
        var result: [URL] = []

        // 1. 让 SwiftData 自己按默认规则（groupContainer: .automatic）计算一次旧版默认 store 位置，
        //    这与旧版容器实际使用的路径一致（若当前签名带 App Groups，会解析到 App Group 容器）。
        let automatic = ModelConfiguration(isStoredInMemoryOnly: false)
        let automaticURL = automatic.url
        if automaticURL.path != StorePaths.storeURL.path {
            result.append(automaticURL)
        }

        // 2. 用 entitlement 里的 App Group ID 探测常见位置：容器内 Library/Application Support 与容器根目录
        for groupId in groupIds {
            guard let container = fm.containerURL(forSecurityApplicationGroupIdentifier: groupId) else { continue }
            let librarySupport = container
                .appendingPathComponent("Library", isDirectory: true)
                .appendingPathComponent("Application Support", isDirectory: true)
                .appendingPathComponent(StorePaths.storeFileName)
            let root = container.appendingPathComponent(StorePaths.storeFileName)
            result.append(librarySupport)
            result.append(root)
        }
        return result
    }

    private static func modificationDate(of url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    /// 复制而不是移动：旧 App Group 文件原样保留；先完整复制到临时目录，再移入正式位置，
    /// 任何一步失败都不会在 Application Support 留下半截数据库。
    private static func copyStore(from source: URL, to destination: URL) throws {
        let supportDir = destination.deletingLastPathComponent()
        try fm.createDirectory(at: supportDir, withIntermediateDirectories: true)
        let staging = supportDir.appendingPathComponent(".store-migration-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        let suffixes = [""] + sidecarSuffixes
        let existingSuffixes = suffixes.filter { suffix in
            fm.fileExists(atPath: source.path + suffix)
        }
        // 主库文件必须存在（调用方已检查，这里再兜底一次）
        guard existingSuffixes.contains("") else {
            throw NSError(
                domain: "MemoryTrace.StoreMigrator",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "旧数据库文件不存在"]
            )
        }

        for suffix in existingSuffixes {
            let src = URL(fileURLWithPath: source.path + suffix)
            let dst = staging.appendingPathComponent(StorePaths.storeFileName + suffix)
            try fm.copyItem(at: src, to: dst)
        }

        var moved: [URL] = []
        do {
            for suffix in existingSuffixes {
                let staged = staging.appendingPathComponent(StorePaths.storeFileName + suffix)
                let target = URL(fileURLWithPath: destination.path + suffix)
                if fm.fileExists(atPath: target.path) {
                    try fm.removeItem(at: target)
                }
                try fm.moveItem(at: staged, to: target)
                moved.append(target)
            }
        } catch {
            for url in moved {
                try? fm.removeItem(at: url)
            }
            throw error
        }
    }
}
