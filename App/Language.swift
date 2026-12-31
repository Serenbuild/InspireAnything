import AppKit

/// 界面语言。没手动选过时跟随系统。
enum Language {
    static let changed = Notification.Name("InspireLanguageChanged")
    static var forced: Bool?
    static var chinese: Bool {
        get { forced ?? Prefs.store.object(forKey: "chinese") as? Bool ?? (Locale.preferredLanguages.first?.hasPrefix("zh") ?? false) }
        set {
            Prefs.store.set(newValue, forKey: "chinese")
            NotificationCenter.default.post(name: changed, object: nil)
        }
    }
}
func L(_ chinese: String, _ english: String) -> String { Language.chinese ? chinese : english }

/// 偏好设置。自检时换成独立的一份，不碰用户的设置。
enum Prefs {
    static var store = UserDefaults.standard
    static let changed = Notification.Name("InspirePrefsChanged")
    static func announce() { NotificationCenter.default.post(name: changed, object: nil) }

    static var size: CGFloat {
        get { let v = store.double(forKey: "fontSize"); return v == 0 ? 16 : min(28, max(12, v)) }
        set { store.set(Double(min(28, max(12, newValue))), forKey: "fontSize"); announce() }
    }
    static var width: CGFloat {
        get { let v = store.double(forKey: "textWidth"); return v == 0 ? 720 : min(1200, max(480, v)) }
        set { store.set(Double(newValue), forKey: "textWidth"); announce() }
    }
    /// sans 黑体，serif 宋体，mono 等宽
    static var face: String {
        get { store.string(forKey: "fontFace") ?? "sans" }
        set { store.set(newValue, forKey: "fontFace"); announce() }
    }
    static var library: URL {
        get {
            if let p = store.string(forKey: "library") { return URL(fileURLWithPath: p, isDirectory: true) }
            return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("InspireAnything", isDirectory: true)
        }
        set { store.set(newValue.path, forKey: "library"); announce() }
    }
}
