import Foundation

/// 统一的日期格式化（全 App 简体中文显示）
enum Fmt {
    private static func make(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = format
        return formatter
    }

    /// 12月30日 星期三
    static let monthDayWeekday = make("M月d日 EEEE")
    /// 15:30
    static let time = make("HH:mm")
    /// 12月30日 15:30
    static let monthDayTime = make("M月d日 HH:mm")
    /// 2026年12月30日 15:30
    static let full = make("yyyy年M月d日 HH:mm")
    /// 2026年12月
    static let monthTitle = make("yyyy年M月")
    /// 2026-12-30 15:30（照片水印）
    static let watermark = make("yyyy-MM-dd HH:mm")
    /// 20261230-153000（备份文件夹名）
    static let fileStamp = make("yyyyMMdd-HHmmss")

    /// 列表用：今天 15:30 / 昨天 22:10 / 12月30日 15:30
    static func listTime(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            return "今天 " + time.string(from: date)
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return "昨天 " + time.string(from: date)
        }
        return monthDayTime.string(from: date)
    }
}

/// UserDefaults / AppStorage 的键
enum AppSettings {
    static let watermarkKey = "watermarkEnabled"
    static let reminderEnabledKey = "dailyReminderEnabled"
    static let reminderMinutesKey = "dailyReminderMinutes"
    static let accentColorKey = "themeAccentColor"
    static let checklistAccentKey = "themeChecklistAccentColor"
    static let appearanceKey = "themeAppearance"
}
