import SwiftUI

struct AvatarPicker:View {
    @EnvironmentObject var store:Workspace
    let provider:String;@Binding var value:String
    @State private var showing=false
    var body:some View {
        Button{showing=true}label:{
            HStack(spacing:8){
                if value.isEmpty{Image(systemName:"person.crop.circle.dashed").font(.title2).foregroundStyle(.secondary).frame(width:38,height:38)}
                else{MemberIcon(provider:provider,avatar:value,size:40)}
                Text(value.isEmpty ? L("选择头像"):L("更换头像")).officeFont(.callout);Image(systemName:"chevron.down").font(.caption2)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(value.isEmpty ? L("选择头像"):L("更换头像"))
        .popover(isPresented:$showing){AvatarPalette(provider:provider,value:$value){new in value=new;showing=false}}
    }
}

struct GroupIdentity {
    var name = ""
    var avatar = ""
    var roleTitle = ""
    var role = ""
    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var validIdentity: Bool { !trimmedName.isEmpty && trimmedName.unicodeScalars.count <= 48 && !avatar.isEmpty }
    var validRole: Bool {
        !roleTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && roleTitle.unicodeScalars.count <= 48 &&
        !role.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && role.unicodeScalars.count <= 6000
    }

    func payload(_ profile: String) -> [String:String] {
        ["profile": profile, "name": trimmedName, "avatar": avatar, "role_title": roleTitle.trimmingCharacters(in: .whitespacesAndNewlines), "role_prompt": role.trimmingCharacters(in: .whitespacesAndNewlines)]
    }

    static func suggestions(index: Int, excluding names: Set<String>) -> [String] {
        let pool = InterfaceLanguage.code(InterfaceLanguage.selected) == "en"
            ? ["Rowan", "Maya", "Theo", "Iris", "June", "Ellis", "Ada", "Robin", "Milo", "Nora", "Jules", "Emery"]
            : ["沈禾", "林澈", "许棠", "周予", "江遥", "顾青", "陆乔", "程野", "宋岚", "陈安", "苏晴", "方苒"]
        let offset = (index * 4) % pool.count
        return Array((pool[offset...] + pool[..<offset]).filter { !names.contains($0) }.prefix(4))
    }
}

struct ConfigurationLabel: View {
    @EnvironmentObject var store: Workspace
    let provider: String
    let model: String
    var body: some View {
        HStack(spacing: 8) {
            ProviderMark(provider: provider, size: 21)
            Text(store.cli(provider)).officeFont(.callout, weight: .semibold)
            Text(model.isEmpty ? L("CLI 默认模型") : model)
                .officeFont(size: 11, design: .monospaced).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle).help(model)
        }
    }
}

struct IdentityFields: View {
    let provider: String
    let suggestions: [String]
    @Binding var identity: GroupIdentity
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                TextField(L("本群名字"), text: $identity.name)
                    .textFieldStyle(.roundedBorder).accessibilityLabel(L("本群名字"))
                AvatarPicker(provider: provider, value: $identity.avatar)
            }
            HStack(spacing: 5) {
                Text(L("名字推荐")).officeFont(.caption).foregroundStyle(.secondary)
                ForEach(suggestions, id: \.self) { name in
                    let selected = identity.trimmedName == name
                    Button { identity.name = name } label: {
                        Text(verbatim: name).officeFont(.callout, weight: selected ? .semibold : .regular)
                            .foregroundStyle(selected ? Office.accent : Color.primary)
                            .padding(.horizontal, 9).frame(height: 25)
                            .background(selected ? Office.selection : Office.lane, in: Capsule())
                            .overlay(Capsule().strokeBorder(selected ? Office.accent : Office.border, lineWidth: 0.75))
                            .contentShape(Capsule())
                    }.buttonStyle(.plain).accessibilityAddTraits(selected ? [.isSelected] : [])
                }
            }
        }
    }
}

struct PromptAssistantPicker: View {
    @EnvironmentObject private var store: Workspace
    @State private var saving = false
    var body: some View {
        Picker(L("提示词助手"), selection: Binding(get: { store.data.promptProfile ?? "" }, set: { value in
            saving = true
            store.perform {
                defer { saving = false }
                _ = try await store.request("/api/preferences/prompt-profile", ["profile": value.isEmpty ? NSNull() as Any : value as Any])
                try await store.refresh()
            }
        })) {
            Text(L("未设置")).tag("")
            ForEach(store.data.profiles) { profile in
                Text(store.cli(profile.provider) + " · " + profile.modelLabel).tag(profile.id)
            }
        }.disabled(saving || store.data.profiles.isEmpty)
    }
}

