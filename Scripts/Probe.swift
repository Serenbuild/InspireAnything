import AppKit

/// 只在 -D PROBE 时编译：在真正启动的应用里走一遍菜单快捷键、窗口开合和速记，并量内存。
/// 结果写到 build/probe.log。文稿和草稿都放在参数指定的临时目录。
enum Probe {
    static var out = "", bad = 0
    static let trace = ProcessInfo.processInfo.environment["PROBE_TRACE"] != nil
    static func say(_ s: String) { out += s + "\n" }
    static func check(_ ok: Bool, _ s: String) { say((ok ? "✓ " : "✗ ") + s); if !ok { bad += 1 } }
    static func same(_ a: String, _ b: String, _ s: String) { check(a == b, a == b ? s : s + "：得到 " + a.debugDescription) }
    static var footprint: Double {
        var i = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
        return Double(i.phys_footprint) / 1_048_576
    }
    static func mb(_ s: String) { say("内存 " + s + String(format: "：%.1f MB", footprint)) }
    static func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
    static let codes: [String: UInt16] = ["a": 0, "s": 1, "d": 2, "f": 3, "z": 6, "b": 11, "w": 13, "t": 17, "1": 18, "=": 24, "-": 27, "p": 35, "l": 37, "\\": 42, ",": 43, "/": 44, "n": 45]
    /// 各类内存明细，写进日志方便看是谁占的。
    /// 停在这里，让 probe.sh 从外面用 footprint / heap 看明细（应用不能对自己跑这些工具）。
    static func detail() async {
        guard trace else { return }
        try? "\(getpid())".write(toFile: "build/probe.hold", atomically: true, encoding: .utf8)
        for _ in 0..<100 where FileManager.default.fileExists(atPath: "build/probe.hold") { await wait(0.1) }
    }
    @MainActor static func key(_ c: String, _ m: NSEvent.ModifierFlags = .command, code: UInt16 = 0) async {
        guard NSApp.keyWindow != nil else { say("前台被切走，这一轮作废，请在不操作电脑时重跑"); bad += 1; finish(); await wait(5); return }
        // 由 CGEvent 生成，字符按当前键盘布局换算，和真实按键一致
        let g = CGEvent(keyboardEventSource: nil, virtualKey: codes[c] ?? code, keyDown: true)!
        g.flags = CGEventFlags(rawValue: UInt64(m.rawValue))
        let e = NSEvent(cgEvent: g)!
        if trace { say("  · \(c.debugDescription) 字符=\(e.charactersIgnoringModifiers ?? "") 激活=\(NSApp.isActive) 前台=\(NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid()) 键窗=\(NSApp.keyWindow.map { String(describing: Swift.type(of: $0)) } ?? "无") 响应者=\(NSApp.keyWindow?.firstResponder.map { String(describing: Swift.type(of: $0)) } ?? "无")") }
        if !m.isDisjoint(with: [.command, .control]) { NSApp.sendEvent(e) } else { NSApp.keyWindow?.sendEvent(e) }
        await wait(0.12)
    }
    @MainActor static func shot(_ w: NSWindow, _ name: String) {
        guard ProcessInfo.processInfo.environment["PROBE_LIGHT"] == nil, ProcessInfo.processInfo.environment["PROBE_NOSHOT"] == nil, let v = w.contentView?.superview, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: r)
        try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "build/shots/probe-\(name).png"))
    }
    @MainActor static func run() async {
        Capture.draft = Prefs.library.deletingLastPathComponent().appendingPathComponent("draft.md")
        FileManager.default.changeCurrentDirectoryPath(ProcessInfo.processInfo.environment["PROBE_DIR"] ?? ".")
        let app = App.shared, light = ProcessInfo.processInfo.environment["PROBE_LIGHT"] != nil
        await wait(2); mb("刚启动，只有菜单栏")
        let c = app.capture, active = NSApp.isActive, front = NSWorkspace.shared.frontmostApplication?.localizedName ?? "无"
        c.toggle(); await wait(0.6)
        check(c.visible && c.panel.isKeyWindow, "速记窗可以直接打字")
        // 浮动面板成为键窗时 NSApp.isActive 也会是真，要看系统记录的前台应用
        check(!active && NSWorkspace.shared.frontmostApplication?.localizedName == front && front != "Probe", "唤起速记不抢前台（仍是原来的应用）")
        c.hide(); await wait(1); mb("只用过速记"); await detail()
        if light {
            for k in [1, 5] {
                for _ in 0..<k { app.showDesk(nil); await wait(0.8); if k == 1 { mb("打开主窗口") }; app.desk?.window.performClose(nil); await wait(0.5) }
                await wait(2.5); mb(k == 1 ? "关掉主窗口后" : "再开合 5 次后"); await detail()
            }
            // 上手短片：真的播起来，关掉后内存要回落
            Film.quiet = true
            app.film(nil); await wait(4)
            let g = NSApp.keyWindow?.delegate as? Guide
            check(g != nil && g!.film.playing && (g!.film.shown ?? 0) > 2.5, "短片在播，画面走到 \(g?.film.shown ?? -1) 秒")
            mb("短片播放中"); g?.window.performClose(nil)
            await wait(3); mb("关掉短片后"); await wait(12); mb("再过 12 秒"); await detail()
            check(app.desk == nil && NSApp.activationPolicy() == .accessory, "关掉短片后只留菜单栏")
            return finish()
        }
        app.showDesk(nil); await wait(1.5)
        guard let d = app.desk else { say("没有主窗口"); return finish() }
        let t = { [unowned d] in d.editor.text.string }, none = NSRange(location: NSNotFound, length: 0)
        func put(_ s: String) { d.editor.insertText(s, replacementRange: none) }
        mb("打开主窗口、欢迎文稿")
        check(d.window.isKeyWindow && d.window.firstResponder === d.editor, "启动后直接可以打字")
        shot(d.window, "1-首次启动")
        if ProcessInfo.processInfo.environment["PROBE_TAIL"] == nil { // 编辑部分；只想复查窗口开合时可跳过
        await key("n"); check(d.current?.url.lastPathComponent == "无标题.md" || d.current?.url.lastPathComponent == "Untitled.md", "⌘N 新文稿")
        put("aa\nbb\ncc")
        await key("a"); await key("l", [.command, .shift]); await key("\u{F703}", [.function, .numericPad], code: 124); put("!")
        same(t(), "aa!\nbb!\ncc!", "⌘A ⇧⌘L → 光标到各行行末")
        await key("z"); same(t(), "aa\nbb\ncc", "⌘Z")
        await key("z", [.command, .shift]); same(t(), "aa!\nbb!\ncc!", "⇧⌘Z")
        d.editor.text.select(4, 4); d.editor.refresh()
        await key("\u{F701}", [.control, .shift, .function, .numericPad], code: 125); check(d.editor.text.cursors.count == 2, "⌃⇧↓ 加光标")
        d.editor.text.select(0, 0); d.editor.refresh()
        await key("\u{F701}", [.control, .command, .function, .numericPad], code: 125); same(t(), "bb!\naa!\ncc!", "⌃⌘↓ 移动行")
        await key("d", [.command, .shift]); same(t(), "bb!\naa!\naa!\ncc!", "⇧⌘D 重复行")
        d.editor.text.select(4, 6); await key("d"); check(d.editor.text.cursors.count == 2, "⌘D 选下一处")
        await key("b"); same(t(), "bb!\n**aa**!\n**aa**!\ncc!", "⌘B 同时加粗两处")
        await key("1"); check(t().contains("# **aa**!"), "⌘1 标题")
        await key("/"); check(d.editor.source, "⌘/ 源码"); await key("/"); check(!d.editor.source, "⌘/ 返回")
        await key("f"); check(!d.find.isHidden && d.window.firstResponder is NSTextView, "⌘F")
        await key("\u{1b}", [], code: 53); check(d.find.isHidden && d.window.firstResponder === d.editor, "esc 关闭查找")
        func palette() -> Palette? { d.window.contentView?.subviews.compactMap { $0 as? Palette }.first }
        await key("p"); check(palette()?.full == false, "⌘P"); await key("\u{1b}", [], code: 53); check(palette() == nil, "esc 关闭面板")
        await key("f", [.command, .shift]); check(palette()?.full == true, "⇧⌘F"); await key("\u{1b}", [], code: 53)
        await key("\\"); await wait(0.4); check(d.folded, "⌘\\ 收起侧栏"); shot(d.window, "2-收起侧栏"); await key("\\"); await wait(0.4)
        let size = Prefs.size; await key("="); check(Prefs.size == size + 1, "⌘= 放大"); await key("-"); check(Prefs.size == size, "⌘- 缩小")
        await key("s"); check((try? String(contentsOf: d.current!.url, encoding: .utf8)) == t(), "⌘S 已写盘")
        }
        await key("t"); check(d.current?.url.path == Library.today().path, "⌘T 今天的手帐")
        await key(","); await wait(0.4); check(NSApp.keyWindow != nil && NSApp.keyWindow !== d.window, "⌘, 设置")
        if let w = NSApp.keyWindow { shot(w, "3-设置") }
        await key("w"); await wait(0.3)
        d.window.makeKeyAndOrderFront(nil); await wait(0.2)
        await key("w"); await wait(1)
        check(app.desk == nil && NSApp.activationPolicy() == .accessory, "⌘W 关窗后只留菜单栏")
        await wait(2); mb("关掉主窗口后"); await detail()
        c.toggle(); await wait(0.5)
        c.editor.insertText("探针写的一条", replacementRange: none)
        shot(c.panel, "4-速记")
        await key("\u{1b}", [], code: 53); check(!c.visible && c.editor.text.string == "探针写的一条", "esc 收起并保留内容")
        c.toggle(); await wait(0.3)
        await key("\r", .command, code: 36); await wait(0.3)
        check(!c.visible && ((try? String(contentsOf: Library.today(), encoding: .utf8)) ?? "").hasSuffix("探针写的一条\n"), "⌘↩ 收进手帐")
        await wait(3); mb("只留菜单栏，用过主窗口和速记"); await detail()
        for _ in 0..<5 { app.showDesk(nil); await wait(0.5); app.desk?.window.performClose(nil); await wait(0.5) }
        await wait(3); mb("主窗口再开合 5 次后"); await detail()
        finish()
    }
    static func finish() {
        say(bad == 0 ? "PROBE COMPLETE" : "PROBE FAILED \(bad)")
        try? out.write(toFile: "build/probe.log", atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }
}
