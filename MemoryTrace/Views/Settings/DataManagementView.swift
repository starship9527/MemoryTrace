import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// 设置 → 更多 → 数据管理（导出 / 恢复 / 清空），单独成页避免误触
struct DataManagementView: View {
    @Environment(\.modelContext) private var modelContext

    @State private var alertInfo: AlertInfo?
    @State private var exportURL: URL?
    @State private var showExportSheet = false
    @State private var showImporter = false
    @State private var pendingRestoreURL: URL?
    @State private var showRestoreConfirm = false
    @State private var showWipeConfirm = false

    var body: some View {
        List {
            Section {
                Button {
                    exportData()
                } label: {
                    Label("导出全部数据", systemImage: "square.and.arrow.up")
                }

                Button {
                    showImporter = true
                } label: {
                    Label("从备份恢复", systemImage: "arrow.down.doc")
                }
                .confirmationDialog(
                    "恢复备份会覆盖当前全部数据，确定继续？",
                    isPresented: $showRestoreConfirm,
                    titleVisibility: .visible
                ) {
                    Button("恢复并覆盖", role: .destructive) { performRestore() }
                    Button("取消", role: .cancel) { pendingRestoreURL = nil }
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
                Text("导出内容为一个文件夹（backup.json + 全部照片），可通过隔空投送或「存储到文件」保存。恢复会覆盖当前全部数据，请谨慎操作。")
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
        .sheet(isPresented: $showExportSheet) {
            ExportSheet(url: exportURL)
                .presentationDetents([.medium])
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    pendingRestoreURL = url
                    showRestoreConfirm = true
                }
            case .failure(let error):
                alertInfo = AlertInfo(title: "无法读取备份", message: error.localizedDescription)
            }
        }
    }

    private func exportData() {
        do {
            let url = try BackupService.exportAll(context: modelContext)
            exportURL = url
            showExportSheet = true
        } catch {
            alertInfo = AlertInfo(title: "导出失败", message: error.localizedDescription)
        }
    }

    private func performRestore() {
        guard let url = pendingRestoreURL else { return }
        pendingRestoreURL = nil
        let started = url.startAccessingSecurityScopedResource()
        defer {
            if started {
                url.stopAccessingSecurityScopedResource()
            }
        }
        do {
            let count = try BackupService.restore(from: url, context: modelContext)
            Haptics.success()
            alertInfo = AlertInfo(title: "恢复完成", message: "已恢复 \(count) 条确认记录。")
        } catch {
            alertInfo = AlertInfo(
                title: "恢复失败",
                message: "备份文件不完整或已损坏。\n\(error.localizedDescription)"
            )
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
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "2"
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

/// 导出完成后的分享面板
struct ExportSheet: View {
    let url: URL?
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

                if let url {
                    Text(url.lastPathComponent)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 24)

                    ShareLink(item: url) {
                        Label("分享备份文件夹", systemImage: "square.and.arrow.up")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    // 导出面板属于内容层：用普通实心强调按钮，不用玻璃
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .tint(Color(hex: accentHex))
                    .padding(.horizontal, 24)
                }

                Text("包含 backup.json 与全部照片，可通过隔空投送或「存储到文件」保存。")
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
