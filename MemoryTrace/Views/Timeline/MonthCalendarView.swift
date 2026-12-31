import SwiftUI

/// 月历：周一为一周第一天，可切换月份、选择日期，有记录的日期下方显示小圆点
struct MonthCalendarView: View {
    @Binding var selectedDate: Date
    @Binding var displayedMonth: Date
    let markedDays: Set<Date>

    @AppStorage(AppSettings.accentColorKey) private var accentHex = ThemePalette.defaultAccentHex

    private var accent: Color { Color(hex: accentHex) }
    private let calendar = Calendar.current
    private let weekdaySymbols = ["一", "二", "三", "四", "五", "六", "日"]

    private var monthStart: Date {
        let comps = calendar.dateComponents([.year, .month], from: displayedMonth)
        return calendar.date(from: comps) ?? displayedMonth
    }

    private var daysInMonth: [Date] {
        guard let range = calendar.range(of: .day, in: .month, for: monthStart) else { return [] }
        return range.compactMap { day in
            calendar.date(byAdding: .day, value: day - 1, to: monthStart)
        }
    }

    /// 周一为第一列时，月初前面需要空出的格数
    private var leadingBlankCount: Int {
        let weekday = calendar.component(.weekday, from: monthStart) // 1 = 周日
        return (weekday + 5) % 7
    }

    var body: some View {
        VStack(spacing: 12) {
            header
            weekdayHeader
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 6) {
                ForEach(0..<leadingBlankCount, id: \.self) { _ in
                    Color.clear
                        .frame(height: 42)
                }
                ForEach(daysInMonth, id: \.self) { day in
                    dayCell(day)
                }
            }
        }
    }

    // MARK: - 月份切换

    private var header: some View {
        HStack {
            Text(Fmt.monthTitle.string(from: displayedMonth))
                .font(.headline)
                .foregroundStyle(.primary)
            Spacer()
            HStack(spacing: 6) {
                monthButton(systemName: "chevron.left", label: "上个月") { shiftMonth(-1) }
                monthButton(systemName: "chevron.right", label: "下个月") { shiftMonth(1) }
            }
        }
    }

    private func monthButton(systemName: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(accent)
                .frame(width: 34, height: 34)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: Circle())
        .accessibilityLabel(label)
    }

    private func shiftMonth(_ delta: Int) {
        if let newMonth = calendar.date(byAdding: .month, value: delta, to: monthStart) {
            withAnimation(.snappy) {
                displayedMonth = newMonth
            }
        }
    }

    private var weekdayHeader: some View {
        HStack(spacing: 4) {
            ForEach(weekdaySymbols, id: \.self) { symbol in
                Text(symbol)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: - 日期格

    private func dayCell(_ day: Date) -> some View {
        let dayNumber = calendar.component(.day, from: day)
        let isSelected = calendar.isDate(day, inSameDayAs: selectedDate)
        let isToday = calendar.isDateInToday(day)
        let hasMark = markedDays.contains(calendar.startOfDay(for: day))

        return Button {
            Haptics.impact(.light)
            selectedDate = calendar.startOfDay(for: day)
        } label: {
            VStack(spacing: 1) {
                ZStack {
                    // 圆始终存在，只切换透明度，避免插入/移除视图造成闪烁
                    Circle()
                        .fill(accent)
                        .frame(width: 34, height: 34)
                        .opacity(isSelected ? 1 : 0)
                    Text("\(dayNumber)")
                        .font(.subheadline.weight(isSelected || isToday ? .bold : .regular).monospacedDigit())
                        .foregroundStyle(isSelected ? Color.white : (isToday ? accent : Color.primary))
                }
                .frame(width: 34, height: 34)
                Circle()
                    .fill(hasMark ? accent : Color.clear)
                    .frame(width: 5, height: 5)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .contentShape(Rectangle())
            // 选中态切换时不做任何隐式颜色/透明度动画，避免黑白文字切换瞬间闪一下
            .transaction { transaction in
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
            .animation(nil, value: isSelected)
        }
        .buttonStyle(CalendarDayButtonStyle())
        .accessibilityLabel(accessibilityText(day: day, hasMark: hasMark))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func accessibilityText(day: Date, hasMark: Bool) -> String {
        var text = Fmt.monthDayWeekday.string(from: day)
        if hasMark {
            text += "，有记录"
        }
        return text
    }
}

/// 日历日期按钮：去掉系统按压高亮，避免选中切换时文字闪一下
private struct CalendarDayButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}
