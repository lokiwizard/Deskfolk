import SwiftUI
import AppKit

enum Office {
    static func color(_ light:NSColor, _ dark:NSColor) -> Color {
        Color(nsColor:NSColor(name:nil){$0.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua ? dark : light})
    }
    private static func pair(_ light:Int,_ dark:Int)->Color {
        func rgb(_ value:Int)->NSColor {
            NSColor(srgbRed:CGFloat(value >> 16)/255,green:CGFloat((value >> 8) & 255)/255,blue:CGFloat(value & 255)/255,alpha:1)
        }
        return color(rgb(light),rgb(dark))
    }
    static let rail=pair(0xF3F3F1,0x1B1D20)
    static let sidebar=pair(0xFAFAF9,0x212328)
    static let canvas=pair(0xFFFFFF,0x26292E)
    static let lane=pair(0xF4F5F6,0x1E2126)
    static let raised=pair(0xFFFFFF,0x2D3137)
    static let composer=pair(0xFDFDFE,0x30353B)
    static let border=pair(0xD4D8DD,0x484D55)
    static let controlBorder=pair(0xBCC3CA,0x616973)
    static let accent=pair(0x345D8C,0xA2C6ED)
    static let selection=pair(0xE2EAF3,0x334455)
    static let runningInk=pair(0x2F6849,0x93CDAA)
    static let errorInk=pair(0x984038,0xE9A198)
    static let outgoingBubble=pair(0xE4EDF7,0x314458)
    private static let speakerPalette = [
        pair(0xE5EFE9,0x2E4039), pair(0xEEE9F4,0x40374B),
        pair(0xF6EBDD,0x493E31), pair(0xE1EDF0,0x304149),
        pair(0xF4E5E7,0x48373D), pair(0xE9ECD9,0x3C4232),
        pair(0xE7E9F5,0x383D50), pair(0xEDF0E5,0x394238)
    ]
    static func speakerFill(_ position:Int)->Color {
        if speakerPalette.indices.contains(position) { return speakerPalette[position] }
        let hue=(Double(position)*0.61803398875).truncatingRemainder(dividingBy:1)
        return color(NSColor(calibratedHue:hue,saturation:0.085,brightness:0.94,alpha:1),
                     NSColor(calibratedHue:hue,saturation:0.22,brightness:0.28,alpha:1))
    }
    static func boardTint(_ status: String) -> Color {
        switch status {
        case "running", "waiting": return pair(0x526F9A, 0xA0BBE1)
        case "review": return pair(0x98743C, 0xCEAF77)
        case "done": return pair(0x517966, 0x98BFA7)
        case "failed": return pair(0xA25F62, 0xD49B9E)
        case "cancelled": return pair(0x787B80, 0xABAFB6)
        default: return pair(0x756B87, 0xB6A9CB)
        }
    }
    static func symbol(_ provider:String)->String {
        ["codex":"terminal","claude":"text.alignleft","antigravity":"command","opencode":"chevron.left.forwardslash.chevron.right","user":"person.fill","system":"tray"][provider] ?? "terminal"
    }
    static func pigment(_ provider:String)->Color {
        switch provider {
        case "claude":return color(NSColor(srgbRed:0.55,green:0.30,blue:0.19,alpha:1),.systemOrange)
        case "antigravity":return color(NSColor(srgbRed:0.21,green:0.45,blue:0.36,alpha:1),.systemMint)
        case "opencode":return color(NSColor(srgbRed:0.42,green:0.35,blue:0.50,alpha:1),.systemPurple)
        default:return accent
        }
    }
}
struct MemberIcon:View {
    let provider:String
    var avatar:String?=nil
    var size:CGFloat=34
    private static let cache=NSCache<NSString,NSImage>()
    private var photo:NSImage?{
        guard let avatar,avatar.hasPrefix("photo:") else{return nil}
        if let cached=Self.cache.object(forKey:avatar as NSString){return cached}
        guard let raw=Data(base64Encoded:String(avatar.dropFirst(6))),let image=NSImage(data:raw) else{return nil}
        Self.cache.countLimit=96; Self.cache.setObject(image,forKey:avatar as NSString); return image
    }
    var body:some View {
        let shape=Circle()
        Group {
            if let img=Portraits.image(avatar) ?? photo {Image(nsImage:img).resizable().interpolation(.high).scaledToFill()}
            else if (avatar ?? "").isEmpty,["codex","claude","antigravity","opencode"].contains(provider){ProviderMark(provider:provider,size:size*0.83)}
            else {
                let color=Office.pigment(provider)
                let mark=avatar.flatMap{$0.hasPrefix("symbol:") ? String($0.dropFirst(7)) : nil} ?? Office.symbol(provider)
                ZStack{shape.fill(color.opacity(0.115));Image(systemName:mark).font(.system(size:size*0.47,weight:.medium)).foregroundStyle(color)}
            }
        }.frame(width:size,height:size).clipShape(shape).accessibilityHidden(true)
    }
}
struct SearchBox:View {
    let placeholder:String
    @Binding var value:String
    var body:some View {
        HStack(spacing:7){
            Image(systemName:"magnifyingglass").font(.system(size:12)).foregroundStyle(.secondary)
            TextField(placeholder,text:$value).textFieldStyle(.plain).officeFont(size:13).accessibilityLabel(placeholder)
            if !value.isEmpty {Button{value=""}label:{Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)}.buttonStyle(.plain).accessibilityLabel(L("清除搜索"))}
        }.padding(.horizontal,10).frame(height:30)
        .background(Office.canvas,in:RoundedRectangle(cornerRadius:7))
        .overlay(RoundedRectangle(cornerRadius:7).strokeBorder(Office.border,lineWidth:0.65))
    }
}

