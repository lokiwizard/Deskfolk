import Foundation

let productName = Bundle.main.infoDictionary?["CFBundleName"] as? String ?? ProcessInfo.processInfo.processName

enum InterfaceLanguage {
    static let preference="workroom.interfaceLanguage"
    static var selected:String {UserDefaults.standard.string(forKey:preference) ?? "system"}
    static func code(_ setting:String)->String {
        if setting=="en" || setting=="zh-Hans"{return setting}
        return Locale.preferredLanguages.first?.hasPrefix("zh")==true ? "zh-Hans":"en"
    }
    private static let cache = LanguageCache()
    static var isEnglish: Bool { cache.isEnglish }
    static func select(_ value: String) {
        cache.update(value)
        UserDefaults.standard.set(value, forKey: preference)
    }
    private final class LanguageCache: @unchecked Sendable {
        private let lock = NSLock()
        private var english = InterfaceLanguage.code(InterfaceLanguage.selected) == "en"
        init() {
            NotificationCenter.default.addObserver(self, selector: #selector(changed), name: UserDefaults.didChangeNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(changed), name: NSLocale.currentLocaleDidChangeNotification, object: nil)
        }
        @objc private func changed() { update(InterfaceLanguage.selected) }
        func update(_ value: String) {
            let next = InterfaceLanguage.code(value) == "en"
            lock.withLock { english = next }
        }
        var isEnglish: Bool { lock.withLock { english } }
    }
    static let english=Bundle.main.url(forResource:"en",withExtension:"lproj").flatMap(Bundle.init(url:))
}
func L(_ key:String)->String {
    guard InterfaceLanguage.isEnglish else{return key}
    return InterfaceLanguage.english?.localizedString(forKey:key,value:key,table:nil) ?? key
}
func LF(_ key:String,_ arguments:CVarArg...)->String {
    String(format:L(key),locale:Locale(identifier:InterfaceLanguage.code(InterfaceLanguage.selected)),arguments:arguments)
}

func fileSize(_ bytes:Int)->String {
    ByteCountFormatStyle(style:.file,spellsOutZero:false,locale:Locale(identifier:InterfaceLanguage.code(InterfaceLanguage.selected))).format(Int64(bytes))
}

func systemText(_ value:String)->String {
    for prefix in ["群工作目录已更换为 ","找不到本机命令 "] where value.hasPrefix(prefix) {
        return L(prefix)+value.dropFirst(prefix.count)
    }
    return L(value)
}