struct RoleField: View {
    @EnvironmentObject private var store: Workspace
    @Binding var title: String
    @Binding var role: String
    @State private var choosing = false
    @State private var requestID: UUID?
    @State private var candidate: String?
    @State private var previewing = false
    @State private var issue = ""
    private var validTitle: Bool { !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && title.unicodeScalars.count <= 48 }
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            TextField(L("角色名称，例如数据分析师"), text: $title).textFieldStyle(.roundedBorder).accessibilityLabel(L("角色名称"))
            HStack(spacing: 8) {
                Text(L("角色提示词")).officeFont(.caption).foregroundStyle(.secondary)
                Spacer()
                if requestID != nil {
                    ProgressView().controlSize(.mini).accessibilityLabel(L("正在生成提示词"))
                    Button(L("停止生成")) { requestID = nil }
                } else if candidate != nil {
                    Button(L("查看草稿")) { previewing = true }
                        .popover(isPresented: $previewing) {
                            VStack(alignment: .leading, spacing: 12) {
                                Text(L("提示词草稿")).officeFont(.headline)
                                ScrollView { Text(candidate ?? "").textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                                    .frame(maxHeight: 180)
                                HStack { Spacer(); Button(L("舍弃")) { previewing = false; candidate = nil }
                                    Button(role.isEmpty ? L("使用草稿") : L("替换当前提示词")) {
                                        if let candidate { role = candidate }; previewing = false; candidate = nil
                                    }.buttonStyle(.borderedProminent)
                                }
                            }.padding(16).frame(width: 360)
                        }
                } else if store.data.promptProfile == nil {
                    Button(L("选择提示词助手…")) { choosing = true }
                        .popover(isPresented: $choosing) { PromptAssistantPicker().padding(16).frame(minWidth: 320) }
                } else {
                    Button { issue = ""; requestID = UUID() } label: { Label(L("生成提示词"), systemImage: "pencil.line") }
                        .disabled(!validTitle || role.unicodeScalars.count > 6000)
                        .help(validTitle ? L("根据角色名称和已有文字生成草稿") : L("先填写角色名称"))
                }
            }.controlSize(.small).buttonStyle(.bordered)
            RoleEditor(text: $role, label: L("角色提示词"), hint: L("例如：复核原始数据，向分析同事确认口径，并交付复核记录。"))
                .frame(height: 90).background(Office.composer, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Office.controlBorder, lineWidth: 0.75).allowsHitTesting(false))
            if !issue.isEmpty { Text(issue).officeFont(.caption).foregroundStyle(.secondary).lineLimit(2).help(issue) }
        }
        .task(id: requestID) {
            guard let id = requestID else { return }
            defer { if requestID == id { requestID = nil } }
            do {
                struct Response: Decodable { let prompt: String }
                let raw = try await store.request("/api/role-prompt", ["title": title, "draft": role,
                    "language": InterfaceLanguage.code(InterfaceLanguage.selected)], timeout: 270)
                let generated = try JSONDecoder().decode(Response.self, from: raw)
                if !Task.isCancelled && requestID == id { candidate = generated.prompt }
            } catch { if !Task.isCancelled && requestID == id { issue = error.localizedDescription } }
        }
        .onChange(of: title) { _, _ in requestID = nil; candidate = nil; previewing = false; issue = "" }
        .onChange(of: store.data.promptProfile) { _, _ in choosing = false }
    }
}

struct MemberSettingsView: View {
    @EnvironmentObject var store: Workspace
    @Environment(\.dismiss) private var dismiss
    let member: Member
    @State private var identity: GroupIdentity
    @State private var model: String
    @State private var busy = false
    @State private var confirmingRemoval = false
    @State private var modelsExpanded = false

    init(member: Member) {
        self.member = member
        _identity = State(initialValue: GroupIdentity(name: member.name, avatar: member.avatar ?? "", roleTitle: member.role_title, role: member.role_prompt))
        _model = State(initialValue: member.model)
    }
    var usedNames: Set<String> { Set(store.members.filter { $0.id != member.id }.map(\.name)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("群成员设置")).officeFont(.title2, weight: .semibold)
            ConfigurationLabel(provider: member.provider, model: member.model)
            IdentityFields(provider: member.provider, suggestions: GroupIdentity.suggestions(index: 0, excluding: usedNames), identity: $identity)
            Text(L("角色职责")).officeFont(.headline)
            RoleField(title: $identity.roleTitle, role: $identity.role)
            Button { modelsExpanded.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .imageScale(.small).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(modelsExpanded ? 90 : 0))
                    Text(L("本群模型设置"))
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 26).contentShape(Rectangle())
            }
            .buttonStyle(.plain).officeFont(.callout)
            .accessibilityValue(modelsExpanded ? L("已展开") : L("已收起"))
            if modelsExpanded {
                ModelField(provider: member.provider, model: $model).padding(.top, 6)
            }
            Divider()
            HStack {
                Button(L("从群聊移除…"), role: .destructive) { confirmingRemoval = true }
                    .disabled(busy)
                Spacer()
                Button(L("取消")) { dismiss() }.buttonStyle(.bordered).keyboardShortcut(.cancelAction)
                Button(L("保存")) {
                    guard RoleTextView.canSubmit else {return}
                    busy = true
                    store.perform {
                        defer { busy = false }
                        try await store.mutate("members", ["agent": member.id, "name": identity.trimmedName, "avatar": identity.avatar,
                                                            "model": model, "role_title": identity.roleTitle, "role_prompt": identity.role], in: member.room)
                        dismiss()
                    }
                }.buttonStyle(.borderedProminent).keyboardShortcut(.return,modifiers:.command)
                 .disabled(busy || !identity.validIdentity || !identity.validRole || usedNames.contains(identity.trimmedName))
            }
        }.padding(24).frame(width: 480)
        .confirmationDialog(LF("将%@移出群聊？",member.name), isPresented: $confirmingRemoval, titleVisibility: .visible) {
            Button(L("移除成员"), role: .destructive) {
                busy = true
                store.perform {
                    defer { busy = false }
                    try await store.mutate("remove-member", ["agent":member.id], in:member.room)
                    dismiss()
                }
            }
            Button(L("取消"), role: .cancel) {}
        } message: {
            Text(store.members.count == 1
                 ? L("这是群里的最后一位成员。其工作将停止，未交付的任务会留在看板上，邀请成员后可以重新指派。")
                 : L("将停止该成员的工作，并把未交付的任务转给其他成员。聊天记录和文件会保留。"))
        }
    }
}
