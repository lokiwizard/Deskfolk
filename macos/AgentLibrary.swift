import SwiftUI

struct LibraryView:View {
    @EnvironmentObject var store:Workspace
    @State private var query=""
    @State private var scanning=false
    @State private var removing:Profile?
    private var installed:[Provider] {store.data.providers.filter(\.installed)}
    private var profiles:[Profile] {store.data.profiles.filter{p in query.isEmpty || [p.model,store.cli(p.provider)].contains{$0.localizedCaseInsensitiveContains(query)}}}
    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:10){
                Text(L("智能体")).officeFont(size:20,weight:.semibold)
                Spacer()
                Button { store.sheet = .providerLimits } label: {
                    Label(L("并行上限"), systemImage: "slider.horizontal.3")
                }
                .labelStyle(.titleAndIcon).buttonStyle(.bordered)
                .help(L("提供商并行上限")).accessibilityIdentifier("library.providerLimits")
            }.padding(.horizontal,25).frame(height:55).background(Office.canvas)
            Divider()
            GeometryReader{geo in
                ScrollView{
                    VStack(alignment:.leading,spacing:0){
                        VStack(alignment:.leading,spacing:0){
                            HStack(spacing:12){
                                Image(systemName:"desktopcomputer").font(.system(size:16,weight:.medium)).frame(width:28,height:24)
                                HStack(spacing:9){Text(L("这台 Mac")).officeFont(size:14,weight:.semibold);Text(L("检测到 ")+String(installed.count)+L(" 个 CLI")).officeFont(.callout).foregroundStyle(.secondary)}
                                Spacer()
                                Button{guard !scanning else{return};scanning=true;store.perform{defer{scanning=false};_=try await store.request("/api/discovery",[:]);try await store.refresh()}}
                                label:{HStack(spacing:5){if scanning{ProgressView().controlSize(.mini)}else{Image(systemName:"arrow.clockwise")};Text(scanning ? L("检测中"):L("重新检测"))}}.buttonStyle(.plain).officeFont(.callout).foregroundStyle(.secondary).disabled(scanning)
                            }.padding(.horizontal,14).padding(.vertical,11)
                            Divider().padding(.horizontal,16)
                            if installed.isEmpty {Text(L("安装 Codex、Claude Code、Antigravity 或 OpenCode 后可重新检测。")).foregroundStyle(.secondary).padding(16)}
                            else{
                                let cols=Array(repeating:GridItem(.flexible(),spacing:3),count:min(installed.count,geo.size.width>700 ? 4:2))
                                LazyVGrid(columns:cols,spacing:6){ForEach(installed){p in connection(p)}}.padding(9)
                            }
                        }.background(Office.raised,in:RoundedRectangle(cornerRadius:12,style:.continuous)).overlay(RoundedRectangle(cornerRadius:12).strokeBorder(Office.border.opacity(0.7),lineWidth:0.6))
                        HStack(spacing: 16) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(L("全局提示词助手")).officeFont(.headline)
                                Text(L("为各群成员起草角色职责。")).officeFont(.callout).foregroundStyle(.secondary)
                            }
                            Spacer()
                            PromptAssistantPicker().labelsHidden().frame(maxWidth: 280, alignment: .trailing)
                        }.padding(.horizontal, 4).padding(.top, 18)
                        HStack(spacing:7){
                            Text(L("模型配置")).officeFont(size:17,weight:.semibold)
                            Text(String(store.data.profiles.count)).officeFont(.callout).monospacedDigit().foregroundStyle(.secondary)
                            Spacer()
                            SearchBox(placeholder:L("搜索提供商或模型"),value:$query)
                                .frame(minWidth:120,idealWidth:218,maxWidth:218)
                            Button { store.sheet = .profile(nil) } label: {
                                Label(L("新建配置"), systemImage: "plus")
                            }
                            .labelStyle(.titleAndIcon).buttonStyle(.bordered).fixedSize()
                            .help(L("新建配置")+" (⇧⌘N)").accessibilityIdentifier("library.newProfile")
                            .disabled(!installed.contains(where:{ $0.supported }))
                        }.padding(.top,26).padding(.bottom,12)
                        let cols=[GridItem(.adaptive(minimum:195),spacing:11)]
                        LazyVGrid(columns:cols,alignment:.leading,spacing:11){ForEach(profiles){p in card(p)}}
                        if profiles.isEmpty{
                            Text(query.isEmpty ? L("添加提供商和模型后，便可邀请它加入工作群。"):L("没有匹配的智能体")).officeFont(.callout).foregroundStyle(.secondary).padding(.vertical,20)
                        }
                    }.padding(25).frame(maxWidth:.infinity,alignment:.leading)
                }.frame(maxWidth:.infinity,maxHeight:.infinity).background(Office.lane)
            }
        }
        .confirmationDialog(L("移除智能体配置？"),isPresented:Binding(get:{removing != nil},set:{if !$0{removing=nil}}),titleVisibility:.visible,presenting:removing){p in
            Button(L("移除配置"),role:.destructive){store.perform{_=try await store.request("/api/profiles/remove",["id":p.id]);try await store.refresh()}}
            Button(L("取消"),role:.cancel){}
        }message:{p in Text(L("移除「")+store.cli(p.provider)+" · "+p.modelLabel+L("」的配置。已加入的群聊保留各自的成员身份。"))}
    }
    private func connection(_ provider:Provider)->some View {
        Button{if provider.supported{store.sheet = .newProfile(provider.id)}}label:{
            HStack(spacing:9){
                ProviderMark(provider:provider.id,size:29)
                VStack(alignment:.leading,spacing:3){
                    Text(provider.name).officeFont(size:13,weight:.semibold).foregroundStyle(.primary)
                    Text(provider.supported ? (provider.version.isEmpty ? L("已安装") : "v"+provider.version) : L("仅识别")).officeFont(size:10.5,design:.monospaced).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength:3)
            }.padding(.horizontal,10).padding(.vertical,7).frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!provider.supported)
        .help(provider.path+(provider.supported ? L(" · 创建此 CLI 的智能体"):L(" · 仅检测安装状态")))
        .accessibilityLabel(provider.name+(provider.supported ? L("，创建智能体"):L("，仅识别")))
    }
    private func card(_ p:Profile)->some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                ProviderMark(provider:p.provider,size:30)
                Spacer()
                Menu {
                    Button(L("编辑配置…")) { store.sheet = .profile(p) }
                    Button(L("添加同提供商的模型…")) { store.sheet = .newProfile(p.provider) }
                    Divider()
                    Button(L("移除配置…"),role:.destructive) { removing=p }
                } label: {
                    ActionGlyph(symbol:"ellipsis")
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel(store.cli(p.provider)+" · "+p.modelLabel+L("的菜单"))
            }
            Button { store.sheet = .profile(p) } label: {
                VStack(alignment:.leading,spacing:6) {
                    Text(store.cli(p.provider)).officeFont(size:15,weight:.semibold).lineLimit(1)
                    Text(verbatim:p.modelLabel)
                        .officeFont(size:12,design:.monospaced)
                        .foregroundStyle(.secondary).lineLimit(2,reservesSpace:true).truncationMode(.middle)
                }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(L("编辑")+store.cli(p.provider)+" · "+p.modelLabel)
        }.padding(15).frame(maxWidth:.infinity,alignment:.leading)
            .background(Office.raised,in:RoundedRectangle(cornerRadius:11,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:11).strokeBorder(Office.border,lineWidth:0.75))
            .help(store.cli(p.provider)+" · "+p.modelLabel)
    }
}
