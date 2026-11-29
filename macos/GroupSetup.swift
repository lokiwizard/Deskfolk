import SwiftUI

private enum SetupStage { case configurations, identities, roles }

struct NewRoomView: View {
    @EnvironmentObject var store: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var folder = ""
    @State private var selected: Set<String> = []
    @State private var lead = ""
    @State private var stage = SetupStage.configurations
    @State private var identities: [String:GroupIdentity] = [:]
    @State private var busy = false

    private var chosen: [Profile] { store.data.profiles.filter { selected.contains($0.id) } }
    private var names: [String] { chosen.map { identities[$0.id]?.trimmedName ?? "" } }
    private var identityReady: Bool {
        !chosen.isEmpty && chosen.allSatisfy { identities[$0.id]?.validIdentity == true } && Set(names).count == names.count
    }
    private var heading: String {
        switch stage {
        case .configurations: return L("新建工作群")
        case .identities: return L("设置本群身份")
        case .roles: return L("分配角色职责")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(heading).officeFont(.title2, weight: .semibold)
            if stage == .configurations { configurationPage } else {
                Text(stage == .roles ? L("写下每位成员的职责，作为其在本群的角色提示词。") : L("选一个人名或输入自己的名字，再为每位成员选择头像。"))
                    .officeFont(.callout).foregroundStyle(.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(Array(chosen.enumerated()), id: \.element.id) { index, profile in
                            let identity = Binding(get: { identities[profile.id] ?? GroupIdentity() }, set: { identities[profile.id] = $0 })
                            VStack(alignment: .leading, spacing: 9) {
                                if stage == .roles {
                                    MemberHeading(identity: identity.wrappedValue, profile: profile)
                                    RoleField(title: identity.roleTitle, role: identity.role)
                                } else {
                                    ConfigurationLabel(provider: profile.provider, model: profile.model)
                                    let others = Set(chosen.filter { $0.id != profile.id }.compactMap { identities[$0.id]?.trimmedName })
                                    IdentityFields(provider: profile.provider, suggestions: GroupIdentity.suggestions(index: index, excluding: others), identity: identity)
                                }
                            }
                            if index < chosen.count-1 { Divider() }
                        }
                    }.padding(2).frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: min(380, CGFloat(chosen.count) * (stage == .roles ? 232 : 109)))
                if stage == .identities && Set(names.filter { !$0.isEmpty }).count < names.filter({ !$0.isEmpty }).count {
                    Text(L("本群成员需要使用不同的名字。")).officeFont(.caption).foregroundStyle(.secondary)
                }
                if stage == .roles && chosen.count > 1 {
                    Picker(L("牵头成员"), selection: $lead) {
                        ForEach(chosen) { p in Text(identities[p.id]?.trimmedName ?? "").tag(p.id) }
                    }
                }
            }
            Divider()
            HStack {
                if stage != .configurations {
                    Button(L("上一步")) { stage = stage == .roles ? .identities : .configurations }.buttonStyle(.borderless)
                }
                Spacer()
                Button(L("取消")) { dismiss() }.buttonStyle(.bordered).keyboardShortcut(.cancelAction)
                switch stage {
                case .configurations:
                    Button(L("下一步")) { stage = .identities }.buttonStyle(.borderedProminent).keyboardShortcut(.return,modifiers:.command)
                        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || chosen.isEmpty)
                case .identities:
                    Button(L("下一步")) { stage = .roles }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(!identityReady)
                case .roles:
                    Button(L("创建工作群"), action: create).buttonStyle(.borderedProminent).keyboardShortcut(.return,modifiers:.command)
                        .disabled(busy || !identityReady || !chosen.allSatisfy { identities[$0.id]?.validRole == true })
                }
            }
        }.padding(24).frame(width: 550)
        .onAppear { if store.data.profiles.count == 1, let only = store.data.profiles.first { selected = [only.id]; lead = only.id } }
    }

    @ViewBuilder private var configurationPage: some View {
        TextField(L("工作群名称"), text: $title).textFieldStyle(.roundedBorder)
        HStack(spacing: 9) {
            Image(systemName: "folder").accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(L("群工作目录")).officeFont(.callout, weight: .semibold)
                Text(folder.isEmpty ? L("自动创建独立目录") : folder).officeFont(.caption).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).help(folder)
            }
            Spacer()
            Button(L("选择文件夹…")) { if let path = store.selectDirectory(current: folder) { folder = path } }.buttonStyle(.bordered).controlSize(.small)
        }.padding(10).background(Office.lane, in: RoundedRectangle(cornerRadius: 8))
        Text(L("选择智能体配置")).officeFont(.headline)
        if store.data.profiles.isEmpty {
            Button(L("先创建模型配置…")) { store.sheet = .profile(nil) }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(store.data.profiles) { p in
                        Toggle(isOn: Binding(get: { selected.contains(p.id) }, set: { add in
                            if add { selected.insert(p.id) } else { selected.remove(p.id); identities.removeValue(forKey: p.id) }
                            if !selected.contains(lead) { lead = chosen.first?.id ?? "" }
                        })) { ConfigurationLabel(provider: p.provider, model: p.model) }.toggleStyle(.checkbox)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(2)
            }.frame(height: min(140, CGFloat(store.data.profiles.count) * 30))
        }
    }

    private func create() {
        guard RoleTextView.canSubmit else {return}
        busy = true
        let members = chosen.compactMap { p in identities[p.id]?.payload(p.id) }
        store.perform {
            defer { busy = false }
            let result = try await store.request("/api/rooms", ["title": title, "language": InterfaceLanguage.code(InterfaceLanguage.selected),
                "cwd": folder, "members": members, "lead": lead])
            guard let id = (try JSONSerialization.jsonObject(with: result) as? [String:Int])?["room"] else { throw APIError(message: L("无法取得新群编号")) }
            dismiss(); store.selection = .room(id); try await store.refresh()
        }
    }
}

