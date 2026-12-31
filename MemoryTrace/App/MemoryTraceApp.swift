import SwiftUI
import SwiftData

@main
struct MemoryTraceApp: App {
    private let container: ModelContainer

    init() {
        // 必须早于 InstallFingerprintStore.recordLaunch()：全新安装时沙盒里还没有指纹文件，
        // 才能正确判断为“全新安装、不迁移旧 App Group 数据”。
        StoreMigrator.migrateFromLegacyAppGroupIfNeeded()
        // 安装指纹仅用于诊断展示：只读写诊断信息，不会据此删除任何数据
        _ = InstallFingerprintStore.recordLaunch()
        do {
            let schema = Schema([
                PresetItem.self,
                Checklist.self,
                ChecklistItem.self,
                Confirmation.self,
                ChecklistCompletion.self
            ])
            // 显式固定数据库文件到 App 沙盒内（与 Photos 同一个容器），不再依赖 groupContainer 自动探测：
            // 即使第三方签名工具注入了 App Groups entitlement，SwiftData 也不会把数据库放进 App Group 共享容器；
            // 卸载 App 时数据库与照片随沙盒一起删除。路径与旧版无 App Groups 时的默认路径一致，可原地升级。
            let configuration = ModelConfiguration(
                schema: schema,
                url: StorePaths.storeURL,
                allowsSave: true,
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
