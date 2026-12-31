import AppKit
import ServiceManagement

final class Settings: NSObject, NSWindowDelegate {
    let window: NSWindow
    override init() {
        window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 520, height: 590), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: true)
        super.init()
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = L("设置", "Settings")
        window.isMovableByWindowBackground = true
        window.delegate = self
        window.contentView = Page()
        window.center()
        themed()
        for n in [Theme.changed, Language.changed] { NotificationCenter.default.addObserver(self, selector: #selector(themed), name: n, object: nil) }
    }
    func windowWillClose(_: Notification) { App.shared.settingsClosed() }
    @objc private func themed() {
        Theme.style(window)
        // 语言变了文字长短也变，整页重建最稳妥
        window.contentView = Page()
    }

    final class Page: Plate {
        private var skins = [Card]()
        private var notes = [(String, CGFloat)]()
        private var path = ""
        private var warn: String? { didSet { needsDisplay = true } }
        private var controls = [(NSView, CGFloat)]()

        override init(frame: NSRect) {
            super.init(frame: CGRect(x: 0, y: 0, width: 520, height: 590))
            for (i, s) in Skin.allCases.enumerated() {
                let c = Card(s)
                c.frame = CGRect(x: 28 + CGFloat(i) * 118, y: 116, width: 110, height: 74)
                skins.append(c)
                addSubview(c)
            }
            let faces = ["sans", "serif", "mono"]
            row(L("字体", "Font"), 228, Segment({ [L("黑体", "Sans"), L("宋体", "Serif"), L("等宽", "Mono")] }, faces.firstIndex(of: Prefs.face) ?? 0) { Prefs.face = faces[$0] })
            row(L("字号", "Size"), 272, Stepper({ "\(Int(Prefs.size))" }) { Prefs.size += CGFloat($0) })
            row(L("版心宽度", "Text width"), 316, Segment({ [L("窄", "Narrow"), L("适中", "Medium"), L("宽", "Wide")] }, Prefs.width < 700 ? 0 : Prefs.width > 760 ? 2 : 1) { Prefs.width = [620, 720, 900][$0] })
            let rec = Recorder { [unowned self] w in self.warn = w }
            row(L("速记快捷键", "Quick note shortcut"), 372, rec)
            row(L("登录时启动", "Open at login"), 416, Switch(SMAppService.mainApp.status == .enabled, L("登录时启动", "Open at login")) { [unowned self] on in
                do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { self.warn = error.localizedDescription }
                return SMAppService.mainApp.status == .enabled
            })
            row(L("文稿位置", "Notes folder"), 460, TextButton({ L("更改…", "Change…") }) { [unowned self] in self.choose() })
            path = (Prefs.library.path as NSString).abbreviatingWithTildeInPath
            row(L("界面语言", "Language"), 524, Segment({ ["中文", "EN"] }, Language.chinese ? 0 : 1) { Language.chinese = $0 == 0 })
        }
        required init?(coder: NSCoder) { nil }
        private func row(_ t: String, _ y: CGFloat, _ v: NSView) {
            notes.append((t, y))
            v.frame.origin = CGPoint(x: bounds.width - 32 - v.frame.width, y: y - v.frame.height / 2)
            addSubview(v)
        }
        private func choose() {
            let p = NSOpenPanel()
            p.canChooseDirectories = true
            p.canChooseFiles = false
            p.canCreateDirectories = true
            p.directoryURL = Prefs.library
            p.prompt = L("选用", "Choose")
            p.message = L("只切换位置，已有的文稿不会被移动。", "This only switches folders. Existing notes stay where they are.")
            guard let window else { return }
            p.beginSheetModal(for: window) { [weak self] r in
                guard r == .OK, let u = p.url else { return }
                Prefs.library = u
                self?.path = (u.path as NSString).abbreviatingWithTildeInPath
                self?.needsDisplay = true
            }
        }
        override func draw(_: NSRect) {
            let ink = Theme.ink
            Draw.box(bounds, ink.bg)
            let t = L("设置", "Settings")
            Draw.text(t, 30, 66, 24, ink.text, .bold)
            Draw.text(".", 30 + Draw.width(t, 24, .bold) + 1, 66, 24, ink.accent, .bold)
            Draw.text(L("皮肤", "Skin"), 32, 100, 11, ink.quiet, .semibold)
            for (s, y) in notes { Draw.text(s, 32, y, 13.5, ink.text) }
            for y in [344, 496] as [CGFloat] { Draw.box(CGRect(x: 32, y: y, width: bounds.width - 64, height: 1), ink.rule) }
            Draw.text(path, 32, 479, 11, ink.quiet, width: 330)
            if let warn { Draw.text(warn, 32, 392, 11, ink.coral, width: bounds.width - 64) }
            Draw.text(L("不联网，没有账号，也不收集任何信息", "Works offline. No accounts, no tracking."), 32, 562, 11, ink.quiet.withAlphaComponent(0.8))
        }
    }
    final class Card: Plate {
        required init?(coder: NSCoder) { nil }
        let skin: Skin
        init(_ s: Skin) { skin = s; super.init(frame: .zero); onClick = { Theme.skin = s }; setAccessibilityLabel(s.title) }
        override func draw(_: NSRect) {
            let k = skin.ink, on = Theme.skin == skin, r = bounds.insetBy(dx: 1, dy: 1)
            Draw.box(r, k.bg, 10)
            Draw.box(r, on ? Theme.ink.accent : hover ? Theme.ink.quiet : Theme.ink.rule, 10, stroke: on ? 2 : 1)
            Draw.box(CGRect(x: 14, y: 15, width: 34, height: 6), k.text, 3)
            Draw.box(CGRect(x: 14, y: 27, width: 62, height: 4), k.quiet.withAlphaComponent(0.5), 2)
            Draw.box(CGRect(x: 52, y: 15, width: 14, height: 6), k.accent, 3)
            Draw.text(skin.title, 14, 54, 11.5, k.text, .medium, width: 90)
        }
    }
    final class Stepper: Plate {
        required init?(coder: NSCoder) { nil }
        let value: () -> String, step: (Int) -> Void
        init(_ value: @escaping () -> String, _ step: @escaping (Int) -> Void) {
            self.value = value; self.step = step
            super.init(frame: CGRect(x: 0, y: 0, width: 110, height: 28))
            onClick = {}
            setAccessibilityLabel(L("字号", "Size"))
        }
        override func draw(_: NSRect) {
            let ink = Theme.ink, r = bounds.insetBy(dx: 0.5, dy: 0.5)
            Draw.box(r, ink.side, r.height / 2)
            Draw.box(r, ink.rule, r.height / 2, stroke: 1)
            Draw.symbol("minus", CGRect(x: 4, y: 0, width: 28, height: 28), ink.text, 11)
            Draw.symbol("plus", CGRect(x: 78, y: 0, width: 28, height: 28), ink.text, 11)
            let w = Draw.width(value(), 13, .medium)
            Draw.text(value(), 55 - w / 2, 14, 13, ink.text, .medium)
        }
        override func mouseUp(with e: NSEvent) { let x = convert(e.locationInWindow, from: nil).x; if x < 36 { step(-1) } else if x > 74 { step(1) }; needsDisplay = true }
        override func accessibilityRole() -> NSAccessibility.Role? { .incrementor }
        override func accessibilityValue() -> Any? { value() }
        override func accessibilityPerformIncrement() -> Bool { step(1); needsDisplay = true; return true }
        override func accessibilityPerformDecrement() -> Bool { step(-1); needsDisplay = true; return true }
    }
    /// 点一下再按组合键，录入新的快捷键。
    final class Recorder: Plate {
        required init?(coder: NSCoder) { nil }
        private var on = false { didSet { needsDisplay = true } }
        private let warn: (String?) -> Void
        init(_ warn: @escaping (String?) -> Void) {
            self.warn = warn
            super.init(frame: CGRect(x: 0, y: 0, width: 130, height: 28))
            setAccessibilityLabel(L("速记快捷键", "Quick note shortcut"))
            onClick = { [unowned self] in self.window?.makeFirstResponder(self); self.on = true; Hotkey.unregister() }
        }
        override var acceptsFirstResponder: Bool { true }
        override func resignFirstResponder() -> Bool { if on { on = false; Hotkey.register() }; return true }
        override func performKeyEquivalent(with e: NSEvent) -> Bool { if on, e.type == .keyDown { take(e); return true }; return false }
        override func keyDown(with e: NSEvent) { if on { take(e) } else { super.keyDown(with: e) } }
        private func take(_ e: NSEvent) {
            if e.keyCode == 53 { on = false; Hotkey.register(); return warn(nil) }
            let k = Hotkey(e)
            if let p = k.problem { return warn(p) }
            guard Hotkey.register(k) else { Hotkey.register(); on = false; return warn(L("\(k.label) 已被别的应用占用", "\(k.label) is taken by another app")) }
            Hotkey.current = k
            on = false
            warn(nil)
            App.shared.rebuild()
        }
        override func draw(_: NSRect) {
            let ink = Theme.ink, r = bounds.insetBy(dx: 0.5, dy: 0.5), t = on ? L("按下组合键", "Press keys") : Hotkey.current.label
            Draw.box(r, on ? ink.tint : ink.side, 8)
            Draw.box(r, on ? ink.accent : ink.rule, 8, stroke: 1)
            let w = Draw.width(t, 13, .medium)
            Draw.text(t, bounds.midX - w / 2, bounds.midY, 13, on ? ink.quiet : ink.text, .medium)
        }
        override func accessibilityValue() -> Any? { Hotkey.current.label }
    }
}
