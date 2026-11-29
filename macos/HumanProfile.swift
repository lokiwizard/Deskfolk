import AppKit
import SwiftUI
import UserNotifications

@MainActor final class DesktopMentions: NSObject, UNUserNotificationCenterDelegate {
    private var pendingSelection:(Int,Int)?
    private var removedRooms:Set<Int>=[]
    var showWorkspace:(()->Void)?
    var onSelect: ((Int, Int) -> Void)? {
        didSet {if let pendingSelection,let onSelect{self.pendingSelection=nil;onSelect(pendingSelection.0,pendingSelection.1)}}
    }
    private let center = UNUserNotificationCenter.current()

    override init() { super.init(); center.delegate = self }

    func post(_ alert: MentionAlert) {
        let content = UNMutableNotificationContent()
        content.title = alert.group_title
        content.subtitle = LF("%@ 提到了你", alert.sender)
        content.body = String(alert.body.prefix(220))
        content.userInfo = ["room": alert.room, "message": alert.id]
        content.threadIdentifier = "room-\(alert.room)"
        let request = UNNotificationRequest(identifier: "mention-\(alert.room)-\(alert.id)", content: content, trigger: nil)
        Task { @MainActor in
            let settings=await center.notificationSettings()
            if !removedRooms.contains(alert.room),[.authorized, .provisional].contains(settings.authorizationStatus) {
                try? await center.add(request)
                if removedRooms.contains(alert.room) {
                    center.removePendingNotificationRequests(withIdentifiers:[request.identifier])
                    center.removeDeliveredNotifications(withIdentifiers:[request.identifier])
                }
            }
        }
    }

    func clear(room:Int) async {
        removedRooms.insert(room)
        if pendingSelection?.0==room {pendingSelection=nil}
        let prefix="mention-\(room)-"
        let pending=await center.pendingNotificationRequests().map(\.identifier).filter{$0.hasPrefix(prefix)}
        let delivered=await center.deliveredNotifications().map(\.request.identifier).filter{$0.hasPrefix(prefix)}
        center.removePendingNotificationRequests(withIdentifiers:pending)
        center.removeDeliveredNotifications(withIdentifiers:delivered)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        Task { @MainActor in
            if let room = info["room"] as? Int, let message = info["message"] as? Int, !self.removedRooms.contains(room) {
                NSApp.activate(ignoringOtherApps: true)
                self.showWorkspace?()
                if let onSelect=self.onSelect {onSelect(room,message)} else {self.pendingSelection=(room,message)}
            }
            completionHandler()
        }
    }
}

struct HumanSettingsView: View {
    @EnvironmentObject var store: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var avatar = ""
    @State private var busy = false
    @State private var status: UNAuthorizationStatus = .notDetermined
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("我的资料")).officeFont(.title2, weight: .semibold)
            Text(L("显示名字")).officeFont(.callout, weight: .semibold)
            HStack {
                TextField(L("你的名字"), text: $name).textFieldStyle(.roundedBorder)
                AvatarPicker(provider: "user", value: $avatar)
            }
            Divider()
            HStack {
                Label(L("系统通知"), systemImage: "bell")
                Spacer()
                if status == .authorized || status == .provisional {
                    Label(L("已开启"), systemImage: "checkmark").officeFont(.callout).foregroundStyle(.secondary)
                } else if status == .denied {
                    Button(L("通知设置…")) {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") { NSWorkspace.shared.open(url) }
                    }.buttonStyle(.bordered).controlSize(.small)
                } else {
                    Button(L("允许桌面通知")) {
                        store.perform {
                            _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                            status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
                        }
                    }.buttonStyle(.bordered).controlSize(.small)
                }
            }
            Text(L("成员 @ 你时，提醒也会保存在「待我处理」。")).officeFont(.caption).foregroundStyle(.secondary)
            Divider()
            HStack {
                Spacer()
                Button(L("取消")) { dismiss() }.buttonStyle(.bordered).keyboardShortcut(.cancelAction)
                Button(L("保存")) {
                    busy = true
                    store.perform {
                        defer { busy = false }
                        _ = try await store.request("/api/human", ["name": name, "avatar": avatar])
                        try await store.refresh(); dismiss()
                    }
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                 .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name.unicodeScalars.count > 48 || busy)
            }
        }.padding(24).frame(width: 450)
        .onAppear { name = store.data.human?.name ?? ""; avatar = store.data.human?.avatar ?? "" }
        .task { status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus }
    }
}
