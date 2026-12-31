import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// 设置 → 更多 → 数据管理（导出 / 恢复 / 清空），单独成页避免误触
struct DataManagementView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Confirmation.capturedAt, order: .reverse) private var allConfirmations: [Confirmation]

    @State private var alertInfo: AlertInfo?
    @State private var exportItem: ExportResult?
    @State private var showDocumentPicker = false
    @State private var pendingRestoreURL: URL?
    @State private var pendingRestoreAccess = false
    @State private var showRestoreConfirm = false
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
                .sheet(
                    isPresented: $showDocumentPicker,
                    onDismiss: {
                        // 文件选择器收起后，如果已选到文件，稍等再弹覆盖确认，避免弹窗被关闭动画吞掉
                        guard pendingRestoreURL != nil else { return }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            if pendingRestoreURL != nil {
                                showRestoreConfirm = true
                            }
                        }
                    }
                ) {
                    ZipDocumentPicker(
                        onPicked: { url in
                            releasePendingRestore()
                            pendingRestoreAccess = url.startAccessingSecurityScopedResource()
                            pendingRestoreURL = url
                            showDocumentPicker = false
                        },
                        onCancel: {
                            showDocumentPicker = false
                        }
                    )
                    .ignoresSafeArea()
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

            Section {
                diagnosticRow("Bundle ID", value: Bundle.main.bundleIdentifier ?? "未知")
                diagnosticRow(
                    "版本 / Build",
                    value: "\(InstallFingerprintStore.currentVersion) (\(InstallFingerprintStore.currentBuild))"
                )
                diagnosticRow(
                    "数据库路径",
                    value: modelContext.container.configurations.first?.url.path ?? "未知"
                )
                diagnosticRow("当前签名 App Groups", value: AppEntitlements.diagnosticText())
                diagnosticRow("旧库迁移（本次启动）", value: StoreMigrator.lastOutcome.diagnosticText)
                if let snapshot = InstallFingerprintStore.latestSnapshot() {
                    diagnosticRow(
                        "本次启动记录",
                        value: snapshot.isFirstRecorded ? "首次记录" : "第 \(snapshot.record.launchCount) 次启动"
                    )
                    diagnosticRow(
                        "安装包容器 UUID（当前）",
                        value: snapshot.record.current.bundleContainerId ?? "无法解析"
                    )
                    diagnosticRow(
                        "安装包容器 UUID（上次不同安装）",
                        value: snapshot.record.previous?.bundleContainerId ?? "无记录"
                    )
                    diagnosticRow(
                        "数据容器 UUID（当前）",
                        value: snapshot.record.current.dataContainerId ?? "无法解析"
                    )
                    diagnosticRow(
                        "数据容器 UUID（上次不同安装）",
                        value: snapshot.record.previous?.dataContainerId ?? "无记录"
                    )
                    diagnosticRow(
                        "安装包容器是否变化（辅助）",
                        value: changeText(snapshot.bundleContainerChanged)
                    )
                    diagnosticRow(
                        "数据容器是否变化（辅助）",
                        value: changeText(snapshot.dataContainerChanged)
                    )
                    diagnosticRow(
                        "Build 是否变化（辅助）",
                        value: changeText(snapshot.buildChanged)
                    )
                    diagnosticRow(
                        "首次记录时间",
                        value: Fmt.full.string(from: snapshot.record.firstRecordedAt)
                    )
                    diagnosticRow(
                        "最近启动时间",
                        value: Fmt.full.string(from: snapshot.record.lastRecordedAt)
                    )
                } else {
                    Text("尚无安装指纹记录")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                diagnosticRow("照片缺失记录", value: "\(missingRecords.count) 条")
                diagnosticRow("照片文件数", value: "\(PhotoStore.primaryPhotoCount) 张")
                diagnosticRow("照片目录", value: PhotoStore.supportDirectory.path)
            } header: {
                Text("存储与安装诊断")
            } footer: {
                Text("安装指纹与容器 UUID 仅用于诊断展示，帮助在真机上核实覆盖安装 / 重装时的实际行为；App 不会仅凭这些信息自动删除任何数据。数据库路径用于确认 SwiftData 实际使用的容器：正常情况下应在 App 沙盒的 Library/Application Support 下；若显示在 Containers/Shared/AppGroup 下，说明第三方签名注入了 App Groups。")
            }
        }
        .navigationTitle("数据管理")
        .navigationBarTitleDisplayMode(.inline)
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
        .confirmationDialog(
            "恢复备份会覆盖当前全部数据，确定继续？",
            isPresented: $showRestoreConfirm,
            titleVisibility: .visible
        ) {
            Button("恢复并覆盖", role: .destructive) { performRestore() }
            Button("取消", role: .cancel) { releasePendingRestore() }
        } message: {
            if let url = pendingRestoreURL {
                Text("将用「\(url.lastPathComponent)」中的记录与照片替换当前全部数据；如果恢复失败，原有数据会保留。")
            } else {
                Text("将用所选备份文件中的记录与照片替换当前全部数据；如果恢复失败，原有数据会保留。")
            }
        }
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
        guard let url = pendingRestoreURL else { return }
        defer { releasePendingRestore() }
        do {
            let count = try BackupService.importBackup(from: url, context: modelContext)
            Haptics.success()
            alertInfo = AlertInfo(title: "恢复完成", message: "已恢复 \(count) 条确认记录。")
        } catch {
            alertInfo = AlertInfo(
                title: "恢复失败",
                message: "备份文件不完整或已损坏。\n\(error.localizedDescription)"
            )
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

    private func changeText(_ value: Bool?) -> String {
        switch value {
        case .some(true): return "是"
        case .some(false): return "否"
        case .none: return "未知（首次记录或无法解析）"
        }
    }

    private func diagnosticRow(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.monospaced())
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(.vertical, 2)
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
                // 导出面板属于内容层：用普通实心强调按钮，不用玻璃
                .buttonStyle(.borderedProminent)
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
