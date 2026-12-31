import SwiftUI
import SwiftData

/// 设置 → 更多 → 数据管理（导出 / 恢复 / 清空），单独成页避免误触
struct DataManagementView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Confirmation.capturedAt, order: .reverse) private var allConfirmations: [Confirmation]

    @State private var alertInfo: AlertInfo?
    @State private var exportItem: ExportResult?
    @State private var showDocumentPicker = false
    @State private var pendingRestoreURL: URL?
    @State private var pendingRestoreAccess = false
    @State private var isRestoring = false
    @State private var showWipeConfirm = false
    @State private var showCleanupMissingConfirm = false

    private var missingRecords: [Confirmation] {
        PhotoHealth.missingRecords(from: allConfirmations)
    }

    var body: some View {
        List {
            Section {
                Button {
                    exportData()
                } label: {
                    Label("导出全部数据", systemImage: "square.and.arrow.up")
                }

                Button {
                    showDocumentPicker = true
                } label: {
                    Label("从备份恢复", systemImage: "arrow.down.doc")
                }

                Button(role: .destructive) {
                    showWipeConfirm = true
                } label: {
                    Label("清空全部数据", systemImage: "trash")
                }
                .confirmationDialog(
                    "清空全部数据？",
                    isPresented: $showWipeConfirm,
                    titleVisibility: .visible
                ) {
                    Button("清空全部数据", role: .destructive) { performWipe() }
                    Button("取消", role: .cancel) { }
                } message: {
                    Text("所有照片、记录、清单和设置都会被删除，且无法恢复。建议先导出备份。")
                }
            } header: {
                Text("数据管理")
            } footer: {
                Text("导出内容为单个 ZIP 文件（manifest.json + records.json + Photos 全部照片原图），可通过隔空投送或「存储到文件」保存。恢复时在系统文件选择器中直接选这个 .zip 文件；恢复会覆盖当前全部数据，请谨慎操作。")
            }

            Section {
                LabeledContent("照片缺失记录", value: "\(missingRecords.count) 条")

                Button(role: .destructive) {
                    showCleanupMissingConfirm = true
                } label: {
                    Label("清理缺失照片的记录", systemImage: "exclamationmark.triangle")
                }
                .disabled(missingRecords.isEmpty)
                .confirmationDialog(
                    "清理缺失照片的记录？",
                    isPresented: $showCleanupMissingConfirm,
                    titleVisibility: .visible
                ) {
                    Button("删除 \(missingRecords.count) 条缺图记录", role: .destructive) { performCleanupMissing() }
                    Button("取消", role: .cancel) { }
                } message: {
                    Text("仅删除照片文件缺失的记录，其他记录不受影响；清单来源的记录删除后对应事项会回到未确认。")
                }
            } header: {
                Text("照片完整性")
            } footer: {
                Text("App 启动时只会检查并提示照片缺失，不会自动删除任何记录。只有你在这里手动确认后才会清理缺图记录，文字、名称等内容仍会保留在其余记录中。")
            }
        }
        .navigationTitle("数据管理")
        .navigationBarTitleDisplayMode(.inline)
        .background {
            // 隐藏的文件选择器宿主：由当前页面直接模态弹出系统选择器
            ZipDocumentPicker(
                isPresented: $showDocumentPicker,
                onPicked: { url in
                    releasePendingRestore()
                    pendingRestoreAccess = url.startAccessingSecurityScopedResource()
                    pendingRestoreURL = url
                },
                onCancel: { }
            )
            .frame(width: 1, height: 1)
            .opacity(0.01)
            .allowsHitTesting(false)
        }
        .overlay {
            if isRestoring {
                restoringOverlay
            } else if let url = pendingRestoreURL {
                restoreConfirmOverlay(url: url)
            }
        }
        .alert(item: $alertInfo) { info in
            Alert(
                title: Text(info.title),
                message: Text(info.message),
                dismissButton: .default(Text("好"))
            )
        }
        .sheet(item: $exportItem) { item in
            ExportSheet(url: item.url)
                .presentationDetents([.medium])
        }
    }

    /// 选完备份后的覆盖确认：直接用页面内浮层展示，不依赖系统弹窗/对话框的弹出时机，
    /// 避免从文件选择器返回后确认框被关闭动画吞掉、看起来“没反应”
    private func restoreConfirmOverlay(url: URL) -> some View {
        ZStack {
            Color.black.opacity(0.38)
                .ignoresSafeArea()
                .onTapGesture { releasePendingRestore() }

            VStack(spacing: 14) {
                Image(systemName: "arrow.down.doc.fill")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(.orange)
                Text("恢复备份会覆盖当前全部数据，确定继续？")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text("将用「\(url.lastPathComponent)」中的记录与照片替换当前全部数据；如果恢复失败，原有数据会保留。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 12) {
                    Button {
                        releasePendingRestore()
                    } label: {
                        Text("取消")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)

                    Button {
                        performRestore()
                    } label: {
                        Text("恢复并覆盖")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(.red)
                    .controlSize(.large)
                }
                .padding(.top, 4)
            }
            .padding(22)
            .frame(maxWidth: 360)
            .background(
                Color(.secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 24, style: .continuous)
            )
            .padding(.horizontal, 28)
        }
        .transition(.opacity)
    }

    /// 恢复处理中提示，避免大备份解压/校验期间看起来没有反应
    private var restoringOverlay: some View {
        ZStack {
            Color.black.opacity(0.38)
                .ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView()
                    .controlSize(.large)
                Text("正在恢复备份，请稍候…")
                    .font(.subheadline.weight(.medium))
            }
            .padding(24)
            .background(
                Color(.secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 20, style: .continuous)
            )
        }
        .transition(.opacity)
    }

    private func exportData() {
        do {
            let url = try BackupService.exportBackup(context: modelContext)
            // 使用 item 绑定，确保每次导出都带着已生成的 URL 重新创建分享页
            exportItem = ExportResult(url: url)
        } catch {
            alertInfo = AlertInfo(title: "导出失败", message: error.localizedDescription)
        }
    }

    private func releasePendingRestore() {
        if let url = pendingRestoreURL, pendingRestoreAccess {
            url.stopAccessingSecurityScopedResource()
        }
        pendingRestoreURL = nil
        pendingRestoreAccess = false
    }

    private func performRestore() {
        guard let url = pendingRestoreURL, !isRestoring else { return }
        isRestoring = true
        // 先让「正在恢复」提示渲染出来，再在主线程执行恢复（大备份需要解压和校验）
        DispatchQueue.main.async {
            do {
                let count = try BackupService.importBackup(from: url, context: modelContext)
                releasePendingRestore()
                isRestoring = false
                Haptics.success()
                alertInfo = AlertInfo(title: "恢复完成", message: "已恢复 \(count) 条确认记录。")
            } catch {
                releasePendingRestore()
                isRestoring = false
                alertInfo = AlertInfo(
                    title: "恢复失败",
                    message: "\(error.localizedDescription)\n原有数据已保留。"
                )
            }
        }
    }

    private func performCleanupMissing() {
        let targets = missingRecords
        let count = PhotoHealth.deleteMissingRecords(targets, context: modelContext)
        if count > 0 {
            Haptics.impact(.medium)
            alertInfo = AlertInfo(title: "已清理", message: "已删除 \(count) 条缺图记录，其他记录未受影响。")
        } else {
            alertInfo = AlertInfo(title: "无需清理", message: "当前没有照片缺失的记录。")
        }
    }

    private func performWipe() {
        do {
            try BackupService.wipeAll(context: modelContext)
            Haptics.success()
            alertInfo = AlertInfo(title: "已清空", message: "全部数据已删除。")
        } catch {
            alertInfo = AlertInfo(title: "清空失败", message: error.localizedDescription)
        }
    }
}

