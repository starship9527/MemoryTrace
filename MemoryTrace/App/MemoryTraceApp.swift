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
            let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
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
