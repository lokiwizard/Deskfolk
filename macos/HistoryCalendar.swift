import SwiftUI

struct HistoryCalendarButton: View {
    let room: Int
    let fullHistory: Bool
    let selection: HistoryPeriod?
    let archived: Bool
    let choose: (HistoryPeriod) -> Void
    @State private var presented = false

    var body: some View {
        Button { presented.toggle() } label: {
            if archived { Text(L("按日期查看聊天记录")) }
            else { ActionGlyph(symbol: "calendar") }
        }
        .buttonStyle(.borderless)
        .foregroundStyle(archived || presented || selection != nil ? Office.accent : Color.secondary)
        .help(L("按日期查看聊天记录")).accessibilityLabel(L("按日期查看聊天记录"))
        .accessibilityIdentifier("chat.history")
        .popover(isPresented: $presented, arrowEdge: .top) {
            MonthCalendar(room: room, fullHistory: fullHistory, selection: selection) { period in
                presented = false
                choose(period)
            }
            .environment(\.locale, Locale(identifier: InterfaceLanguage.code(InterfaceLanguage.selected)))
        }
    }
}

private struct MonthCalendar: View {
    @EnvironmentObject private var store: Workspace
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var zone
    let room: Int
    let fullHistory: Bool
    let selection: HistoryPeriod?
    let choose: (HistoryPeriod) -> Void

    @State private var displayedMonth: HistoryPeriod?
    @State private var loadedMonth: DateInterval?
    @State private var activity: CalendarActivity?
    @State private var error: String?
    @State private var retry = 0

    private var calendar: Calendar {
        var result = Calendar(identifier: .gregorian)
        result.locale = locale
        result.timeZone = zone
        result.firstWeekday = Calendar.current.firstWeekday
        return result
    }

    private var month: HistoryPeriod {
        if let displayedMonth { return displayedMonth }
        let today = calendar.dateComponents([.year,.month], from: Date())
        return HistoryPeriod(year: selection?.year ?? today.year!, month: selection?.month ?? today.month!)
    }

    private var yearChoices: ClosedRange<Int> {
        let years = [activity?.firstCreated, activity?.lastCreated].compactMap { $0 }.map {
            calendar.component(.year, from: Date(timeIntervalSince1970: $0))
        } + [month.year, calendar.component(.year, from: Date())]
        return years.min()!...years.max()!
    }

    var body: some View {
        let cal = calendar
        let interval = month.interval(in: cal)!
        let boundaries = Self.boundaries(in: interval, calendar: cal)
        let days = Array(boundaries.dropLast())
        let firstSlot = (cal.component(.weekday, from: interval.start) - cal.firstWeekday + 7) % 7
        let weekdays = cal.veryShortStandaloneWeekdaySymbols
        let latest = store.data.rooms.first { $0.id == room }?.updated
        VStack(spacing: 10) {
            HStack(spacing: 5) {
                Menu {
                    Picker(L("年份"), selection: Binding(get: { month.year }, set: { displayedMonth = HistoryPeriod(year: $0, month: month.month) })) {
                        ForEach(Array(yearChoices.reversed()), id: \.self) { Text(verbatim: String($0)).tag($0) }
                    }
                    Picker(L("月份"), selection: Binding(get: { month.month! }, set: { displayedMonth = HistoryPeriod(year: month.year, month: $0) })) {
                        ForEach(1...12, id: \.self) { Text(verbatim: cal.standaloneMonthSymbols[$0 - 1]).tag($0) }
                    }
                } label: {
                    Text(interval.start, format: .dateTime.year().month(.wide)).officeFont(.headline)
                }.menuStyle(.borderlessButton).fixedSize()
                Spacer()
                arrow(-1, systemImage: "chevron.left", title: L("上个月"))
                arrow(1, systemImage: "chevron.right", title: L("下个月"))
            }
            VStack(spacing: 3) {
                let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 7)
                LazyVGrid(columns: columns, spacing: 2) {
                    ForEach(0..<7, id: \.self) { index in
                        Text(verbatim: weekdays[(cal.firstWeekday - 1 + index) % 7])
                            .officeFont(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity).frame(height: 22)
                            .accessibilityHidden(true)
                    }
                    ForEach(0..<firstSlot, id: \.self) { _ in Color.clear.frame(height: 32).accessibilityHidden(true) }
                    ForEach(days, id: \.self) { date in
                        let hasMessages = loadedMonth == interval && activity?.days.contains(Int(date.timeIntervalSince1970)) == true
                        let day = cal.component(.day, from: date)
                        let key = HistoryPeriod(year: month.year, month: month.month, day: day)
                        let selected = selection == key
                        Button { choose(key) } label: {
                            VStack(spacing: 2) {
                                Text(verbatim: String(day)).officeFont(size: 13, weight: selected ? .semibold : .regular).monospacedDigit()
                                Circle().fill(hasMessages ? Office.accent : Color.clear).frame(width: 4, height: 4)
                            }
                            .frame(maxWidth: .infinity).frame(height: 32)
                            .background { if selected { RoundedRectangle(cornerRadius: 7).fill(Office.selection) } }
                            .foregroundStyle(selected || cal.isDateInToday(date) ? Office.accent : Color.primary)
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        .accessibilityLabel(Text(date, format: .dateTime.year().month(.wide).day()))
                        .accessibilityValue(hasMessages ? L("有聊天记录") : "")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
            Divider()
            HStack {
                Button(L("查看全年")) { choose(HistoryPeriod(year: month.year)) }
                Button(L("查看整月")) { choose(month) }
                Spacer()
                Button(L("今天")) {
                    let now = cal.dateComponents([.year,.month,.day], from: Date())
                    choose(HistoryPeriod(year: now.year!, month: now.month, day: now.day))
                }
            }.controlSize(.small)
            if let error {
                HStack { Text(error).foregroundStyle(.secondary); Button(L("重试")) { retry += 1 } }.officeFont(.caption)
            }
        }
        .padding(14).frame(width: 288)
        .task(id: Request(month: interval, room: room, full: fullHistory, updated: latest, retry: retry)) {
            error = nil
            do {
                let result = try await store.calendarActivity(in: room, boundaries: boundaries, full: fullHistory)
                guard !Task.isCancelled, store.currentRoom?.id == room else { return }
                loadedMonth = interval
                activity = result
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }

    private func arrow(_ step: Int, systemImage: String, title: String) -> some View {
        Button {
            if let start = month.interval(in: calendar)?.start, let date = calendar.date(byAdding: .month, value: step, to: start) {
                displayedMonth = HistoryPeriod(year: calendar.component(.year, from: date), month: calendar.component(.month, from: date))
            }
        } label: { Image(systemName: systemImage).frame(width: 22, height: 22).contentShape(Rectangle()) }
        .buttonStyle(.borderless).accessibilityLabel(title).help(title)
    }

    private static func boundaries(in month: DateInterval, calendar: Calendar) -> [Date] {
        var days = [month.start]
        while let start = days.last, start < month.end, let end = calendar.dateInterval(of: .day, for: start)?.end, end > start {
            days.append(end)
        }
        return days
    }

    private struct Request: Hashable {
        let month: DateInterval
        let room: Int
        let full: Bool
        let updated: Double?
        let retry: Int
    }
}
