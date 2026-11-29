import SwiftUI
import AppKit

struct InterfaceTypography: Equatable {
    static let familyKey = "workroom.fontFamily"
    static let sizeKey = "workroom.fontSize"
    static let defaultSize = 13
    static let sizes = 11...18
    let family: String
    let size: Int

    init(family: String = "", size: Int = defaultSize) {
        self.family = family
        self.size = min(Self.sizes.upperBound, max(Self.sizes.lowerBound, size))
    }

    var isDefault: Bool { family.isEmpty && size == Self.defaultSize }

    func native(_ base: CGFloat, monospaced: Bool = false) -> NSFont {
        let points = max(9, base + CGFloat(size - Self.defaultSize))
        if monospaced { return .monospacedSystemFont(ofSize: points, weight: .regular) }
        if !family.isEmpty,
           let custom = NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: points) {
            return custom
        }
        return .systemFont(ofSize: points)
    }

    func font(_ style: Font.TextStyle = .body, size points: CGFloat? = nil,
              weight: Font.Weight? = nil, design: Font.Design = .default) -> Font {
        if isDefault {
            let base = points.map { Font.system(size: $0, design: design) } ?? .system(style, design: design)
            return weight.map { base.weight($0) } ?? base
        }
        let nativeStyle: NSFont.TextStyle
        switch style {
        case .caption: nativeStyle = .caption1
        case .caption2: nativeStyle = .caption2
        case .callout: nativeStyle = .callout
        case .headline: nativeStyle = .headline
        case .title: nativeStyle = .title1
        case .title2: nativeStyle = .title2
        case .title3: nativeStyle = .title3
        default: nativeStyle = .body
        }
        let base = points ?? NSFont.preferredFont(forTextStyle: nativeStyle, options: [:]).pointSize
        let font = Font(native(base, monospaced: design == .monospaced))
        return font.weight(weight ?? (style == .headline ? .semibold : .regular))
    }
}

private struct InterfaceTypographyKey: EnvironmentKey {
    static let defaultValue = InterfaceTypography()
}

extension EnvironmentValues {
    var interfaceTypography: InterfaceTypography {
        get { self[InterfaceTypographyKey.self] }
        set { self[InterfaceTypographyKey.self] = newValue }
    }
}

struct WorkspaceTypography: ViewModifier {
    @AppStorage(InterfaceTypography.familyKey) private var family = ""
    @AppStorage(InterfaceTypography.sizeKey) private var size = InterfaceTypography.defaultSize

    func body(content: Content) -> some View {
        let settings = InterfaceTypography(family: family, size: size)
        content.font(settings.isDefault ? nil : settings.font()).environment(\.interfaceTypography, settings)
    }
}

private struct InterfaceText: ViewModifier {
    @Environment(\.interfaceTypography) private var typography
    let style: Font.TextStyle
    let points: CGFloat?
    let weight: Font.Weight?
    let design: Font.Design
    func body(content: Content) -> some View {
        content.font(typography.font(style, size: points, weight: weight, design: design))
    }
}

extension View {
    func officeFont(_ style: Font.TextStyle = .body, size: CGFloat? = nil,
                    weight: Font.Weight? = nil, design: Font.Design = .default) -> some View {
        modifier(InterfaceText(style: style, points: size, weight: weight, design: design))
    }
}

struct InterfaceFontSettings: View {
    @AppStorage(InterfaceTypography.familyKey) private var family = ""
    @AppStorage(InterfaceTypography.sizeKey) private var size = InterfaceTypography.defaultSize
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    private struct Family: Identifiable {
        let id, name: String
    }
    @State private var families: [Family] = []
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("界面字体")).officeFont(.title2, weight: .semibold)
            TextField(L("搜索本机字体"), text: $query).textFieldStyle(.roundedBorder)
            List(selection: Binding<String?>(get: { family }, set: { if let choice = $0 { family = choice } })) {
                Text(L("系统字体")).tag("")
                ForEach(families.filter { query.isEmpty || $0.id.localizedCaseInsensitiveContains(query) ||
                    $0.name.localizedCaseInsensitiveContains(query) }) { item in
                    Text(verbatim: item.name).tag(item.id)
                }
            }.frame(height: 138).border(Color(nsColor: .separatorColor), width: 0.5)
            HStack {
                Text(L("字号"))
                Spacer()
                Stepper(value: $size, in: InterfaceTypography.sizes) {
                    Text(verbatim: "\(size) pt").monospacedDigit()
                }.fixedSize()
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(L("字体预览")).officeFont(.headline)
                Text(L("今天的会议记录已整理好，请查看群文件。")).officeFont(.body)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Divider()
            HStack {
                Button(L("恢复默认字体")) { family = ""; size = InterfaceTypography.defaultSize; query = "" }
                    .disabled(family.isEmpty && size == InterfaceTypography.defaultSize)
                Spacer()
                Button(L("关闭")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(24).frame(width: 460)
        .onAppear {
            let manager = NSFontManager.shared
            families = manager.availableFontFamilies.filter { !$0.hasPrefix(".") }
                .map { Family(id: $0, name: manager.localizedName(forFamily: $0, face: nil)) }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }
}
