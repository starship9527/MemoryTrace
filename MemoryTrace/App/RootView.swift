import SwiftUI
import SwiftData

/// 根视图：四个页签（记录 / 动态 / 清单 / 设置）。
/// 页签栏和导航栏由系统自动套用 Liquid Glass 材质。
struct RootView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var router = AppRouter()

    var body: some View {
        TabView(selection: $router.selectedTab) {
            Tab("记录", systemImage: "camera.viewfinder", value: AppTab.record) {
                RecordView()
            }
            Tab("动态", systemImage: "calendar", value: AppTab.timeline) {
                TimelineView()
            }
            Tab("清单", systemImage: "checklist", value: AppTab.checklist) {
                ChecklistView()
            }
            Tab("设置", systemImage: "gearshape", value: AppTab.settings) {
                SettingsView()
            }
        }
        .tint(.blue)
        .tabBarMinimizeBehavior(.onScrollDown)
        .environment(router)
        .task {
            SeedData.seedIfNeeded(context: modelContext)
        }
    }
}
