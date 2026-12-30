import SwiftUI
import SwiftData

@main
struct MemoryTraceApp: App {
    private let container: ModelContainer

    init() {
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
