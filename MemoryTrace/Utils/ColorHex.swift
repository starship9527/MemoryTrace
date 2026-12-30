import Foundation
import SwiftUI

/// 清单可选颜色
struct ChecklistColorOption: Identifiable {
    let id: String
    let name: String
    let hex: String
}

enum ChecklistPalette {
    static let colors: [ChecklistColorOption] = [
        ChecklistColorOption(id: "#0A84FF", name: "蓝色", hex: "#0A84FF"),
        ChecklistColorOption(id: "#30D158", name: "绿色", hex: "#30D158"),
        ChecklistColorOption(id: "#FF9F0A", name: "橙色", hex: "#FF9F0A"),
        ChecklistColorOption(id: "#BF5AF2", name: "紫色", hex: "#BF5AF2"),
        ChecklistColorOption(id: "#FF375F", name: "粉色", hex: "#FF375F"),
        ChecklistColorOption(id: "#64D2FF", name: "青色", hex: "#64D2FF")
    ]
}

extension Color {
    /// 从 "#RRGGBB" 创建颜色
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        if cleaned.count == 6 {
            let r = Double((value & 0xFF0000) >> 16) / 255.0
            let g = Double((value & 0x00FF00) >> 8) / 255.0
            let b = Double(value & 0x0000FF) / 255.0
            self.init(red: r, green: g, blue: b)
        } else {
            self.init(red: 0.04, green: 0.52, blue: 1.0)
        }
    }
}