/// 设置 → 更多 → 关于（版本与隐私说明）
struct AboutView: View {
    var body: some View {
        List {
            Section("版本") {
                LabeledContent("版本", value: appVersion)
                LabeledContent("最低系统", value: "iOS 26.0")
            }

            Section("隐私说明") {
                VStack(alignment: .leading, spacing: 12) {
                    privacyLine("全部数据（照片、记录、清单、设置）只保存在这台设备上，不上传、不共享。")
                    privacyLine("App 内没有任何联网代码，也不含统计、广告或第三方 SDK。App 图标、强调色等资源都打包在安装包内，不需要联网下载。")
                    privacyLine("只有你主动拍照时才会使用相机；只有打开「每日提醒」时才会申请通知权限。")
                    privacyLine("导出备份时通过系统分享面板，由你自己决定保存或发送到哪里。")
                    privacyLine("安装后如果系统弹出「允许使用无线数据 / 本地网络」之类的询问，那是 iOS 对第三方签名安装 App 的统一提示，与 App 功能无关；选择不允许也不影响任何功能，App 本身不会发起网络请求。")
                }
                .padding(.vertical, 4)
            }
        }
        .navigationTitle("关于")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.1"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "7"
        return "\(version) (\(build))"
    }

    private func privacyLine(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("•")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// 导出结果，供 sheet(item:) 使用，保证分享页拿到最新的 ZIP 地址
private struct ExportResult: Identifiable {
    let id = UUID()
    let url: URL
}

/// 导出完成后的分享面板
struct ExportSheet: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppSettings.accentColorKey) private var accentHex = ThemePalette.defaultAccentHex

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 46))
                    .foregroundStyle(.green)
                Text("备份已生成")
                    .font(.title3.weight(.semibold))

                Text(url.lastPathComponent)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, 24)

                ShareLink(item: url) {
                    Label("分享或存储备份 ZIP", systemImage: "square.and.arrow.up")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .tint(Color(hex: accentHex))
                .padding(.horizontal, 24)

                Text("ZIP 内包含 manifest.json、records.json 与 Photos 全部照片原图，可通过隔空投送、微信或「存储到文件」保存。恢复时请在 App 内选择这个 .zip 文件。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)

                Spacer()
            }
            .padding(.top, 28)
            .navigationTitle("导出")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
