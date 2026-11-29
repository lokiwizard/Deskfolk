import SwiftUI

struct HistoryPeriod: Hashable {
    var year: Int
    var month: Int?
    var day: Int?

    func interval(in calendar: Calendar) -> DateInterval? {
        let components = DateComponents(year: year, month: month ?? 1, day: day ?? 1)
        guard let date = calendar.date(from: components) else { return nil }
        return calendar.dateInterval(of: day != nil ? .day : month != nil ? .month : .year, for: date)
    }
}

struct ChatHistory: View {
    @Environment(\.timeZone) private var zone
    let room: Int
    let period: HistoryPeriod
    let fullHistory: Bool
    let close: () -> Void

    var body: some View {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let interval = period.interval(in: calendar)!
        return VStack(spacing: 0) {
            HStack {
                Image(systemName: "calendar").foregroundStyle(.secondary)
                if period.day != nil { Text(interval.start, format: .dateTime.year().month(.wide).day()) }
                else if period.month != nil { Text(interval.start, format: .dateTime.year().month(.wide)) }
                else { Text(verbatim: String(period.year)) }
                Spacer()
                Button(L("回到最新消息"), action: close).buttonStyle(.link)
            }.officeFont(.callout).padding(.horizontal, 14).padding(.vertical, 8).background(Office.sidebar)
            Divider()
            HistoryResults(room: room, interval: interval, fullHistory: fullHistory)
                .id(FilterKey(room: room, interval: interval, full: fullHistory))
        }
    }

    private struct FilterKey: Hashable {
        let room: Int
        let interval: DateInterval
        let full: Bool
    }
}

private struct HistoryResults: View {
    @EnvironmentObject private var store: Workspace
    let room: Int
    let interval: DateInterval
    let fullHistory: Bool

    @State private var cursors = [0]
    @State private var anchor = 0
    @State private var page: DatedMessages?
    @State private var error: String?
    @State private var retry = 0

    var body: some View {
        VStack(spacing: 0) {
            if let error {
                VStack(spacing: 8) {
                    Text(error).foregroundStyle(.secondary)
                    Button(L("重试")) { self.error = nil; retry += 1 }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let page {
                if page.messages.isEmpty {
                    EmptyViewState(icon: "calendar", title: L("这段时间没有消息"))
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 18) {
                            ForEach(Array(page.messages.enumerated()), id: \.element.id) { index, post in
                                let date = Date(timeIntervalSince1970: post.created)
                                if index == 0 || !Calendar.current.isDate(date, inSameDayAs: Date(timeIntervalSince1970: page.messages[index-1].created)) {
                                    Text(date, format: .dateTime.year().month().day()).officeFont(.caption)
                                        .foregroundStyle(.secondary).frame(maxWidth: .infinity)
                                }
                                PostRow(m: post, fullHistory: fullHistory)
                            }
                        }.padding(.horizontal, 22).padding(.vertical, 14)
                    }.id(cursors.last)
                }
                if cursors.count > 1 || page.hasMore {
                    Divider()
                    HStack {
                        Button(L("上一页")) { self.page = nil; cursors.removeLast() }.disabled(cursors.count == 1)
                        Spacer()
                        Text(LF("第 %ld 页", cursors.count)).officeFont(.caption).monospacedDigit()
                        Spacer()
                        Button(L("下一页")) {
                            if let last = page.messages.last { self.page = nil; cursors.append(last.id) }
                        }.disabled(!page.hasMore)
                    }.controlSize(.small).padding(.horizontal, 16).padding(.vertical, 6)
                }
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: [cursors.last ?? 0, retry]) {
            do {
                let result = try await store.history(in: room, during: interval, before: cursors.last ?? 0,
                                                     anchor: anchor, full: fullHistory)
                guard !Task.isCancelled, store.currentRoom?.id == room else { return }
                anchor = result.anchor
                page = result
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}
