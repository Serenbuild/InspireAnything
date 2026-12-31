import AppKit
import CoreServices

/// 主窗口：侧栏加编辑区。
final class Desk: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    let window: NSWindow
    private(set) var current: Document?
    private var docs = [Document]() // 最近用过的几篇，保留撤销记录
    let editor: EditorView, scroll: NSScrollView
    private(set) var sidebar: Sidebar!
    let find = FindBar()
    private var finder: Palette?
    private let root = Root(), head = Head(), foot = Foot(), empty = Empty()
    private var timer: Timer?, counter: Timer?
    private var stream: FSEventStreamRef?
    private var asking = false
    var folded: Bool { didSet { Prefs.store.set(folded, forKey: "sidebarFolded") } }

    init(visible: Bool = true) {
        folded = Prefs.store.bool(forKey: "sidebarFolded")
        window = Frame(contentRect: CGRect(x: 0, y: 0, width: 1080, height: 720), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
        (scroll, editor) = EditorView.make()
        super.init()
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.minSize = CGSize(width: 560, height: 380)
        window.title = "InspireAnything"
        window.tabbingMode = .disallowed
        window.delegate = self
        window.center()
        if visible { window.setFrameAutosaveName("Desk") }
        sidebar = Sidebar(self)
        root.desk = self
        head.desk = self
        find.desk = self
        [scroll, head, foot, empty, find, sidebar].forEach(root.addSubview)
        find.isHidden = true
        window.contentView = root
        window.acceptsMouseMovedEvents = true
        editor.onEdit = { [unowned self] in self.edited() }
        editor.onSelect = { [unowned self] in self.status() }
        editor.onOpen = { [unowned self] u in self.follow(u) }
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(themed), name: Theme.changed, object: nil)
        nc.addObserver(self, selector: #selector(themed), name: Language.changed, object: nil)
        nc.addObserver(self, selector: #selector(relocate), name: Prefs.changed, object: nil)
        nc.addObserver(self, selector: #selector(outside), name: NSApplication.didBecomeActiveNotification, object: nil)
        nc.addObserver(self, selector: #selector(flush), name: NSApplication.didResignActiveNotification, object: nil)
        themed()
        watch()
        sidebar.rescan()
        present(nil)
    }
    deinit { unwatch(); timer?.invalidate(); counter?.invalidate() }

    // —— 打开与切换 ——

    func focus() { window.makeFirstResponder(editor) }
    @discardableResult func open(_ url: URL, line: Int? = nil, col: Int = 0, len: Int = 0, focus: Bool = true) -> Bool {
        let url = url.standardizedFileURL
        if current?.url.path != url.path {
            guard store() else { return false }
            current?.scroll = scroll.contentView.bounds.minY
            do {
                let doc = try docs.first { $0.url.path == url.path } ?? Document(url)
                if doc.changedOutside(), !doc.dirty { try doc.reload() }
                docs.removeAll { $0 === doc }
                docs.append(doc)
                // 只清理已经存好的旧文稿
                while docs.count > 8, let k = docs.firstIndex(where: { !$0.dirty && $0 !== doc }) { docs.remove(at: k) }
                present(doc)
            } catch {
                alert(L("打不开「\(url.lastPathComponent)」", "Can’t open “\(url.lastPathComponent)”"), error.localizedDescription, [L("好", "OK")], in: window)
                return false
            }
        }
        if let line, let doc = current, line < doc.text.lines {
            let r = doc.text.range(line: line), a = min(r.a + col, r.b)
            editor.center(a, min(a + len, r.b))
        }
        if focus { self.focus() }
        return true
    }
    private func present(_ doc: Document?) {
        current = doc
        find.close()
        editor.show(doc?.text ?? Text(), folder: doc?.url.deletingLastPathComponent())
        scroll.contentView.setBoundsOrigin(CGPoint(x: 0, y: doc?.scroll ?? 0))
        editor.measure()
        scroll.isHidden = doc == nil
        foot.isHidden = doc == nil
        empty.isHidden = doc != nil
        window.representedURL = doc?.url
        window.title = doc.map { name($0.url) } ?? "InspireAnything"
        if let doc { Prefs.store.set(doc.url.path, forKey: "lastNote") }
        head.needsDisplay = true
        head.fold()
        sidebar.mark()
        status()
        recount()
    }
    func name(_ u: URL) -> String { Document.markdown(u) ? u.deletingPathExtension().lastPathComponent : u.lastPathComponent }
    func newNote() {
        attempt {
            let u = Library.free(self.sidebar.target, L("无标题", "Untitled"), "md")
            try Document.write(Data(), to: u)
            self.open(u)
            self.sidebar.rescan()
        }
    }
    func openToday() { attempt { self.open(try Library.ensureToday()); self.sidebar.rescan(); let n = self.editor.text.length; self.editor.center(n, n) } }
    /// 点开正文里的链接。网页交给浏览器，本地文稿在这里打开。
    private func follow(_ u: URL) {
        if u.isFileURL {
            guard FileManager.default.fileExists(atPath: u.path) else { return NSSound.beep() }
            if Document.markdown(u) || Text.lang(u.pathExtension) > 0 { open(u) } else { NSWorkspace.shared.activateFileViewerSelecting([u]) }
        } else if ["http", "https", "mailto"].contains(u.scheme?.lowercased() ?? "") { NSWorkspace.shared.open(u) }
        else { NSSound.beep() }
    }
    func attempt(_ f: () throws -> Void) {
        do { try f() } catch { alert(L("没有完成", "That didn’t work"), error.localizedDescription, [L("好", "OK")], in: window) }
    }

    // —— 保存 ——

    private func edited() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: false) { [weak self] _ in self?.autosave() }
        counter?.invalidate()
        counter = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { [weak self] _ in self?.recount() }
        if !find.isHidden { find.search(jump: false) }
        foot.saved = false
        root.dim(true)
    }
    private func autosave() {
        guard let doc = current else { return }
        if doc.text.composing { return edited() } // 拼音还没上屏，等一等
        store()
    }
    @objc func flush() { store() }
    /// 保存全部改动。返回 false 表示有文稿没存下来，需要用户决定。
    @discardableResult func store() -> Bool {
        editor.settle()
        for doc in docs where doc.dirty {
            do {
                if try doc.save() == .conflict { resolve(doc); return false }
            } catch {
                guard !asking else { return false }
                asking = true
                alert(L("「\(name(doc.url))」没有保存成功", "“\(name(doc.url))” wasn’t saved"), error.localizedDescription + "\n" + L("内容还在窗口里，可以另存一份到别处。", "Your text is still here. You can save a copy elsewhere."),
                      [L("另存副本…", "Save a Copy…"), L("稍后再试", "Later")], in: window) { [weak self] k in
                    self?.asking = false
                    if k == 0 { self?.export(doc) }
                }
                return false
            }
        }
        foot.saved = true
        return true
    }
    /// 磁盘上的版本和这里的都有新改动，交给用户选。
    private func resolve(_ doc: Document) {
        guard !asking else { return }
        asking = true
        alert(L("「\(name(doc.url))」在别处也被改过", "“\(name(doc.url))” was also changed elsewhere"),
              L("两边都有新内容。可以两份都留，或者只用其中一份。", "Both versions have new content. Keep both, or pick one."),
              [L("两份都留", "Keep Both"), L("用我这份", "Use Mine"), L("用磁盘上的", "Use the One on Disk")], in: window) { [weak self] k in
            guard let self else { return }
            self.asking = false
            self.attempt {
                if k == 1 { try doc.save(force: true) } else {
                    if k == 0 { _ = try doc.saveCopy() }
                    try doc.reload()
                    if doc === self.current { self.present(doc) }
                }
                self.foot.saved = true
                self.sidebar.rescan()
            }
        }
    }
    func export(_ doc: Document) {
        let p = NSSavePanel()
        p.nameFieldStringValue = doc.url.lastPathComponent
        p.beginSheetModal(for: window) { [weak self] r in
            guard r == .OK, let u = p.url else { return }
            self?.attempt { try Document.write(doc.text.utf8(), to: u) }
        }
    }
    /// 别处改动了文件：没有未保存的内容就直接换成新的，否则询问。
    @objc func outside() {
        guard let doc = current, !asking else { return }
        guard doc.changedOutside() else { return }
        if doc.dirty { resolve(doc) } else {
            let m = doc.text.main.head, y = scroll.contentView.bounds.minY
            attempt { try doc.reload() }
            doc.text.select(min(m, doc.text.length), min(m, doc.text.length))
            doc.scroll = y
            present(doc)
        }
    }
    /// 速记写进来的内容：当天手帐已经打开就直接接在后面，撤销记录也在。
    func append(_ note: String, _ url: URL) throws -> Bool {
        guard let doc = docs.first(where: { $0.url.path == url.path }) else { return false }
        if doc === current { editor.settle() }
        if doc.changedOutside() { if doc.dirty { return false }; try doc.reload(); if doc === current { present(doc) } }
        Library.append(note, to: doc)
        guard try doc.save() != .conflict else { return false }
        if doc === current { editor.refresh(reveal: false) }
        return true
    }

    // —— 文件改动后的跟进 ——

    func relocated(_ old: URL, _ new: URL) {
        for d in docs where d.url.path == old.path || d.url.path.hasPrefix(old.path + "/") {
            d.moved(to: URL(fileURLWithPath: new.path + d.url.path.dropFirst(old.path.count)))
        }
        if let c = current { editor.folder = c.url.deletingLastPathComponent(); window.representedURL = c.url; window.title = name(c.url); Prefs.store.set(c.url.path, forKey: "lastNote") }
        head.needsDisplay = true
        sidebar.mark()
    }
    func trash(_ url: URL) {
        guard store() else { return }
        attempt {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            self.docs.removeAll { $0.url.path == url.path || $0.url.path.hasPrefix(url.path + "/") }
            if let c = self.current, !self.docs.contains(where: { $0 === c }) { self.present(self.docs.last) }
            self.sidebar.rescan()
        }
    }

    // —— 监视文件夹 ——

    private var library = Prefs.library
    @objc private func relocate() {
        guard library.path != Prefs.library.path else { return }
        library = Prefs.library
        unwatch()
        watch()
        sidebar.rescan()
    }
    private func watch() {
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        stream = FSEventStreamCreate(nil, { _, info, _, _, _, _ in
            let d = Unmanaged<Desk>.fromOpaque(info!).takeUnretainedValue()
            d.outside()
            d.sidebar.rescan()
        }, &ctx, [library.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.4, FSEventStreamCreateFlags(kFSEventStreamCreateFlagIgnoreSelf))
        if let stream { FSEventStreamSetDispatchQueue(stream, .main); FSEventStreamStart(stream) }
    }
    private func unwatch() {
        if let stream { FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream) }
        stream = nil
    }

    // —— 界面 ——

    @objc func themed() {
        Theme.style(window)
        root.needsDisplay = true
        status()
        recount()
    }
    private func status() {
        guard let t = current?.text else { return }
        let c = t.cursors
        if c.count > 1 { foot.place = L("\(c.count) 个光标", "\(c.count) carets") }
        else if t.markdown { foot.place = "" }
        else { let i = t.line(of: c[0].head); foot.place = L("第 \(i + 1) 行，第 \(c[0].head - t.range(line: i).a + 1) 列", "Ln \(i + 1), Col \(c[0].head - t.range(line: i).a + 1)") }
        head.source.on = editor.source
    }
    private func recount() {
        guard let t = current?.text else { return }
        var chars = 0
        let n = insp_count(t.core, &chars)
        foot.count = t.markdown ? L("\(n) 字", n == 1 ? "1 word" : "\(n) words") : L("\(t.lines) 行", "\(t.lines) lines")
    }
    @objc func toggleSidebar() { folded.toggle(); root.arrange(animated: true); head.fold() }
    func palette(full: Bool) {
        if let f = finder { f.full = full; f.focus(); return }
        let p = Palette(self, full: full)
        finder = p
        root.addSubview(p)
        root.arrange()
        p.focus()
    }
    func closePalette() { finder?.removeFromSuperview(); finder = nil; focus() }
    func showFind(replace: Bool) {
        guard current != nil else { return }
        find.open(replace: replace)
        root.arrange()
    }
    func arrange() { root.arrange() }
    func renameCurrent() { if let u = current?.url { if folded { toggleSidebar() }; sidebar.rescan { [weak self] in self?.sidebar.begin(u) } } }

    func windowShouldClose(_: NSWindow) -> Bool { store() }
    func windowWillClose(_: Notification) { App.shared.deskClosed() }
    func windowDidEnterFullScreen(_: Notification) { head.fold() }
    func windowDidExitFullScreen(_: Notification) { head.fold() }

    final class Frame: NSWindow {
        override func mouseMoved(with event: NSEvent) { super.mouseMoved(with: event); (contentView as? Root)?.dim(false) }
        override func cancelOperation(_: Any?) { (contentView as? Root)?.desk.find.close() }
    }
    final class Root: NSView {
        unowned var desk: Desk!
        private var dimmed = false
        override var isFlipped: Bool { true }
        override func draw(_: NSRect) { Draw.box(bounds, Theme.ink.bg) }
        override func resizeSubviews(withOldSize _: NSSize) { arrange() }
        /// 打字时顶栏和底栏淡出，动鼠标再回来。
        func dim(_ on: Bool) {
            guard on != dimmed else { return }
            dimmed = on
            NSAnimationContext.runAnimationGroup { c in
                c.duration = on ? 0.6 : 0.15
                desk.head.animator().alphaValue = on ? 0.12 : 1
                desk.foot.animator().alphaValue = on ? 0.35 : 1
            }
        }
        func arrange(animated: Bool = false) {
            guard desk != nil else { return }
            let side: CGFloat = 236, x = desk.folded ? 0 : side, w = bounds.width - x, bar = desk.find.isHidden ? 0 : desk.find.height
            let put = { (v: NSView, r: CGRect) in if animated { v.animator().frame = r } else { v.frame = r } }
            NSAnimationContext.runAnimationGroup { c in
                c.duration = animated ? 0.2 : 0
                put(desk.sidebar, CGRect(x: x - side, y: 0, width: side, height: bounds.height))
                put(desk.head, CGRect(x: x, y: 0, width: w, height: 48))
                put(desk.find, CGRect(x: x, y: 48, width: w, height: max(bar, 1)))
                put(desk.scroll, CGRect(x: x, y: 48 + bar, width: w, height: max(1, bounds.height - 48 - bar - 30)))
                put(desk.foot, CGRect(x: x, y: bounds.height - 30, width: w, height: 30))
                put(desk.empty, CGRect(x: x, y: 48, width: w, height: bounds.height - 48))
            }
            if let p = desk.finder { p.frame = CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height) }
        }
    }
    final class Head: Plate {
        unowned var desk: Desk!
        private lazy var side = IconButton("sidebar.left", L("收起或展开侧栏", "Toggle Sidebar")) { [unowned self] in self.desk.toggleSidebar() }
        lazy var source = IconButton("chevron.left.forwardslash.chevron.right", L("显示源码", "Show Source")) { [unowned self] in self.desk.editor.toggleSource(nil) }
        private lazy var search = IconButton("magnifyingglass", L("在文稿中查找", "Find in Note")) { [unowned self] in self.desk.showFind(replace: false) }
        override func viewDidMoveToWindow() { if subviews.isEmpty { [side, source, search].forEach(addSubview) } }
        override func layout() {
            super.layout()
            let lights = desk.folded && !(window?.styleMask.contains(.fullScreen) ?? false)
            side.frame.origin = CGPoint(x: lights ? 86 : 14, y: 11)
            search.frame.origin = CGPoint(x: bounds.width - 46, y: 11)
            source.frame.origin = CGPoint(x: bounds.width - 80, y: 11)
        }
        func fold() { needsLayout = true; source.isHidden = !(desk.current?.text.markdown ?? false); search.isHidden = desk.current == nil }
        override func draw(_: NSRect) {
            guard let u = desk.current?.url else { return }
            let t = desk.name(u), w = min(ceil(Draw.width(t, 13, .medium)), bounds.width - 300)
            Draw.text(t, bounds.midX - w / 2, 25, 13, Theme.ink.quiet, .medium, width: w)
        }
        override func mouseUp(with e: NSEvent) { if e.clickCount == 2, abs(convert(e.locationInWindow, from: nil).x - bounds.midX) < 160 { desk.renameCurrent() } }
    }
    final class Foot: Plate {
        var count = "" { didSet { needsDisplay = true } }
        var place = "" { didSet { if place != oldValue { needsDisplay = true } } }
        var saved = true { didSet { if saved != oldValue { needsDisplay = true } } }
        override func draw(_: NSRect) {
            let ink = Theme.ink
            Draw.text(count, bounds.width - 22, 14, 11.5, ink.quiet, right: true)
            let w = Draw.width(count, 11.5)
            Draw.box(CGRect(x: bounds.width - 34 - w, y: 11.5, width: 5, height: 5), saved ? ink.success.withAlphaComponent(0.7) : ink.accent, 2.5)
            Draw.text(place, 22, 14, 11.5, ink.quiet)
        }
    }
    final class Empty: Plate {
        override func draw(_: NSRect) {
            let ink = Theme.ink, m = CGPoint(x: bounds.midX, y: bounds.midY - 40)
            Mark.draw(CGRect(x: m.x - 32, y: m.y - 60, width: 64, height: 64), ink.rule, ink.accent, flipped: true)
            let t = L("⌘N 新文稿　⌘T 今天的手帐　⌘P 查找", "⌘N New Note   ⌘T Today   ⌘P Find")
            let w = Draw.width(t, 13)
            Draw.text(t, m.x - w / 2, m.y + 40, 13, ink.quiet)
        }
    }
}
