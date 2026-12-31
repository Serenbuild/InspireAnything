import AppKit

/// 速记窗：不激活应用、不打断手头的事，写完即走。
final class Capture: NSObject, NSWindowDelegate {
    final class Panel: NSPanel {
        weak var owner: Capture?
        override var canBecomeKey: Bool { true }
        override func cancelOperation(_: Any?) { owner?.hide() }
        override func performKeyEquivalent(with e: NSEvent) -> Bool {
            if e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, e.keyCode == 36 { owner?.commit(); return true }
            if e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, e.charactersIgnoringModifiers == "w" { owner?.hide(); return true }
            return super.performKeyEquivalent(with: e) || NSApp.mainMenu?.performKeyEquivalent(with: e) ?? false
        }
    }
    let panel: Panel, editor: EditorView
    private let scroll: NSScrollView, card = Card()
    private var timer: Timer?
    static var draft = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("InspireAnything/draft.md")

    override init() {
        panel = Panel(contentRect: CGRect(x: 0, y: 0, width: 540, height: 236), styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: true)
        (scroll, editor) = EditorView.make()
        super.init()
        panel.owner = self
        panel.delegate = self
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.animationBehavior = .utilityWindow
        panel.minSize = CGSize(width: 380, height: 170)
        panel.title = L("速记", "Quick Note")
        editor.margin = 24
        editor.inset = 6
        editor.tail = 12
        editor.fixedSize = 15
        editor.restyle()
        card.owner = self
        card.addSubview(scroll)
        panel.contentView = card
        editor.show(Text((try? String(contentsOf: Self.draft, encoding: .utf8)) ?? ""), folder: nil)
        editor.text.select(editor.text.length, editor.text.length)
        editor.onEdit = { [unowned self] in
            self.card.failed = nil
            self.card.needsDisplay = true
            self.timer?.invalidate()
            self.timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in self?.keep() }
        }
        themed()
        for n in [Theme.changed, Language.changed] { NotificationCenter.default.addObserver(self, selector: #selector(themed), name: n, object: nil) }
    }
    @objc private func themed() {
        panel.appearance = NSAppearance(named: Theme.skin == .monochrome ? .darkAqua : .aqua)
        editor.placeholder = L("此刻在想什么", "What’s on your mind")
        editor.needsDisplay = true
    }
    var visible: Bool { panel.isVisible }
    func toggle() { visible && panel.isKeyWindow ? hide() : show() }
    func show() {
        if !visible {
            let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
            if let v = screen?.visibleFrame { panel.setFrameOrigin(CGPoint(x: round(v.midX - panel.frame.width / 2), y: round(v.maxY - v.height * 0.24 - panel.frame.height))) }
        }
        card.date = Date()
        card.needsDisplay = true
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(editor)
        editor.refresh()
    }
    /// 收起，没写完的内容留着。
    func hide() {
        editor.settle()
        keep()
        panel.orderOut(nil)
    }
    func windowDidResignKey(_: Notification) { keep() }
    /// 草稿落盘。拼音还没上屏时先不存。
    func keep() {
        timer?.invalidate()
        guard !editor.text.composing else { return }
        let s = editor.text.string
        if s.isEmpty { try? FileManager.default.removeItem(at: Self.draft) } else { try? Document.write(Data(s.utf8), to: Self.draft) }
    }
    /// 收进当天手帐。写入成功才清空，失败时原文留在窗里。
    func commit(_ date: Date = Date()) {
        editor.settle()
        let s = editor.text.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return hide() }
        do { try Self.file(s, date) } catch {
            card.failed = L("没有存进去：", "Not saved: ") + error.localizedDescription
            card.needsDisplay = true
            return NSSound.beep()
        }
        App.shared.desk?.sidebar.rescan()
        editor.show(Text(), folder: nil)
        keep()
        panel.orderOut(nil)
    }
    static func file(_ s: String, _ date: Date) throws {
        let url = try Library.ensureToday(date)
        if try App.shared.desk?.append(s, url) ?? false { return }
        for _ in 0..<3 { // 正好撞上别处在写，就重新读一遍再接
            let doc = try Document(url)
            Library.append(s, to: doc, date)
            if try doc.save() != .conflict { return }
        }
        throw CocoaError(.fileWriteUnknown)
    }

    final class Card: Plate {
        unowned var owner: Capture!
        var date = Date()
        var failed: String?
        override func layout() {
            super.layout()
            subviews.first?.frame = CGRect(x: 1, y: 40, width: bounds.width - 2, height: bounds.height - 40 - 36)
        }
        override func draw(_: NSRect) {
            let ink = Theme.ink, r = bounds.insetBy(dx: 0.5, dy: 0.5)
            Draw.box(r, ink.bg, 16)
            Draw.box(r, ink.rule, 16, stroke: 1)
            Mark.draw(CGRect(x: 18, y: 12, width: 20, height: 20), ink.accent, ink.accent, flipped: true, weight: 1.2)
            let f = DateFormatter()
            f.locale = Locale(identifier: Language.chinese ? "zh_CN" : "en_US")
            f.dateFormat = Language.chinese ? "M月d日 EEEE" : "EEEE, MMM d"
            Draw.text(L("手帐", "Journal"), 42, 22, 12.5, ink.text, .semibold)
            Draw.text(f.string(from: date), 42 + Draw.width(L("手帐", "Journal"), 12.5, .semibold) + 8, 22, 12, ink.quiet)
            let y = bounds.height - 19
            if let failed { return Draw.text(failed, 24, y, 11.5, ink.coral, width: bounds.width - 48) }
            Draw.text(L("⌘↩ 收进手帐", "⌘↩ Save"), bounds.width - 24, y, 11.5, ink.accent, .medium, right: true)
            Draw.text(L("esc 先收起，内容会留着", "esc hides and keeps your draft"), 24, y, 11.5, ink.quiet.withAlphaComponent(0.8), width: bounds.width - 140)
        }
    }
}
