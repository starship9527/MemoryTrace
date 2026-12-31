import SwiftUI
import SwiftData

/// 根视图：四个页签（记录 / 动态 / 清单 / 设置）。
/// 页签栏和导航栏由系统自动套用 Liquid Glass 材质；主题里的外观与强调色在这里统一生效。
struct RootView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var router = AppRouter()
    @AppStorage(AppSettings.accentColorKey) private var accentHex = ThemePalette.defaultAccentHex
    @AppStorage(AppSettings.appearanceKey) private var appearanceRaw = AppAppearance.system.rawValue
    @Query(sort: \Confirmation.capturedAt, order: .reverse) private var allConfirmations: [Confirmation]

    @State private var didOfferMissingCleanup = false
    @State private var showMissingPhotosAlert = false
    @State private var showCleanupMissingConfirm = false

    private var missingPhotos: [Confirmation] {
        PhotoHealth.missingRecords(from: allConfirmations)
    }

    var body: some View {
        TabView(selection: $router.selectedTab) {
            Tab("记录", systemImage: "camera.viewfinder", value: AppTab.record) {
                RecordView()
            }
            Tab("动态", systemImage: "calendar", value: AppTab.timeline) {
                TimelinePageView()
            }
            Tab("清单", systemImage: "checklist", value: AppTab.checklist) {
                ChecklistView()
            }
            Tab("设置", systemImage: "gearshape", value: AppTab.settings) {
                SettingsView()
            }
        }
        .tint(Color(hex: accentHex))
        .tabBarMinimizeBehavior(.onScrollDown)
        .preferredColorScheme(AppAppearance(rawValue: appearanceRaw)?.colorScheme)
        .environment(router)
        .task {
            SeedData.seedIfNeeded(context: modelContext)
            promptMissingPhotosIfNeeded()
        }
        .onChange(of: allConfirmations.count) { _, _ in
            promptMissingPhotosIfNeeded()
        }
        .onChange(of: router.selectedTab) { _, _ in
            // 切到别的页签时收起所有展开的左滑行
            NotificationCenter.default.post(name: .collapseSwipeRows, object: nil)
        }
        .alert("发现 \(missingPhotos.count) 条记录的照片缺失", isPresented: $showMissingPhotosAlert) {
            Button("稍后处理", role: .cancel) { }
            Button("清理缺失照片的记录…", role: .destructive) {
                // 等当前提示完全关闭后再弹二次确认，避免两个弹窗同时出现
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    showCleanupMissingConfirm = true
                }
            }
        } message: {
            Text("文字记录和名称都已保留，App 不会自动删除任何记录。照片文件可能因卸载重装后旧数据残留或存储异常而找不到。你可以只清理这些缺图记录，或稍后到「设置 → 更多 → 数据管理」处理。")
        }
        .confirmationDialog(
            "清理缺失照片的记录？",
            isPresented: $showCleanupMissingConfirm,
            titleVisibility: .visible
        ) {
            Button("删除 \(missingPhotos.count) 条缺图记录", role: .destructive) {
                cleanupMissingPhotos()
            }
            Button("取消", role: .cancel) { }
        } message: {
            Text("只会删除照片文件缺失的记录，其他记录不受影响；清单来源的记录删除后对应事项会回到未确认。")
        }
    }

    /// 只在本次启动第一次发现缺图记录时提示一次；只提示，不自动删除
    private func promptMissingPhotosIfNeeded() {
        guard !didOfferMissingCleanup, !missingPhotos.isEmpty else { return }
        didOfferMissingCleanup = true
        showMissingPhotosAlert = true
    }

    private func cleanupMissingPhotos() {
        let count = PhotoHealth.deleteMissingRecords(missingPhotos, context: modelContext)
        guard count > 0 else { return }
        Haptics.impact(.medium)
    }
}
