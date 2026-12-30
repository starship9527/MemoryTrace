import Foundation

/// 一次启动时的安装环境快照（仅用于诊断展示，绝不用来自动删除任何用户数据）
struct InstallState: Codable, Equatable {
    var bundleContainerId: String?
    var dataContainerId: String?
    var bundlePath: String
    var dataPath: String
    var bundleId: String
    var version: String
    var build: String
}

struct InstallFingerprintRecord: Codable {
    var schemaVersion: Int
    /// 最近一次启动对应的安装环境
    var current: InstallState
    /// 上一次「不同安装」对应的安装环境（同一安装内多次启动不会被覆盖）
    var previous: InstallState?
    var firstRecordedAt: Date
    var lastRecordedAt: Date
    var launchCount: Int
}

/// 本次启动与上次「不同安装」的对比结果，仅作辅助诊断信息，绝不能作为删除数据的依据
struct InstallFingerprintSnapshot {
    let record: InstallFingerprintRecord
    let hasPrevious: Bool
    /// 两次安装的 App 包容器 UUID 是否不同；任一次解析失败时为 nil（未知）
    let bundleContainerChanged: Bool?
    /// 两次安装的数据容器 UUID 是否不同；任一次解析失败时为 nil（未知）
    let dataContainerChanged: Bool?
    /// build 号是否不同；没有上次安装记录时为 nil（未知）
    let buildChanged: Bool?
    /// 是否是本次启动才记录的第一条指纹（没有更早的安装记录）
    let isFirstRecorded: Bool
}

/// 安装指纹记录：
/// - 唯一用途是在「设置 → 更多 → 数据管理」里展示安装环境诊断信息，帮助在真机上核实
///   覆盖安装、自签重装、卸载重装时容器 UUID / build 的实际变化；
/// - 保存在 Application Support 的独立 JSON 文件里（与 SwiftData 数据库同属容器 Library 区域），
///   随数据容器一起存在或删除；启动时只读写这份诊断记录，不会删除任何记录、照片或重置数据；
/// - 容器 UUID 从路径中尽力解析，解析失败记为 nil，界面显示为「无法解析」；
///   任何对比结果都只用于展示，不会触发自动清理。
enum InstallFingerprintStore {
    private static let fileName = "memorytrace-install-fingerprint.json"
    private static let lock = NSLock()
    private static var cachedSnapshot: InstallFingerprintSnapshot?

    static var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? ""
    }

    static var currentBuild: String {
        (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? ""
    }

    private static var storageURL: URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        if !fm.fileExists(atPath: base.path) {
            try? fm.createDirectory(at: base, withIntermediateDirectories: true)
        }
        return base.appendingPathComponent(fileName)
    }

    /// App 启动时调用：读取上次指纹、与本次安装环境比较、保存本次指纹。只用于诊断，不做任何数据清理。
    @discardableResult
    static func recordLaunch(now: Date = Date()) -> InstallFingerprintSnapshot {
        lock.lock()
        defer { lock.unlock() }
        let previousRecord = loadRecord()
        let state = makeCurrentState()
        let record: InstallFingerprintRecord
        if let previousRecord {
            let sameInstall = isSameInstall(previousRecord.current, state)
            record = InstallFingerprintRecord(
                schemaVersion: 1,
                current: state,
                // 同一安装内重复启动时保留上次「不同安装」的记录，避免对比信息被启动次数冲掉
                previous: sameInstall ? previousRecord.previous : previousRecord.current,
                firstRecordedAt: previousRecord.firstRecordedAt,
                lastRecordedAt: now,
                launchCount: previousRecord.launchCount + 1
            )
        } else {
            record = InstallFingerprintRecord(
                schemaVersion: 1,
                current: state,
                previous: nil,
                firstRecordedAt: now,
                lastRecordedAt: now,
                launchCount: 1
            )
        }
        let snapshot = makeSnapshot(record: record)
        if let data = try? JSONEncoder().encode(record) {
            try? data.write(to: storageURL, options: .atomic)
        }
        cachedSnapshot = snapshot
        return snapshot
    }

    /// 读取本次启动记录的诊断快照（不会再次写入，也不会修改任何数据）
    static func latestSnapshot() -> InstallFingerprintSnapshot? {
        lock.lock()
        defer { lock.unlock() }
        if let cachedSnapshot { return cachedSnapshot }
        guard let record = loadRecord() else { return nil }
        let snapshot = makeSnapshot(record: record)
        cachedSnapshot = snapshot
        return snapshot
    }

    private static func loadRecord() -> InstallFingerprintRecord? {
        guard let data = try? Data(contentsOf: storageURL) else { return nil }
        return try? JSONDecoder().decode(InstallFingerprintRecord.self, from: data)
    }

    /// 判断两次启动是否属于同一安装环境：包路径、build、版本、容器 UUID 都没有变化才算同一安装
    private static func isSameInstall(_ old: InstallState, _ new: InstallState) -> Bool {
        if old.bundlePath != new.bundlePath { return false }
        if old.bundleId != new.bundleId { return false }
        if old.version != new.version || old.build != new.build { return false }
        if let oldId = old.bundleContainerId, let newId = new.bundleContainerId, oldId != newId {
            return false
        }
        if let oldId = old.dataContainerId, let newId = new.dataContainerId, oldId != newId {
            return false
        }
        return true
    }

    private static func makeSnapshot(record: InstallFingerprintRecord) -> InstallFingerprintSnapshot {
        let previous = record.previous
        let current = record.current

        var bundleChanged: Bool?
        if let old = previous?.bundleContainerId, let new = current.bundleContainerId {
            bundleChanged = old != new
        } else if let previous {
            // UUID 解析失败时退回到包路径是否变化
            bundleChanged = previous.bundlePath != current.bundlePath
        }

        var dataChanged: Bool?
        if let old = previous?.dataContainerId, let new = current.dataContainerId {
            dataChanged = old != new
        } else if let previous {
            dataChanged = previous.dataPath != current.dataPath
        }

        var buildChanged: Bool?
        if let old = previous?.build, !old.isEmpty {
            buildChanged = old != current.build
        }

        return InstallFingerprintSnapshot(
            record: record,
            hasPrevious: previous != nil,
            bundleContainerChanged: bundleChanged,
            dataContainerChanged: dataChanged,
            buildChanged: buildChanged,
            isFirstRecorded: previous == nil && record.launchCount == 1
        )
    }

    private static func makeCurrentState() -> InstallState {
        let bundleURL = Bundle.main.bundleURL
        let dataPath = NSHomeDirectory()
        return InstallState(
            bundleContainerId: containerId(fromPath: bundleURL.path),
            dataContainerId: containerId(fromPath: dataPath),
            bundlePath: bundleURL.path,
            dataPath: dataPath,
            bundleId: Bundle.main.bundleIdentifier ?? "",
            version: currentVersion,
            build: currentBuild
        )
    }

    /// 从 iOS 容器路径中提取 UUID 段（解析不到返回 nil，只作诊断展示）
    private static func containerId(fromPath path: String) -> String? {
        let components = path.split(separator: "/").map(String.init)
        return components.first(where: { UUID(uuidString: $0) != nil })
    }
}
