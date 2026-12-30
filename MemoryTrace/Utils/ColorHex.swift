import Foundation
import SwiftUI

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

    /// 解析 "#RRGGBB" 为 0...1 的 RGB 分量
    static func rgbComponents(hex: String) -> (r: Double, g: Double, b: Double) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        guard cleaned.count == 6 else { return (0.04, 0.52, 1.0) }
        return (
            Double((value & 0xFF0000) >> 16) / 255.0,
            Double((value & 0x00FF00) >> 8) / 255.0,
            Double(value & 0x0000FF) / 255.0
        )
    }

    /// 放在该色块上的文字颜色（浅色块用深色字，深色块用白字）
    static func contrastingText(on hex: String) -> Color {
        let c = rgbComponents(hex: hex)
        let luminance = 0.299 * c.r + 0.587 * c.g + 0.114 * c.b
        return luminance > 0.62 ? Color.black.opacity(0.85) : Color.white
    }

    /// 做文字色用的强调色：浅色背景上压暗一点，深色背景上提亮一点，保证可读
    static func accentText(hex: String, scheme: ColorScheme) -> Color {
        var c = rgbComponents(hex: hex)
        if scheme == .dark {
            c.r = min(1, c.r * 1.12 + 0.06)
            c.g = min(1, c.g * 1.12 + 0.06)
            c.b = min(1, c.b * 1.12 + 0.06)
        } else {
            c.r *= 0.72
            c.g *= 0.72
            c.b *= 0.72
        }
        return Color(red: c.r, green: c.g, blue: c.b)
    }
}
