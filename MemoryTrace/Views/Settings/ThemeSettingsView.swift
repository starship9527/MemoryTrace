import SwiftUI

/// 设置 → 主题管理二级页：外观、强调色、清单强调色
struct ThemeSettingsView: View {
    @AppStorage(AppSettings.accentColorKey) private var accentHex = ThemePalette.defaultAccentHex
    @AppStorage(AppSettings.checklistAccentKey) private var checklistHex = ThemePalette.defaultChecklistHex
    @AppStorage(AppSettings.appearanceKey) private var appearanceRaw = AppAppearance.system.rawValue

    var body: some View {
        List {
            Section("外观") {
                Picker("外观", selection: $appearanceRaw) {
                    ForEach(AppAppearance.allCases) { option in
                        Text(option.title).tag(option.rawValue)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("强调色") {
                ThemeColorRow(selectedHex: $accentHex)
                    .padding(.vertical, 4)
            }

            Section("清单强调色") {
                ThemeColorRow(selectedHex: $checklistHex)
                    .padding(.vertical, 4)
            }
        }
        .navigationTitle("主题管理")
        .navigationBarTitleDisplayMode(.inline)
    }
}
