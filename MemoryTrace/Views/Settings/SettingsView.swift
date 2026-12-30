import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// 通用提示信息
struct AlertInfo: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

/// 设置页：预设事项管理、清单管理、每日提醒、照片水印、数据导出/恢复/清空、关于
struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext

    @AppStorage(AppSettings.reminderEnabledKey) private var reminderEnabled = false
    @AppStorage(AppSettings.reminderMinutesKey) private var reminderMinutes = 20 * 60
    @AppStorage(AppSettings.watermarkKey) private var watermarkEnabled = false

    @State private var alertInfo: AlertInfo?
    @State private var exportURL: URL?
    @State private var showExportSheet = false
    @State private var showImporter = false
    @State private var pendingRestoreURL: URL?
    @State private var showRestoreConfirm = false
    @State private var showWipeConfirm = false

    var body: some View {
        NavigationStack {
            List {
                Section("事项与清单") {
                    NavigationLink {
                        PresetManagementView()
                    } label: {
                        Label("预设事项", systemImage: "square.grid.2x2")
                    }
                    NavigationLink {
                        ChecklistManagementView()
                    } label: {
                        Label("清单管理", systemImage: "checklist")
                    }
                }

                Section("提醒与拍摄") {
                    Toggle(isOn: $reminderEnabled) {
                        Label("每日提醒", systemImage: "bell.badge")
                    }
                    .onChange(of: reminderEnabled) { _, newValue in
                        handleReminderToggle(newValue)
                    }

                    if reminderEnabled {
                        DatePicker("提醒时间", selection: reminderDateBinding, displayedComponents: .hourAndMinute)
                    }

                    Toggle(isOn: $watermarkEnabled) {
                        Label("照片时间水印", systemImage: "text.below.photo")
                    }
                }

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
                    Text("导出内容为一个文件夹（backup.json + 全部照片），可通过隔空投送或「存储到文件」保存。恢复会覆盖当前全部数据。")
                }

                Section("关于") {
                    LabeledContent("版本", value: appVersion)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("隐私说明")
                            .foregroundStyle(.primary)
                        Text("所有数据（照片、记录、清单）仅保存在本机，App 不联网、不上传任何内容。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            }
            .navigationTitle("设置")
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
    }

    // MARK: - 版本号

    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }

    // MARK: - 每日提醒

    private var reminderDateBinding: Binding<Date> {
        Binding(
            get: {
                let cal = Calendar.current
                return cal.date(
                    bySettingHour: reminderMinutes / 60,
                    minute: reminderMinutes % 60,
                    second: 0,
                    of: Date()
                ) ?? Date()
            },
            set: { newDate in
                let comps = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                let hour = comps.hour ?? 20
                let minute = comps.minute ?? 0
                reminderMinutes = hour * 60 + minute
                if reminderEnabled {
                    NotificationService.scheduleDaily(hour: hour, minute: minute)
                }
            }
        )
    }

    private func handleReminderToggle(_ enabled: Bool) {
        if enabled {
            let hour = reminderMinutes / 60
            let minute = reminderMinutes % 60
            Task {
                let granted = await NotificationService.requestAuthorization()
                if granted {
                    NotificationService.scheduleDaily(hour: hour, minute: minute)
                } else {
                    reminderEnabled = false
                    alertInfo = AlertInfo(
                        title: "通知权限未开启",
                        message: "请到「设置 → 通知 → 记忆回溯」允许通知，再回来打开每日提醒。"
                    )
                }
            }
        } else {
            NotificationService.cancel()
        }
    }

    // MARK: - 数据管理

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

/// 导出完成后的分享面板
struct ExportSheet: View {
    let url: URL?
    @Environment(\.dismiss) private var dismiss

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
                    .tint(.blue)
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
