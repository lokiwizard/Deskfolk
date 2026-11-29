import SwiftUI

struct ProviderLimitSettings: View {
    @EnvironmentObject private var store: Workspace
    @Environment(\.dismiss) private var dismiss
    private let original: [String:Int]
    private let ceiling: Int
    @State private var limits: [String:Int]
    @State private var saving = false
    @State private var issue = ""

    init(snapshot: Snapshot) {
        original = snapshot.providerLimits
        ceiling = snapshot.concurrencyCeiling
        _limits = State(initialValue: snapshot.providerLimits)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("提供商并行上限")).officeFont(.title2, weight: .semibold)
            Text(LF("同一提供商的所有模型、工作群和提示词助手共用名额。全应用最多同时执行 %ld 项。", ceiling))
                .officeFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(store.data.providers.filter { original[$0.id] != nil }) { provider in
                HStack(spacing: 10) {
                    ProviderMark(provider: provider.id, size: 24)
                    Text(provider.name).officeFont(.body)
                    Spacer()
                    Picker(provider.name, selection: Binding(
                        get: { limits[provider.id] ?? 1 },
                        set: { limits[provider.id] = $0 }
                    )) {
                        ForEach(1...ceiling, id: \.self) { Text(String($0)).tag($0) }
                    }.labelsHidden().frame(width: 64)
                }
            }
            if !issue.isEmpty { Text(issue).officeFont(.callout).foregroundStyle(Office.errorInk) }
            Divider()
            HStack {
                Spacer()
                Button(L("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("保存")) {
                    saving = true
                    Task {
                        do {
                            let changes = limits.filter { original[$0.key] != $0.value }
                            _ = try await store.request("/api/preferences/provider-limits", changes)
                            try await store.refresh()
                            dismiss()
                        } catch { issue = error.localizedDescription }
                        saving = false
                    }
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(limits == original)
            }
        }.disabled(saving).padding(24).frame(width: 420)
    }
}