private struct NewGroupButtonStyle: ButtonStyle {
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        configuration.label
            .foregroundStyle(.primary)
            .background(Office.raised, in: shape)
            .overlay {
                shape.fill(Office.accent.opacity(configuration.isPressed ? 0.13 : hovered ? 0.05 : 0))
                    .allowsHitTesting(false)
            }
            .overlay { shape.strokeBorder(hovered ? Office.controlBorder : Office.border, lineWidth: 0.75).allowsHitTesting(false) }
            .opacity(enabled ? 1 : 0.5)
            .onHover { hovered = $0 }
    }
}

struct WorkspaceSidebar: View {
    @EnvironmentObject private var store: Workspace
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage(InterfaceLanguage.preference) private var language = "system"
    @AppStorage(OfficeAppearance.preference) private var appearance = OfficeAppearance.system
    @State private var query = ""
    @State private var searching = false
    @State private var showArchived = false
    @FocusState private var searchFocused: Bool

    private static let appIcon = NSApplication.shared.applicationIconImage ?? NSImage()
    private var rooms: [Room] { store.data.rooms.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) } }
    private var count: Int {
        (store.data.alerts?.count ?? 0) + store.data.rooms.filter { !$0.isClosed }.reduce(0) { $0 + ($1.pending ?? 0) }
    }
    private var selection: Binding<Destination?> {
        Binding(get: { store.selection }, set: { target in if let target { store.selection = target } })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(nsImage: Self.appIcon).resizable().interpolation(.high).frame(width: 26, height: 26)
                Text(verbatim: productName).officeFont(size: 16, weight: .semibold)
                Spacer()
            }.padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 10)
            Button { store.sheet = .newRoom } label: {
                HStack(spacing: 8) {
                    Image(systemName: "plus").font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Office.accent).frame(width: 16)
                    Text(L("新建工作群")).officeFont(.body, weight: .medium)
                    Spacer(minLength: 4)
                    Text(verbatim: "⌘N").font(.system(size: 11)).foregroundStyle(.secondary).accessibilityHidden(true)
                }
                .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(NewGroupButtonStyle())
            .help(L("新建工作群")+" (⌘N)").accessibilityIdentifier("sidebar.newGroup")
            .accessibilityLabel(L("新建工作群"))
            .disabled(!store.ready)
            .padding(.horizontal, 12).padding(.bottom, 6)
            List(selection: selection) {
                Label { Text(L("待我处理")).officeFont(.body) } icon: { Image(systemName:"tray") }
                    .labelStyle(.titleAndIcon).badge(count).tag(Destination.inbox)
                Label { Text(L("智能体")).officeFont(.body) } icon: { Image(systemName:"person.2") }
                    .labelStyle(.titleAndIcon).tag(Destination.library)
                Section {
                    if searching {
                        SearchBox(placeholder: L("搜索工作群"), value: $query).focused($searchFocused)
                            .listRowInsets(EdgeInsets(top: 1, leading: 0, bottom: 3, trailing: 0))
                    }
                    ForEach(rooms.filter { !$0.isClosed }) { room in roomRow(room).tag(Destination.room(room.id)) }
                    if rooms.filter({ !$0.isClosed }).isEmpty {
                        Text(query.isEmpty ? L("暂无工作群") : L("没有匹配的群聊")).officeFont(.callout).foregroundStyle(.secondary)
                    }
                    let archived = rooms.filter(\.isClosed)
                    if !archived.isEmpty {
                        DisclosureGroup(isExpanded: $showArchived) {
                            ForEach(archived) { room in roomRow(room).tag(Destination.room(room.id)) }
                        } label: { Label(LF("已解散（%ld）", archived.count), systemImage:"archivebox").officeFont(.callout) }
                    }
                } header: {
                    HStack {
                        Text(L("工作群")).officeFont(.caption, weight:.semibold)
                        Spacer()
                        Button {
                            searching.toggle()
                            if searching { searchFocused = true } else { query = "" }
                        } label: { Image(systemName: searching ? "xmark" : "magnifyingglass").frame(width: 22,height: 22) }
                        .buttonStyle(.borderless).help(L("搜索工作群")).accessibilityLabel(L("搜索工作群"))
                    }
                }
            }.listStyle(.sidebar).scrollContentBackground(.hidden)
            Divider().padding(.horizontal, 11)
            HStack(spacing: 6) {
                Button { store.sheet = .human } label: {
                    HStack(spacing: 8) {
                        MemberIcon(provider: "user", avatar: store.data.human?.avatar, size: 28)
                        Text(store.name("user")).officeFont(.callout, weight: .medium).lineLimit(1)
                        Spacer(minLength: 2)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help(L("我的资料")).accessibilityLabel(L("我的资料"))
                Menu {
                    Picker(L("界面语言"), selection: Binding(get: { language }, set: { InterfaceLanguage.select($0) })) {
                        Text(L("跟随系统")).tag("system"); Text(verbatim:"简体中文").tag("zh-Hans"); Text(verbatim:"English").tag("en")
                    }.pickerStyle(.menu)
                    Picker(L("外观"), selection: Binding(get: { appearance }, set: { choice in
                        choice.apply()
                        appearance = choice
                    })) {
                        ForEach(OfficeAppearance.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.pickerStyle(.menu).menuActionDismissBehavior(.enabled)
                    Button(L("界面字体…")) { store.sheet = .typography }
                } label: { ActionGlyph(symbol:"gearshape") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help(L("设置")).accessibilityLabel(L("设置"))
            }.padding(.horizontal, 14).padding(.vertical, 8)
        }
        .background { if reduceTransparency { Office.rail } else { Rectangle().fill(.regularMaterial) } }
        .onChange(of:store.data.room?.isClosed){_,value in if value==true { showArchived=true }}
    }

    private func roomRow(_ room: Room) -> some View {
        HStack(spacing: 8) {
            GroupFace(room: room, size: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(room.title).officeFont(size: 13, weight: .medium).lineLimit(1)
                Text((room.previewSpeaker.isEmpty ? "" : room.previewSpeaker+" · ")+room.previewText)
                    .officeFont(size: 11).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }.padding(.vertical, 3).contentShape(Rectangle())
         .accessibilityElement(children: .combine).help(room.title)
         .contextMenu {
             if room.isClosed {Button(L("永久删除工作群…"),role:.destructive){store.deleteTarget=room}}
             else {Button(L("解散群聊…"), role:.destructive) { store.disbandRoom=room }}
         }
    }
}
