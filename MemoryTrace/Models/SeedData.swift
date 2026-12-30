import Foundation
import SwiftData

/// 首次启动时写入的默认数据：预设事项 + 两套示例清单
enum SeedData {
    private static let seededKey = "didSeedInitialData.v1"

    static func seedIfNeeded(context: ModelContext) {
        guard !UserDefaults.standard.bool(forKey: seededKey) else { return }

        let existingPresets = (try? context.fetch(FetchDescriptor<PresetItem>())) ?? []
        if existingPresets.isEmpty {
            let presets: [(String, String)] = [
                ("钥匙", "🔑"),
                ("钱包", "👛"),
                ("门窗", "🚪"),
                ("电源", "🔌"),
                ("药箱", "💊"),
                ("宠物喂食", "🐾"),
                ("燃气灶", "🔥"),
                ("充电器", "🔋")
            ]
            for (index, preset) in presets.enumerated() {
                context.insert(PresetItem(name: preset.0, emoji: preset.1, sortOrder: index))
            }
        }

        let existingChecklists = (try? context.fetch(FetchDescriptor<Checklist>())) ?? []
        if existingChecklists.isEmpty {
            let defaults: [(name: String, emoji: String, colorHex: String, items: [String])] = [
                ("出门清单", "🚪", "#0A84FF", ["门锁", "窗户", "燃气灶", "电源", "钥匙"]),
                ("睡前清单", "🌙", "#5E5CE6", ["门锁", "窗户", "充电器", "闹钟"])
            ]
            for (index, entry) in defaults.enumerated() {
                let checklist = Checklist(name: entry.name, emoji: entry.emoji, colorHex: entry.colorHex, sortOrder: index)
                context.insert(checklist)
                for (itemIndex, itemName) in entry.items.enumerated() {
                    context.insert(
                        ChecklistItem(
                            checklistId: checklist.id,
                            name: itemName,
                            emoji: EmojiMatcher.match(itemName, fallback: "📌"),
                            sortOrder: itemIndex
                        )
                    )
                }
            }
        }

        try? context.save()
        UserDefaults.standard.set(true, forKey: seededKey)
    }
}
