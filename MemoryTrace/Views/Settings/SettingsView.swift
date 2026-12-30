import SwiftUI

/// 通用提示信息
struct AlertInfo: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

/// 设置页：主题（外观 / 强调色 / 清单强调色）、事项与清单、提醒与拍摄、更多（数据管理 / 关于）
struct SettingsView: View {
    @AppStorage(AppSettings.reminderEnabledKey) private var reminderEnabled = false
    @AppStorage(AppSettings.reminderMinutesKey) private var reminderMinutes = 20 * 60
    @AppStorage(AppSettings.watermarkKey) private var watermarkEnabled = false
    @AppStorage(AppSettings.accentColorKey) private var accentHex = ThemePalette.defaultAccentHex
    @AppStorage(AppSettings.checklistAccentKey) private var checklistHex = ThemePalette.defaultChecklistHex
    @AppStorage(AppSettings.appearanceKey) private var appearanceRaw = AppAppearance.system.rawValue

    @State private var alertInfo: AlertInfo?

    var body: some View {
        NavigationStack {
            List {
                themeSection
                managementSection
                reminderSection

                Section("更多") {
                    NavigationLink {
                        DataManagementView()
                    } label: {
                        Label("数据管理", systemImage: "externaldrive")
                    }
                    NavigationLink {
                        AboutView()
                    } label: {
                        Label("关于", systemImage: "info.circle")
                    }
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
        }
    }

    // MARK: - 主题

    private var themeSection: some View {
        Section("主题") {
            Picker("外观", selection: $appearanceRaw) {
                ForEach(AppAppearance.allCases) { option in
                    Text(option.title).tag(option.rawValue)
                }
            }
            .pickerStyle(.segmented)

            VStack(alignment: .leading, spacing: 10) {
                Text("强调色")
                    .font(.subheadline)
                ThemeColorRow(selectedHex: $accentHex)
            }
            .padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 10) {
                Text("清单强调色")
                    .font(.subheadline)
                ThemeColorRow(selectedHex: $checklistHex)
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: - 事项与清单

    private var managementSection: some View {
        Section("事项与清单") {
            NavigationLink {
                PresetManagementView()
            } label: {
                Label("预设事项管理", systemImage: "square.grid.2x2")
            }
            NavigationLink {
                ChecklistManagementView()
            } label: {
                Label("检查清单管理", systemImage: "checklist")
            }
        }
    }

    // MARK: - 提醒与拍摄

    private var reminderSection: some View {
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
}

/// 一行可点的主题色圆点
struct ThemeColorRow: View {
    @Binding var selectedHex: String

    var body: some View {
        HStack(spacing: 8) {
            ForEach(ThemePalette.options) { option in
                Button {
                    selectedHex = option.hex
                    Haptics.impact(.light)
                } label: {
                    Circle()
                        .fill(Color(hex: option.hex))
                        .frame(width: 27, height: 27)
                        .overlay {
                            if selectedHex == option.hex {
                                Image(systemName: "checkmark")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(Color.contrastingText(on: option.hex))
                            }
                        }
                        .overlay(
                            Circle()
                                .stroke(Color(.separator).opacity(0.4), lineWidth: 0.5)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.name)
                .accessibilityAddTraits(selectedHex == option.hex ? .isSelected : [])
            }
        }
    }
}