private struct MemberHeading: View {
    let identity: GroupIdentity
    let profile: Profile
    var body: some View {
        HStack(spacing: 8) {
            MemberIcon(provider: profile.provider, avatar: identity.avatar, size: 31)
            Text(identity.trimmedName).officeFont(.headline)
            Text(profile.modelLabel).officeFont(size: 11, design: .monospaced).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
    }
}

struct InviteView: View {
    let room: Int
    @EnvironmentObject var store: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var selection = ""
    @State private var identity = GroupIdentity()
    @State private var roles = false
    @State private var busy = false
    private var available: [Profile] {
        store.data.profiles.filter { p in !store.members.contains { $0.profile_id == p.id || ($0.provider == p.provider && $0.model == p.model) } }
    }
    private var chosen: Profile? { available.first { $0.id == selection } }
    private var used: Set<String> { Set(store.members.map(\.name)) }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(roles ? L("设置角色职责") : L("邀请智能体")).officeFont(.title2, weight: .semibold)
            if available.isEmpty {
                Text(L("本群已使用所有模型配置。可在智能体页添加其他模型。")).foregroundStyle(.secondary)
            } else if let p = chosen, roles {
                MemberHeading(identity: identity, profile: p)
                RoleField(title: $identity.roleTitle, role: $identity.role)
            } else {
                Picker(L("模型配置"), selection: $selection) {
                    ForEach(available) { p in Text(store.cli(p.provider) + " · " + p.modelLabel).tag(p.id) }
                }
                if let p = chosen {
                    IdentityFields(provider: p.provider, suggestions: GroupIdentity.suggestions(index: store.members.count, excluding: used), identity: $identity)
                    if used.contains(identity.trimmedName) { Text(L("本群成员需要使用不同的名字。")).officeFont(.caption).foregroundStyle(.secondary) }
                }
            }
            Divider()
            HStack {
                if roles { Button(L("上一步")) { roles = false }.buttonStyle(.borderless) }
                Spacer()
                Button(L("取消")) { dismiss() }.buttonStyle(.bordered).keyboardShortcut(.cancelAction)
                if !available.isEmpty {
                    if roles {
                        Button(L("加入群聊")) {
                            guard RoleTextView.canSubmit else {return}
                            busy = true
                            store.perform { defer { busy = false }; try await store.mutate("invite", identity.payload(selection), in: room); dismiss() }
                        }.buttonStyle(.borderedProminent).keyboardShortcut(.return,modifiers:.command).disabled(busy || chosen == nil || !identity.validRole || !identity.validIdentity || used.contains(identity.trimmedName))
                    } else {
                        Button(L("下一步")) { roles = true }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                            .disabled(chosen == nil || !identity.validIdentity || used.contains(identity.trimmedName))
                    }
                }
            }
        }.padding(24).frame(width: 470)
        .onAppear { if selection.isEmpty { selection = available.first?.id ?? "" } }
        .onChange(of: selection) { previous, _ in if !previous.isEmpty { identity = GroupIdentity() } }
    }
}
