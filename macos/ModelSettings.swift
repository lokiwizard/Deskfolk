import SwiftUI

struct ProfileView: View {
    @EnvironmentObject var store: Workspace
    @Environment(\.dismiss) private var dismiss
    let profile: Profile?
    @State private var provider: String
    @State private var model: String
    @State private var busy = false

    init(profile: Profile?, startingProvider: String? = nil) {
        self.profile = profile
        _provider = State(initialValue: profile?.provider ?? startingProvider ?? "")
        _model = State(initialValue: profile?.model ?? "")
    }
    private var providers: [Provider] { store.data.providers.filter { $0.supported && ($0.installed || $0.id == profile?.provider) } }
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(profile == nil ? L("新建模型配置") : L("编辑模型配置")).officeFont(.title2, weight: .semibold)
            VStack(alignment: .leading, spacing: 6) {
                Text(L("提供商")).officeFont(.callout, weight: .semibold)
                HStack(spacing: 8) {
                    if !provider.isEmpty { ProviderMark(provider: provider, size: 23) }
                    Picker(L("提供商"), selection: $provider) {
                        if provider.isEmpty { Text(providers.isEmpty ? L("未检测到可接入的 CLI") : L("选择 CLI")).tag("") }
                        ForEach(providers) { p in Text(p.name + (p.installed ? "" : L(" · 未安装"))).tag(p.id) }
                    }.labelsHidden().onChange(of: provider) { prior, _ in if !prior.isEmpty { model = "" } }
                }
            }
            VStack(alignment: .leading, spacing: 7) {
                Text(L("模型")).officeFont(.callout, weight: .semibold)
                ModelField(provider: provider, model: $model)
            }
            Divider()
            HStack {
                Spacer()
                Button(L("取消")) { dismiss() }.buttonStyle(.bordered).keyboardShortcut(.cancelAction)
                Button(L("保存")) {
                    busy = true
                    store.perform {
                        defer { busy = false }
                        var payload = ["provider": provider, "model": model]
                        if let profile { payload["id"] = profile.id }
                        _ = try await store.request("/api/profiles", payload)
                        try await store.refresh(); dismiss()
                    }
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                 .disabled(provider.isEmpty || model.unicodeScalars.count > 140 || busy)
            }
        }.padding(24).frame(width: 445).onAppear { if provider.isEmpty { provider = providers.first?.id ?? "" } }
    }
}

struct ModelField: View {
    @EnvironmentObject var store: Workspace
    let provider: String
    @Binding var model: String
    @State private var choices: [ModelChoice] = []
    @State private var loading = false
    @State private var notice = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                TextField(L("使用 CLI 默认模型"), text: $model).textFieldStyle(.roundedBorder).accessibilityLabel(L("模型"))
                Menu {
                    Button(L("使用 CLI 默认模型")) { model = "" }
                    if !choices.isEmpty { Divider() }
                    ForEach(choices) { choice in Button(choice.name) { model = choice.id } }
                } label: { Image(systemName: "chevron.down").frame(width: 18) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel(L("选择可用模型"))
            }
            HStack(spacing: 6) {
                if loading { ProgressView().controlSize(.mini) }
                Text(loading ? L("正在读取本机模型…") : notice.isEmpty ? L("可从列表选择，也可直接输入模型 ID。") : notice)
                    .officeFont(.caption).foregroundStyle(.secondary)
            }
        }
        .task(id: provider) {
            choices = []; notice = ""
            guard !provider.isEmpty else { loading = false; return }
            loading = true
            do {
                let values = try await store.modelList(provider)
                guard !Task.isCancelled else { return }
                choices = values; loading = false
                if values.isEmpty { notice = L("CLI 未返回目录。可输入模型 ID，或保留默认模型。") }
            } catch {
                if !Task.isCancelled { loading = false; notice = L("暂未取得模型目录。可直接输入模型 ID。") }
            }
        }
    }
}
