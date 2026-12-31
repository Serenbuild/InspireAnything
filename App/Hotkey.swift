import AppKit
import Carbon.HIToolbox

/// 全局快捷键。用系统的 Carbon 注册接口，不需要辅助功能权限，也读不到别的按键。
struct Hotkey: Equatable {
    var code: Int, mods: Int, key: String
    static let standard = Hotkey(code: kVK_ANSI_N, mods: cmdKey | optionKey, key: "n")
    static var current: Hotkey {
        get {
            guard let d = Prefs.store.dictionary(forKey: "hotkey"), let c = d["code"] as? Int, let m = d["mods"] as? Int, let k = d["key"] as? String else { return standard }
            return Hotkey(code: c, mods: m, key: k)
        }
        set { Prefs.store.set(["code": newValue.code, "mods": newValue.mods, "key": newValue.key], forKey: "hotkey") }
    }
    init(code: Int, mods: Int, key: String) { self.code = code; self.mods = mods; self.key = key }
    init(_ e: NSEvent) {
        var m = 0
        let f = e.modifierFlags
        if f.contains(.command) { m |= cmdKey }
        if f.contains(.option) { m |= optionKey }
        if f.contains(.control) { m |= controlKey }
        if f.contains(.shift) { m |= shiftKey }
        self.init(code: Int(e.keyCode), mods: m, key: (e.charactersIgnoringModifiers ?? "").lowercased())
    }
    private static let named = [kVK_Space: "␣", kVK_Return: "↩", kVK_Tab: "⇥", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
                                kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9",
                                kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12"]
    var label: String {
        (mods & controlKey != 0 ? "⌃" : "") + (mods & optionKey != 0 ? "⌥" : "") + (mods & shiftKey != 0 ? "⇧" : "") + (mods & cmdKey != 0 ? "⌘" : "")
            + (Self.named[code] ?? key.uppercased())
    }
    /// 为什么不能用；nil 表示可以。
    var problem: String? {
        let function = Self.named[code]?.hasPrefix("F") ?? false
        if !function, mods & (cmdKey | optionKey | controlKey) == 0 { return L("请至少带上 ⌘、⌥ 或 ⌃", "Include ⌘, ⌥ or ⌃") }
        if mods == cmdKey { return L("只带 ⌘ 会占用其他应用的常用按键，请再加一个修饰键", "⌘ alone would override common shortcuts. Add another modifier.") }
        return nil
    }

    private static var ref: EventHotKeyRef?
    private static var fire: (() -> Void)?
    /// 注册，返回是否成功（被别的应用占用时会失败）。
    @discardableResult static func register(_ k: Hotkey = current, _ action: (() -> Void)? = nil) -> Bool {
        if let action {
            if fire == nil {
                var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
                InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in DispatchQueue.main.async { Hotkey.fire?() }; return noErr }, 1, &spec, nil, nil)
            }
            fire = action
        }
        unregister()
        return RegisterEventHotKey(UInt32(k.code), UInt32(k.mods), EventHotKeyID(signature: 0x494E5350, id: 1), GetApplicationEventTarget(), 0, &ref) == noErr
    }
    static func unregister() { if let ref { UnregisterEventHotKey(ref) }; ref = nil }
}
