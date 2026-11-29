import AppKit
import SwiftUI

struct ActionGlyph: View {
    let symbol: String
    var body: some View {
        Image(systemName:symbol)
            .symbolRenderingMode(.monochrome).font(.system(size:14,weight:.regular))
            .frame(width:28,height:28).contentShape(Rectangle())
    }
}

enum OfficeAppearance: String, CaseIterable {
    case system, light, dark

    static let preference = "workroom.appearance"

    var title: String {
        switch self {
        case .system: return L("跟随系统")
        case .light: return L("浅色")
        case .dark: return L("深色")
        }
    }

    static var saved: Self {
        Self(rawValue: UserDefaults.standard.string(forKey: preference) ?? "") ?? .system
    }

    @MainActor func apply() {
        let name: NSAppearance.Name?
        switch self {
        case .system: name = nil
        case .light: name = .aqua
        case .dark: name = .darkAqua
        }
        guard NSApp.appearance?.name != name else { return }
        NSApp.appearance = name.flatMap(NSAppearance.init(named:))
    }
}
