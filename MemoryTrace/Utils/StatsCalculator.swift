import Foundation

/// 动态页顶部统计
enum StatsCalculator {
    struct Summary {
        /// 连续完成天数：从今天（今天还没有记录则从昨天）往回数，至少有一条确认的天数
        let streak: Int
        /// 本月完成率：本月有清单完成的天数 ÷ 本月已过天数
        let monthRatePercent: Int
    }

    static func summary(
        confirmations: [Confirmation],
        completions: [ChecklistCompletion],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Summary {
        // 连续天数
        let days = Set(confirmations.map { calendar.startOfDay(for: $0.capturedAt) })
        var streak = 0
        var cursor = calendar.startOfDay(for: now)
        if !days.contains(cursor), let yesterday = calendar.date(byAdding: .day, value: -1, to: cursor) {
            cursor = yesterday
        }
        while days.contains(cursor) {
            streak += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
        }

        // 本月完成率
        let nowComponents = calendar.dateComponents([.year, .month], from: now)
        let completedDays = Set(completions.compactMap { completion -> Date? in
            let day = calendar.startOfDay(for: completion.day)
            let comps = calendar.dateComponents([.year, .month], from: day)
            guard comps.year == nowComponents.year, comps.month == nowComponents.month else { return nil }
            return day
        })
        let elapsedDays = calendar.component(.day, from: now)
        let rate: Int
        if elapsedDays > 0 {
            rate = Int((Double(completedDays.count) / Double(elapsedDays) * 100).rounded())
        } else {
            rate = 0
        }
        return Summary(streak: streak, monthRatePercent: max(0, min(rate, 100)))
    }
}
