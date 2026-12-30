import SwiftUI

/// 外观模式：跟随系统 / 浅色 / 深色
enum AppAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// 主题可选颜色
struct ThemeColorOption: Identifiable, Hashable {
    let id: String
    let name: String
    let hex: String
}

/// 主题色板：全局强调色（默认蓝）与清单强调色（默认黄）
enum ThemePalette {
    static let options: [ThemeColorOption] = [
        ThemeColorOption(id: "#0A84FF", name: "蓝色", hex: "#0A84FF"),
        ThemeColorOption(id: "#64D2FF", name: "青色", hex: "#64D2FF"),
        ThemeColorOption(id: "#30D158", name: "绿色", hex: "#30D158"),
        ThemeColorOption(id: "#FFD60A", name: "黄色", hex: "#FFD60A"),
        ThemeColorOption(id: "#FF9F0A", name: "橙色", hex: "#FF9F0A"),
        ThemeColorOption(id: "#FF453A", name: "红色", hex: "#FF453A"),
        ThemeColorOption(id: "#FF375F", name: "粉色", hex: "#FF375F"),
        ThemeColorOption(id: "#BF5AF2", name: "紫色", hex: "#BF5AF2"),
        ThemeColorOption(id: "#5E5CE6", name: "靛色", hex: "#5E5CE6")
    ]

    static let defaultAccentHex = "#0A84FF"
    static let defaultChecklistHex = "#FFD60A"
}
