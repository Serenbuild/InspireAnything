import AppKit

final class App: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    static let shared = App()
    private(set) var desk: Desk?
    private(set) lazy var capture: Capture = { captureMade = true; return Capture() }()
    private var captureMade = false
    private var prefs: Settings?
    private var guide: Guide?
    private var item: NSStatusItem?
    private var opened = false

    func applicationWillFinishLaunching(_: Notification) { rebuild() }
    func applicationDidFinishLaunching(_: Notification) {
        let first = prepare()
        let bar = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let image = NSImage(size: CGSize(width: 18, height: 18), flipped: false) { r in Mark.draw(r.insetBy(dx: -1, dy: -1), .black, .black, flipped: false, weight: 0.95); return true }
        image.isTemplate = true
        image.accessibilityDescription = "InspireAnything"
        bar.button?.image = image
        item = bar
        rebuild()
        if !Hotkey.register(.current, { [unowned self] in self.capture.toggle() }) {
            NSLog("快捷键被占用") // 设置页里可以换一个
        }
        NotificationCenter.default.addObserver(self, selector: #selector(rebuild), name: Language.changed, object: nil)
        // 登录时自动启动就安静待在菜单栏，不弹主窗口
        let e = NSAppleEventManager.shared().currentAppleEvent
        let login = e?.eventID == kAEOpenApplication && e?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        #if PROBE
        NSApp.setActivationPolicy(.accessory)
        Task { @MainActor in await Probe.run() }
        #else
        if login { NSApp.setActivationPolicy(.accessory) } else if !opened { showDesk(nil); if first { film(nil) } }
        #endif
    }
    /// 第一次使用：建好文稿文件夹，放一篇说明。
    private func prepare() -> Bool {
        let root = Prefs.library, fm = FileManager.default
        guard !fm.fileExists(atPath: root.path) else { return false }
        do {
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            let u = root.appendingPathComponent(L("欢迎", "Welcome") + ".md")
            try Document.write(Data(Library.welcome.utf8), to: u)
            Prefs.store.set(u.path, forKey: "lastNote")
        } catch { alert(L("建不了文稿文件夹", "Can’t create the notes folder"), error.localizedDescription, [L("好", "OK")], in: nil) }
        return true
    }
    @objc func showDesk(_: Any?) {
        if desk == nil {
            NSApp.setActivationPolicy(.regular)
            let d = Desk()
            desk = d
            if let p = Prefs.store.string(forKey: "lastNote"), FileManager.default.fileExists(atPath: p) { d.open(URL(fileURLWithPath: p)) }
        }
        NSApp.activate(ignoringOtherApps: true)
        desk?.window.makeKeyAndOrderFront(nil)
    }
    /// 关掉主窗口就释放它，只留菜单栏。
    func deskClosed() {
        DispatchQueue.main.async {
            // 系统会把刚关掉的窗口再留一阵，先拆掉内容并缩小，画面缓存就能马上释放
            if let w = self.desk?.window {
                w.contentView = nil
                w.setFrameAutosaveName("") // 先停掉位置记忆，再缩小
                w.minSize = .zero
                w.setFrame(CGRect(x: 0, y: 0, width: 1, height: 1), display: false)
            }
            self.desk = nil
            self.trim()
            if self.prefs == nil, self.guide == nil { NSApp.setActivationPolicy(.accessory) }
        }
    }
    func settingsClosed() {
        DispatchQueue.main.async {
            self.prefs?.window.contentView = nil
            self.prefs = nil
            if self.desk == nil, self.guide == nil { NSApp.setActivationPolicy(.accessory); self.trim() }
        }
    }
    private func guideClosed() {
        DispatchQueue.main.async {
            self.guide?.window.contentView = nil
            self.guide?.window.setFrame(CGRect(x: 0, y: 0, width: 1, height: 1), display: false) // 窗口的画面缓存马上释放
            self.guide = nil
            if let desk = self.desk { desk.window.makeKeyAndOrderFront(nil); desk.focus() }
            else if self.prefs == nil { NSApp.setActivationPolicy(.accessory); self.trim() }
        }
    }
    /// 只剩菜单栏时把空闲内存还给系统。
    private func trim() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { if self.desk == nil { malloc_zone_pressure_relief(nil, 0) } }
    }
    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows: Bool) -> Bool { showDesk(nil); return false }
    func application(_: NSApplication, open urls: [URL]) {
        opened = true
        showDesk(nil)
        for u in urls {
            if (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false { continue }
            desk?.open(u)
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { false }
    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        if captureMade { capture.editor.settle(); capture.keep() }
        if let desk, !desk.store() { return .terminateCancel }
        return .terminateNow
    }
    func applicationSupportsSecureRestorableState(_: NSApplication) -> Bool { true }

    #if SELF_TEST
    func adopt(_ d: Desk?) { desk = d }
    #endif

    // —— 菜单动作 ——

    private func withDesk(_ f: (Desk) -> Void) { showDesk(nil); if let desk { f(desk) } }
    @objc func newNote(_: Any?) { withDesk { $0.newNote() } }
    @objc func today(_: Any?) { withDesk { $0.openToday() } }
    @objc func quick(_: Any?) { capture.toggle() }
    @objc func openFile(_: Any?) {
        withDesk { d in
            let p = NSOpenPanel()
            p.beginSheetModal(for: d.window) { r in if r == .OK, let u = p.url { d.open(u) } }
        }
    }
    @objc func save(_: Any?) { desk?.store() }
    @objc func saveCopy(_: Any?) { if let d = desk, let c = d.current { d.export(c) } }
    @objc func rename(_: Any?) { desk?.renameCurrent() }
    @objc func goFile(_: Any?) { withDesk { $0.palette(full: false) } }
    @objc func goText(_: Any?) { withDesk { $0.palette(full: true) } }
    @objc func find(_: Any?) { desk?.showFind(replace: false) }
    @objc func replace(_: Any?) { desk?.showFind(replace: true) }
    @objc func findNext(_: Any?) { desk?.find.step(back: false) }
    @objc func findPrevious(_: Any?) { desk?.find.step(back: true) }
    @objc func sidebar(_: Any?) { desk?.toggleSidebar() }
    @objc func bigger(_: Any?) { Prefs.size += 1 }
    @objc func smaller(_: Any?) { Prefs.size -= 1 }
    @objc func settings(_: Any?) {
        NSApp.setActivationPolicy(.regular)
        if prefs == nil { prefs = Settings() }
        NSApp.activate(ignoringOtherApps: true)
        prefs?.window.makeKeyAndOrderFront(nil)
    }
    @objc func film(_: Any?) {
        if guide == nil { guide = Guide(Film()) { [unowned self] in self.guideClosed() } }
        guard let guide else { return NSSound.beep() }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        guide.show()
    }
    @objc func skin(_ i: NSMenuItem) { Theme.skin = Skin.allCases[i.tag] }
    func validateMenuItem(_ i: NSMenuItem) -> Bool {
        switch i.action {
        case #selector(skin(_:)): i.state = Theme.skin == Skin.allCases[i.tag] ? .on : .off; return true
        case #selector(save(_:)), #selector(saveCopy(_:)), #selector(rename(_:)), #selector(find(_:)), #selector(replace(_:)), #selector(findNext(_:)), #selector(findPrevious(_:)):
            return desk?.current != nil && desk?.window.isKeyWindow ?? false
        case #selector(sidebar(_:)): return desk != nil
        default: return true
        }
    }

    @objc func rebuild() {
        let main = NSMenu()
        func menu(_ title: String, _ build: (NSMenu) -> Void) {
            let i = NSMenuItem(), m = NSMenu(title: title)
            build(m)
            i.submenu = m
            main.addItem(i)
        }
        func add(_ m: NSMenu, _ t: String, _ a: Selector, _ k: String = "", _ mods: NSEvent.ModifierFlags = .command, mine: Bool = true, tag: Int = 0) {
            let i = m.addItem(withTitle: t, action: a, keyEquivalent: k)
            i.keyEquivalentModifierMask = mods
            i.tag = tag
            if mine { i.target = self }
        }
        func cmd(_ m: NSMenu, _ t: String, _ c: Int, _ arg: Int = 0, _ k: String = "", _ mods: NSEvent.ModifierFlags = .command) {
            add(m, t, #selector(EditorView.command(_:)), k, mods, mine: false, tag: c * 100 + arg)
        }
        let up = String(UnicodeScalar(NSUpArrowFunctionKey)!), down = String(UnicodeScalar(NSDownArrowFunctionKey)!)
        menu("InspireAnything") { m in
            add(m, L("关于 InspireAnything", "About InspireAnything"), #selector(NSApplication.orderFrontStandardAboutPanel(_:)), mine: false)
            m.addItem(.separator())
            add(m, L("设置…", "Settings…"), #selector(settings(_:)), ",")
            m.addItem(.separator())
            add(m, L("隐藏", "Hide"), #selector(NSApplication.hide(_:)), "h", mine: false)
            add(m, L("退出", "Quit"), #selector(NSApplication.terminate(_:)), "q", mine: false)
        }
        menu(L("文件", "File")) { m in
            add(m, L("新文稿", "New Note"), #selector(newNote(_:)), "n")
            add(m, L("今天的手帐", "Today"), #selector(today(_:)), "t")
            add(m, L("速记", "Quick Note") + "　" + Hotkey.current.label, #selector(quick(_:)))
            m.addItem(.separator())
            add(m, L("打开…", "Open…"), #selector(openFile(_:)), "o")
            add(m, L("查找文稿…", "Find Notes…"), #selector(goFile(_:)), "p")
            add(m, L("搜索全部内容…", "Search Everything…"), #selector(goText(_:)), "f", [.command, .shift])
            m.addItem(.separator())
            add(m, L("保存", "Save"), #selector(save(_:)), "s")
            add(m, L("另存副本…", "Save a Copy…"), #selector(saveCopy(_:)), "s", [.command, .shift])
            add(m, L("重命名", "Rename"), #selector(rename(_:)))
            add(m, L("关闭窗口", "Close Window"), #selector(NSWindow.performClose(_:)), "w", mine: false)
        }
        menu(L("编辑", "Edit")) { m in
            add(m, L("撤销", "Undo"), #selector(EditorView.undo(_:)), "z", mine: false)
            add(m, L("重做", "Redo"), #selector(EditorView.redo(_:)), "z", [.command, .shift], mine: false)
            m.addItem(.separator())
            add(m, L("剪切", "Cut"), #selector(NSText.cut(_:)), "x", mine: false)
            add(m, L("拷贝", "Copy"), #selector(NSText.copy(_:)), "c", mine: false)
            add(m, L("粘贴", "Paste"), #selector(NSText.paste(_:)), "v", mine: false)
            add(m, L("全选", "Select All"), #selector(NSText.selectAll(_:)), "a", mine: false)
            m.addItem(.separator())
            add(m, L("查找", "Find"), #selector(find(_:)), "f")
            add(m, L("查找与替换", "Find and Replace"), #selector(replace(_:)), "f", [.command, .option])
            add(m, L("下一处", "Find Next"), #selector(findNext(_:)), "g")
            add(m, L("上一处", "Find Previous"), #selector(findPrevious(_:)), "g", [.command, .shift])
        }
        menu(L("选择", "Selection")) { m in
            cmd(m, L("拆成多行光标", "Split into Lines"), Int(KSplitLines), 0, "l", [.command, .shift])
            cmd(m, L("选中整行", "Select Line"), Int(KSelectLine), 0, "l")
            m.addItem(.separator())
            cmd(m, L("选中下一处相同内容", "Add Next Match"), Int(KNextSame), 0, "d")
            cmd(m, L("跳过这处，选下一处", "Skip and Add Next"), Int(KNextSame), 1, "d", [.command, .option])
            cmd(m, L("选中全部相同内容", "Select All Matches"), Int(KAllSame), 0, "g", [.command, .control])
            m.addItem(.separator())
            add(m, L("在上方加光标", "Add Caret Above"), #selector(EditorView.caretAbove(_:)), up, [.control, .shift], mine: false)
            add(m, L("在下方加光标", "Add Caret Below"), #selector(EditorView.caretBelow(_:)), down, [.control, .shift], mine: false)
        }
        menu(L("行", "Line")) { m in
            cmd(m, L("上移", "Move Up"), Int(KMoveLines), 0, up, [.command, .control])
            cmd(m, L("下移", "Move Down"), Int(KMoveLines), 1, down, [.command, .control])
            cmd(m, L("重复一份", "Duplicate"), Int(KDuplicate), 0, "d", [.command, .shift])
            cmd(m, L("删除整行", "Delete Line"), Int(KDeleteLines), 0, "k", [.control, .shift])
            cmd(m, L("与下一行合并", "Join Lines"), Int(KJoin), 0, "j")
            m.addItem(.separator())
            cmd(m, L("在下方插入一行", "Insert Line Below"), Int(KOpenLine), 0, "\r")
            cmd(m, L("在上方插入一行", "Insert Line Above"), Int(KOpenLine), 1, "\r", [.command, .shift])
            m.addItem(.separator())
            cmd(m, L("增加缩进", "Indent"), Int(KIndent), 0, "]")
            cmd(m, L("减少缩进", "Outdent"), Int(KIndent), 1, "[")
        }
        menu(L("格式", "Format")) { m in
            cmd(m, L("加粗", "Bold"), Int(KWrap), 0, "b")
            cmd(m, L("斜体", "Italic"), Int(KWrap), 1, "i")
            cmd(m, L("行内代码", "Inline Code"), Int(KWrap), 2, "e")
            cmd(m, L("删除线", "Strikethrough"), Int(KWrap), 3, "x", [.command, .shift])
            cmd(m, L("高亮", "Highlight"), Int(KWrap), 4, "h", [.command, .shift])
            add(m, L("链接", "Link"), #selector(EditorView.makeLink(_:)), "k", mine: false)
            m.addItem(.separator())
            for k in 1...4 { cmd(m, L("\(["一", "二", "三", "四"][k - 1])级标题", "Heading \(k)"), Int(KPrefix), k, "\(k)") }
            cmd(m, L("正文", "Body"), Int(KPrefix), 0, "0")
            m.addItem(.separator())
            cmd(m, L("引用", "Quote"), Int(KPrefix), 7, "'", [.command])
            cmd(m, L("无序列表", "Bulleted List"), Int(KPrefix), 8, "8", [.command, .shift])
            cmd(m, L("有序列表", "Numbered List"), Int(KPrefix), 9, "7", [.command, .shift])
            add(m, L("任务", "Task"), #selector(EditorView.toggleTask(_:)), "9", [.command, .shift], mine: false)
            cmd(m, L("代码块", "Code Block"), Int(KFence), 0, "c", [.command, .option])
        }
        menu(L("显示", "View")) { m in
            add(m, L("源码（代码文件里是注释）", "Source (Comment in Code)"), #selector(EditorView.toggleSource(_:)), "/", mine: false)
            add(m, L("侧栏", "Sidebar"), #selector(sidebar(_:)), "\\")
            m.addItem(.separator())
            add(m, L("放大文字", "Bigger Text"), #selector(bigger(_:)), "=")
            add(m, L("缩小文字", "Smaller Text"), #selector(smaller(_:)), "-")
            m.addItem(.separator())
            for (i, s) in Skin.allCases.enumerated() { add(m, s.title, #selector(skin(_:)), tag: i) }
            m.addItem(.separator())
            add(m, L("全屏", "Full Screen"), #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control], mine: false)
        }
        menu(L("窗口", "Window")) { m in
            add(m, "InspireAnything", #selector(showDesk(_:)), "1", [.command, .option])
            add(m, L("最小化", "Minimize"), #selector(NSWindow.performMiniaturize(_:)), "m", mine: false)
        }
        menu(L("帮助", "Help")) { m in
            add(m, L("上手短片", "Getting Started Video"), #selector(film(_:)))
            NSApp.helpMenu = m // 系统会在这里放一个搜索框，能直接搜菜单项
        }
        NSApp.mainMenu = main
        let m = NSMenu()
        add(m, L("速记", "Quick Note") + "　" + Hotkey.current.label, #selector(quick(_:)))
        add(m, L("今天的手帐", "Today"), #selector(today(_:)))
        add(m, L("打开主窗口", "Open Window"), #selector(showDesk(_:)))
        m.addItem(.separator())
        add(m, L("设置…", "Settings…"), #selector(settings(_:)))
        add(m, L("退出", "Quit"), #selector(NSApplication.terminate(_:)), mine: false)
        item?.menu = m
    }
}
