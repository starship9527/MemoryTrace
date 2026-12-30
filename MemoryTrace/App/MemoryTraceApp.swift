import SwiftUI
import SwiftData

@main
struct MemoryTraceApp: App {
    private let container: ModelContainer

    init() {
        // 安装指纹仅用于诊断展示：只读写诊断信息，不会据此删除任何数据
        _ = InstallFingerprintStore.recordLaunch()
        // 后台把旧的 Documents/Photos 照片迁移到 Application Support/Photos；
        // 迁移失败会保留原文件，读取逻辑始终兼容旧路径
        Task.detached(priority: .utility) {
            _ = PhotoStore.migrateLegacyPhotosIfNeeded()
        }
        do {
            let schema = Schema([
                PresetItem.self,
                Checklist.self,
                ChecklistItem.self,
                Confirmation.self,
                ChecklistCompletion.self
            ])
            // 只使用本机沙盒内的本地存储：不启用 iCloud / CloudKit，数据随 App 卸载一并删除
            let configuration = ModelConfiguration(
                schema: schema,
                isStoredInMemoryOnly: false,
                cloudKitDatabase: .none
            )
            container = try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            fatalError("无法创建数据容器：\(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .modelContainer(container)
    }
}
