import AppKit

/// 自检。只编进测试版，用独立偏好设置和临时目录，不碰用户的文稿。
enum SelfTest {
    static var failures = 0
    static func check(_ ok: Bool, _ what: @autoclosure () -> String, line: Int = #line) {
        if !ok { failures += 1; print("✗ [\(line)] \(what())") }
    }
    static func same<T: Equatable>(_ a: T, _ b: T, _ what: String, line: Int = #line) { check(a == b, "\(what)：得到 \(a)，应为 \(b)", line: line) }
    static var out = URL(fileURLWithPath: "build/shots")

    /// 离屏窗口，不显示、不抢焦点。
    static func stage(_ s: String, _ size: CGSize = CGSize(width: 900, height: 900), markdown: Bool = true, lang: UInt8 = 0) -> (NSWindow, EditorView) {
        let w = NSWindow(contentRect: CGRect(origin: CGPoint(x: -9000, y: -9000), size: size), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        let (scroll, v) = EditorView.make()
        scroll.frame = CGRect(origin: .zero, size: size)
        Theme.style(w)
        w.contentView!.addSubview(scroll)
        v.forceCaret = true
        v.show(Text(Data(s.utf8), markdown: markdown, lang: lang)!, folder: out)
        w.makeFirstResponder(v)
        return (w, v)
    }
    static func shot(_ w: NSWindow, _ name: String) {
        guard let v = w.contentView else { return }
        v.layoutSubtreeIfNeeded()
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(v.bounds.width * 2), pixelsHigh: Int(v.bounds.height * 2), bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = v.bounds.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        Theme.ink.bg.setFill()
        v.bounds.fill()
        NSGraphicsContext.restoreGraphicsState()
        v.cacheDisplay(in: v.bounds, to: rep)
        try! FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try! rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name + ".png"))
    }
    static func key(_ v: EditorView, _ s: Selector) { v.doCommand(by: s) }
    static func type(_ v: EditorView, _ s: String) { for c in s { v.insertText(String(c), replacementRange: NSRange(location: NSNotFound, length: 0)) } }
    static let none = NSRange(location: NSNotFound, length: 0)

    static let sample = """
    # 写给安静的下午

    灵感来的时候，**不该先等软件打开**。按下快捷键，写完，*它自己会归档*。这里还有 `inline code`、~~划掉的念头~~、==标记的重点==，以及一个[链接](https://example.com)。

    ## 清单与层级

    - 随时唤起，写完即走
      - 二级条目，看看缩进
        - 三级条目
    - 第二条，这一条写得长一些，好看看折行以后文字有没有对齐到上一排的开头，而不是缩回到圆点下面去
    1. 有序的第一步
    2. 有序的第二步
    - [x] 已经完成的事
    - [ ] 还没做的事

    > 引用一段话：**轻**不是少，是没有多余。
    > 第二行引用

    ```swift
    // 高亮由自研词法器完成
    struct Note: Codable {
        let title = "灵感", count = 42
        func save() -> Bool { true }
    }
    ```

    | 功能 | 状态 | 耗时 |
    |:-----|:----:|-----:|
    | 即时渲染 | **完成** | 0.03 ms |
    | 多光标 | `⇧⌘L` | 12 |

    ---

    ### 三级标题
    最后一段 English mixed 中文 with emoji 👨‍👩‍👧 and numbers 123.
    """

    static func editor() {
        let (w, v) = stage(sample)
        let end = v.text.length
        v.text.select(end, end)
        v.refresh(reveal: false)
        shot(w, "1-即时渲染")

        // 光标与点击换算：每个位置画出来的光标，点回去应回到同一处或等价处
        var off = 0
        for at in 0...end where at == end || !(0xdc00..<0xe000).contains(v.text.string(at, at + 1).utf16.first ?? 0) {
            v.text.select(at, at)
            v.measure()
            let r = v.caret(at), back = v.offset(at: CGPoint(x: r.midX + 0.01, y: r.midY)).at
            let again = v.caret(back)
            if abs(again.minX - r.minX) > 1.5 || abs(again.minY - r.minY) > 1.5 { off += 1; if off < 6 { print("  位置 \(at) → \(back)", r, again, v.text.string(max(0, at - 6), at).debugDescription) } }
        }
        same(off, 0, "光标与点击互逆的失败数")

        // ⇧⌘L
        let (w2, m) = stage("苹果\n香蕉很长\n\n- 橙子\n**加粗**结尾")
        m.selectAll(nil)
        m.run(Int(KSplitLines))
        same(m.text.cursors.count, 5, "拆成多行的光标数")
        key(m, #selector(NSResponder.moveRight(_:)))
        for (s, r) in [("sh", 2), ("shu", 3), ("shu'g", 5)] { m.setMarkedText(s, selectedRange: NSRange(location: r, length: 0), replacementRange: none) }
        same(m.text.string, "苹果shu'g\n香蕉很长shu'g\nshu'g\n- 橙子shu'g\n**加粗**结尾shu'g", "组合文字出现在每个光标")
        check(m.hasMarkedText() && m.markedRange().length == 5, "组合范围")
        shot(w2, "2-多光标输入法")
        m.insertText("水果", replacementRange: none)
        same(m.text.string, "苹果水果\n香蕉很长水果\n水果\n- 橙子水果\n**加粗**结尾水果", "多光标同时上屏")
        check(!m.hasMarkedText(), "上屏后不再组合")
        type(m, "，好")
        same(m.text.string, "苹果水果，好\n香蕉很长水果，好\n水果，好\n- 橙子水果，好\n**加粗**结尾水果，好", "继续输入")
        m.undo(nil); m.undo(nil); m.undo(nil)
        same(m.text.string, "苹果\n香蕉很长\n\n- 橙子\n**加粗**结尾", "撤销还原")
        m.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: none)
        m.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: none)
        check(!m.hasMarkedText() && !m.text.string.contains("ni"), "取消组合不留残余")

        // 上下移动保持横向位置
        let (_, u) = stage("很长很长很长的一行\n短\n又是很长很长的一行")
        u.text.select(6, 6)
        key(u, #selector(NSResponder.moveDown(_:)))
        same(u.text.main.head, 11, "下移到短行行尾")
        key(u, #selector(NSResponder.moveDown(_:)))
        same(u.text.main.head, 18, "再下移回到原来的横向位置")
        u.caretAbove(nil); u.caretAbove(nil)
        same(u.text.cursors.count, 3, "向上加光标")

        // 折行里的行首行尾
        let (_, f) = stage(String(repeating: "一二三四五六七八九十", count: 12))
        f.text.select(3, 3)
        key(f, #selector(NSResponder.moveToRightEndOfLine(_:)))
        let e = f.text.main.head
        check(e > 20 && e < 120 && f.caret(e, upstream: f.upstream).minY < f.caret(e).minY, "⌘→ 停在这一排末尾")
        key(f, #selector(NSResponder.moveDown(_:)))
        check(f.text.main.head > e, "从排尾下移")

        // 中文按词移动、单词边界
        let (_, c) = stage("今天天气真好 hello_world test")
        key(c, #selector(NSResponder.moveWordRight(_:)))
        same(c.text.main.head, 2, "按词移动用系统中文分词")
        let word = insp_word(c.text.core, 10)
        same(c.text.string(word.a, word.b), "hello_world", "下划线算一个词")
        key(c, #selector(NSResponder.deleteWordForward(_:)))
        same(c.text.string, "今天真好 hello_world test", "删除后一个词")
        let (_, g) = stage("a👨‍👩‍👧b")
        g.text.select(g.text.length - 1, g.text.length - 1)
        key(g, #selector(NSResponder.deleteBackward(_:)))
        same(g.text.string, "ab", "组合表情一次删除")

        // 剪贴板（用私有剪贴板，不动用户的）
        let pb = NSPasteboard(name: .init("inspire-test"))
        pb.clearContents(); pb.setString("https://a.b", forType: .string)
        let (_, p) = stage("看这里吧")
        p.text.select(1, 3)
        p.paste(from: pb)
        same(p.text.string, "看[这里](https://a.b)吧", "选中文字粘贴网址")
        pb.clearContents(); pb.setString("甲\r\n乙\r\n丙", forType: .string)
        let (_, q) = stage("1\n2\n3")
        q.selectAll(nil); q.run(Int(KSplitLines)); key(q, #selector(NSResponder.moveRight(_:)))
        q.paste(from: pb)
        same(q.text.string, "1甲\n2乙\n3丙", "多行分别粘到多个光标")
        pb.releaseGlobally()

        // 任务勾选、列选择
        let (w3, t) = stage("- [ ] 一\n- [ ] 二\n\nabcdef\nabcdef\nabcdef")
        t.text.select(t.text.length, t.text.length)
        let box = t.layout(0).check!
        let o = CGPoint(x: t.left + box.midX, y: t.y(0) + box.midY)
        t.mouseDown(with: mouse(t, o))
        same(t.text.string(0, 7), "- [x] 一", "点击勾选")
        let a = t.caret(t.text.range(line: 3).a + 1), b = t.caret(t.text.range(line: 5).a + 4)
        t.text.select(t.box(CGPoint(x: a.minX, y: a.midY), CGPoint(x: b.minX, y: b.midY)))
        same(t.text.cursors.map { abs($0.head - $0.anchor) }, [3, 3, 3], "列选择")
        t.refresh()
        shot(w3, "3-列选择")

        // 代码文件
        let code = (0..<60).map { "func f\($0)(x: Int) -> String { // 注释 \($0)\n    return \"\\(x)\" + \"行\"\n}" }.joined(separator: "\n")
        let (w4, d) = stage(code, markdown: false, lang: Text.lang("swift"))
        d.text.select(4, 4)
        d.run(Int(KNextSame)); d.run(Int(KNextSame))
        shot(w4, "4-代码文件")

        // 各皮肤
        for s in Skin.allCases {
            Theme.skin = s
            let (w5, k) = stage(sample, CGSize(width: 900, height: 980))
            k.text.select(30, 30)
            k.refresh()
            shot(w5, "5-皮肤-\(s.rawValue)")
        }
        Theme.skin = .rose
        scrolling()
    }
    static func mouse(_ v: NSView, _ p: CGPoint, _ kind: NSEvent.EventType = .leftMouseDown, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.mouseEvent(with: kind, location: v.convert(p, to: nil), modifierFlags: flags, timestamp: 0, windowNumber: v.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    /// 滚动时画面不跳：来回滚动后，同一行的屏幕位置应符合滚动距离。
    static func scrolling() {
        let (w, v) = stage((0..<400).map { "## 第 \($0) 节\n\n" + String(repeating: "正文很长需要折行。", count: $0 % 9 * 6 + 1) + "\n\n- 条目\n\n" }.joined())
        let clip = v.enclosingScrollView!.contentView
        var worst: CGFloat = 0
        func step(_ d: CGFloat) {
            let line = insp_line_at(v.text.core, Double(max(0, clip.bounds.midY - v.inset))), before = v.y(line) - clip.bounds.minY
            clip.setBoundsOrigin(CGPoint(x: 0, y: clip.bounds.minY + d))
            v.measure()
            worst = max(worst, abs(v.y(line) - clip.bounds.minY - (before - d)))
        }
        for _ in 0..<120 { step(170) }
        for _ in 0..<60 { step(-170) }
        // 直接跳到末尾再往回滚，上方全是估算高度
        v.text.select(v.text.length, v.text.length); v.refresh()
        for _ in 0..<120 { step(-170) }
        check(worst < 1, "滚动跳动 \(worst)")
        shot(w, "6-滚动")
    }
    static func spin(_ s: Double = 0.3) { RunLoop.main.run(until: Date(timeIntervalSinceNow: s)) }

    /// 文稿读写：编码、换行、冲突、权限。
    static func files(_ tmp: URL) {
        let fm = FileManager.default, root = Prefs.library
        try! fm.createDirectory(at: root, withIntermediateDirectories: true)
        func file(_ n: String, _ d: Data) -> URL { let u = root.appendingPathComponent(n); try! d.write(to: u); return u }
        func add(_ doc: Document, _ s: String) { let n = doc.text.length; doc.text.replace(n, n, s) }
        // 各种编码与换行：改一处，其余字节原样
        let cases: [(String, Data, Data)] = [
            ("crlf.md", Data("甲\r\n乙\r\n".utf8), Data("甲\r\n乙\r\n丙\r\n".utf8)),
            ("mixed.md", Data("a\r\nb\nc\n".utf8), Data("a\r\nb\nc\n丙\n".utf8)),
            ("bom.md", Data([0xef, 0xbb, 0xbf]) + Data("甲\n".utf8), Data([0xef, 0xbb, 0xbf]) + Data("甲\n丙\n".utf8)),
            ("gbk.txt", "中文内容\n".data(using: Document.gb)!, "中文内容\n丙\n".data(using: Document.gb)!),
            ("u16.txt", Data([0xff, 0xfe]) + "甲\n".data(using: .utf16LittleEndian)!, Data([0xff, 0xfe]) + "甲\n丙\n".data(using: .utf16LittleEndian)!),
            ("empty.md", Data(), Data("丙\n".utf8)),
        ]
        for (n, before, after) in cases {
            let u = file(n, before), d = try! Document(u)
            same(try! d.save(), .clean, "\(n) 没改动不写盘")
            add(d, "丙\n")
            same(try! d.save(), .saved, "\(n) 保存")
            same(try! Data(contentsOf: u), after, "\(n) 字节一致")
        }
        check((try? Document(file("x.md", Data([0, 1, 2, 0, 255])))) == nil, "二进制文件应拒绝打开")
        // 保留权限和扩展属性，符号链接写到真身
        let p = file("perm.md", Data("x".utf8))
        try! fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: p.path)
        setxattr(p.path, "com.test.tag", "红", 3, 0, 0)
        let link = root.appendingPathComponent("link.md")
        try! fm.createSymbolicLink(at: link, withDestinationURL: p)
        let d = try! Document(link)
        add(d, "y")
        _ = try! d.save()
        same(try! String(contentsOf: p, encoding: .utf8), "xy", "经符号链接保存到真身")
        same((try! fm.attributesOfItem(atPath: p.path)[.posixPermissions] as! NSNumber).intValue, 0o600, "权限保留")
        check(getxattr(p.path, "com.test.tag", nil, 0, 0, 0) == 3, "扩展属性保留")
        check((try? fm.destinationOfSymbolicLink(atPath: link.path)) != nil, "符号链接仍是链接")
        // 冲突：别处改过就不覆盖
        let c = file("conflict.md", Data("原文".utf8)), mine = try! Document(c)
        add(mine, "我的")
        try! Data("别人的修改".utf8).write(to: c)
        same(try! mine.save(), .conflict, "发现冲突")
        same(try! String(contentsOf: c, encoding: .utf8), "别人的修改", "冲突时不覆盖")
        let copy = try! mine.saveCopy()
        same(try! String(contentsOf: copy, encoding: .utf8), "原文我的", "我的副本")
        // 只是修改时间变了，不算冲突
        let t = file("touch.md", Data("原文".utf8)), td = try! Document(t)
        add(td, "新")
        try! fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: t.path)
        same(try! td.save(), .saved, "内容没变就不算冲突")
        // 只读文件夹：报错且原文件完好
        let ro = root.appendingPathComponent("只读", isDirectory: true)
        try! fm.createDirectory(at: ro, withIntermediateDirectories: true)
        let r = ro.appendingPathComponent("a.md")
        try! Data("原文".utf8).write(to: r)
        let rd = try! Document(r)
        try! fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: ro.path)
        add(rd, "新")
        check((try? rd.save()) == nil && rd.dirty, "写不进去应报错并保持未保存状态")
        try! fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: ro.path)
        same(try! String(contentsOf: r, encoding: .utf8), "原文", "保存失败时原文件完好")
        same(try! rd.save(), .saved, "恢复权限后可以保存")
        // 改名与重名
        let a = file("a.md", Data("a".utf8)); _ = file("b.md", Data("b".utf8))
        check((try? Library.rename(a, "b")) == nil, "重名时不覆盖")
        same(try! Library.rename(a, "v1.2 计划/草稿").lastPathComponent, "v1.2 计划／草稿.md", "改名保留扩展名并处理斜线")
        same(Library.free(root, "b", "md").lastPathComponent, "b 2.md", "自动避开重名")
        // 手帐
        let day = Date(timeIntervalSince1970: 1_798_700_000)
        let j = try! Library.ensureToday(day), jd = try! Document(j)
        Library.append("第一条", to: jd, day)
        Library.append("- 第二条\n", to: jd, day)
        let body = jd.text.string
        check(body.hasPrefix("# ") && body.components(separatedBy: "### ").count == 3 && body.hasSuffix("\n\n- 第二条\n") && !body.contains("\n\n\n"), "手帐格式 \(body.debugDescription)")
        try! fm.removeItem(at: root)
    }

    /// 主窗口、查找、速记、设置。
    static func shell(_ tmp: URL) {
        let fm = FileManager.default, root = Prefs.library
        func put(_ p: String, _ s: String) { try! Document.write(Data(s.utf8), to: root.appendingPathComponent(p)) }
        put("写给安静的下午.md", sample); put("读书/长安的荔枝.md", "# 长安的荔枝\n\n里面有灵感。\n"); put("读书/夜航西飞.md", "飞行与灵感\n")
        put("项目/速记窗交互.md", "# 交互\n"); put("项目/parser.swift", "let a = 1\n"); put("旅行清单.md", "- [ ] 相机\n"); put("手帐/2026-12-29.md", "# 旧\n"); put("手帐/2026-12-30.md", "# 旧\n")
        let d = Desk(visible: false)
        App.shared.adopt(d)
        d.window.setContentSize(CGSize(width: 1080, height: 720))
        d.editor.forceCaret = true
        spin()
        shot(d.window, "10-空白")
        let u = root.appendingPathComponent("写给安静的下午.md")
        d.open(u)
        same(d.editor.text.string, sample, "打开文稿")
        d.editor.text.select(12, 12); d.editor.refresh()
        spin()
        shot(d.window, "11-主窗口")
        // 自动保存
        type(d.editor, "很")
        spin(1.2)
        check(try! String(contentsOf: u, encoding: .utf8).contains("很"), "自动保存")
        // 切换文稿后撤销记录还在
        d.open(root.appendingPathComponent("旅行清单.md")); d.open(u)
        d.editor.undo(nil)
        same(d.editor.text.string, sample, "切回来还能撤销")
        // 外部改动：没有未保存内容时自动更新
        d.store()
        try! Data("外部新内容".utf8).write(to: u)
        d.outside()
        same(d.editor.text.string, "外部新内容", "外部改动自动载入")
        // 冲突：两份都留
        var asked = 0
        answer = { _ in asked += 1; return 0 }
        type(d.editor, "我")
        try! Data("又被改了".utf8).write(to: u)
        check(!d.store(), "冲突时不算保存成功")
        same(asked, 1, "冲突询问一次")
        same(d.editor.text.string, "又被改了", "载入磁盘版本")
        let copies = try! fm.contentsOfDirectory(atPath: root.path).filter { $0.contains("副本") }
        same(copies.count, 1, "留下我的副本")
        same(try! String(contentsOf: root.appendingPathComponent(copies.first ?? "?"), encoding: .utf8), "外部新内容我", "副本内容完整")
        answer = nil
        // 改名后继续写到新位置
        let moved = try! Library.rename(u, "改过名")
        d.relocated(u, moved)
        type(d.editor, "续"); d.store()
        check(try! String(contentsOf: moved, encoding: .utf8).contains("续") && !fm.fileExists(atPath: u.path), "改名后写到新文件")
        // 查找替换
        put("查找.md", "灵感一，灵感二\n灵感三\n")
        d.open(root.appendingPathComponent("查找.md"))
        d.showFind(replace: true)
        d.find.query.stringValue = "灵感"; d.find.search(jump: true)
        d.find.swap.stringValue = "想法"
        shot(d.window, "12-查找替换")
        d.find.replaceOne()
        same(d.editor.text.string, "想法一，灵感二\n灵感三\n", "替换一处")
        d.find.replaceAll()
        same(d.editor.text.string, "想法一，想法二\n想法三\n", "全部替换")
        d.editor.undo(nil)
        same(d.editor.text.string, "想法一，灵感二\n灵感三\n", "全部替换一次撤销")
        d.find.close(); d.store()
        // 快速打开与全文搜索
        func results() -> Palette { d.window.contentView!.subviews.compactMap { $0 as? Palette }.first! }
        d.palette(full: false)
        shot(d.window, "13-快速打开")
        check(results().items.count >= 7, "快速打开列出文稿")
        results().full = true
        let f = results().subviews.compactMap { $0 as? Field }.first!
        f.stringValue = "灵感"; results().search()
        spin(0.4)
        shot(d.window, "14-全文搜索")
        same(Set(results().items.map(\.detail)), ["读书/长安的荔枝", "读书/夜航西飞", "查找"], "全文搜索")
        results().choose()
        let hit = d.editor.selectedRange()
        same(d.editor.text.string(hit.location, NSMaxRange(hit)), "灵感", "跳到命中处并选中")
        // 速记
        let c = App.shared.capture
        c.editor.forceCaret = true
        type(c.editor, "路上想到的："); c.editor.run(Int(KNewline)); type(c.editor, "- **轻**一点"); 
        c.keep()
        same(try! String(contentsOf: Capture.draft, encoding: .utf8), "路上想到的：\n- **轻**一点", "草稿落盘")
        shot(c.panel, "15-速记")
        c.commit()
        let today = Library.today()
        check(try! String(contentsOf: today, encoding: .utf8).hasSuffix("路上想到的：\n- **轻**一点\n"), "收进手帐")
        check(c.editor.text.length == 0 && !fm.fileExists(atPath: Capture.draft.path), "收好后清空草稿")
        d.openToday()
        d.editor.text.select(0, 0); type(d.editor, "头")
        type(c.editor, "第二条"); c.commit()
        let s = try! String(contentsOf: today, encoding: .utf8)
        check(s.hasPrefix("头") && s.hasSuffix("第二条\n") && d.editor.text.string == s, "手帐开着时也接在后面")
        same(d.editor.text.main.head, 1, "光标不受影响")
        // 手帐文件夹写不进去：内容留在窗里
        try! fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: today.deletingLastPathComponent().path)
        d.open(moved)
        type(c.editor, "不能丢"); c.commit()
        same(c.editor.text.string, "不能丢", "写入失败时内容还在")
        try! fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: today.deletingLastPathComponent().path)
        spin()
        for s in Skin.allCases {
            Theme.skin = s
            shot(d.window, "16-主窗口-\(s.rawValue)")
        }
        Theme.skin = .rose
        let set = Settings()
        shot(set.window, "17-设置")
        Language.forced = false
        NotificationCenter.default.post(name: Language.changed, object: nil)
        shot(d.window, "18-英文"); shot(set.window, "19-设置英文"); shot(c.panel, "20-速记英文")
        Language.forced = true
        NotificationCenter.default.post(name: Language.changed, object: nil)
        player()
        check(Library.list(root).contains { $0.path.hasSuffix(today.lastPathComponent) }, "手帐出现在目录里")
        App.shared.adopt(nil)
        // 主窗口关掉后要整个释放，常驻时才轻
        weak var gone: Desk?, view: EditorView?
        autoreleasepool {
            let e = Desk(visible: false)
            gone = e; view = e.editor
            e.open(moved)
            type(e.editor, "x")
            e.showFind(replace: true); e.find.close()
            e.palette(full: true); e.closePalette()
            spin(1)
        }
        autoreleasepool { spin() }
        check(gone == nil, "关掉主窗口后应当释放")
        check(view == nil, "编辑器应当释放")
    }
    static func speed() {
        func ms(_ n: Int, _ f: () -> Void) -> Double { let t = CFAbsoluteTimeGetCurrent(); for _ in 0..<n { f() }; return (CFAbsoluteTimeGetCurrent() - t) * 1000 / Double(n) }
        let unit = sample + "\n\n", big = String(repeating: unit, count: 10_485_760 / unit.utf8.count)
        var pair: (NSWindow, EditorView)!
        let open = ms(1) { pair = stage(big); shot(pair.0, "7-大文件") }
        let v = pair.1, mid = v.text.length / 2
        v.center(mid, mid)
        check(v.visibleRect.height > 100, "可见区域 \(v.visibleRect)")
        let typing = ms(100) { v.insertText("字", replacementRange: none); let c = pair.0.contentView!; c.cacheDisplay(in: c.bounds, to: c.bitmapImageRepForCachingDisplay(in: c.bounds)!) }
        print(String(format: "10 MB 文档：打开到首屏 %.0f ms；中部逐字输入（含重排与重绘）平均 %.2f ms", open, typing))
        check(typing < 8, "输入耗时超标 \(typing)")
    }
    /// 上手短片：能播、能跳、看得到画面，窗口关掉后释放。
    static func player() {
        let url = URL(fileURLWithPath: "App/Guide.mp4")
        Film.quiet = true
        weak var gone: Film?
        autoreleasepool {
            var closed = false
            let g = Guide(Film(url)) { closed = true }!
            gone = g.film
            g.window.setFrameOrigin(CGPoint(x: -9000, y: -9000))
            g.film.seek(to: 42)
            for _ in 0..<40 where (g.film.shown ?? 0) < 41.9 { spin(0.1); g.film.seek(to: 42) }
            check(abs((g.film.shown ?? 0) - 42) < 0.1, "短片能跳到指定时刻，得到 \(g.film.shown ?? -1)")
            check(abs(g.film.length - 86) < 0.2, "短片时长 \(g.film.length)")
            check(!g.film.playing, "跳转不会自己播放")
            shot(g.window, "21-上手短片")
            g.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            check(closed, "关窗会通知应用")
            g.window.contentView = nil
        }
        autoreleasepool { spin(0.5) }
        check(gone == nil, "关掉短片窗口后应当释放")
        check(Film(nil) == nil, "没有片子就不开窗口")
    }

    static func main() -> Never {
        setvbuf(stdout, nil, _IONBF, 0)
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Language.forced = true
        if let i = CommandLine.arguments.firstIndex(of: "--shots"), i + 1 < CommandLine.arguments.count { out = URL(fileURLWithPath: CommandLine.arguments[i + 1]) }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("inspire-selftest-\(getpid())").resolvingSymlinksInPath()
        Prefs.library = tmp.appendingPathComponent("文稿库", isDirectory: true)
        Capture.draft = tmp.appendingPathComponent("draft.md")
        editor()
        files(tmp)
        shell(tmp)
        speed()
        try? FileManager.default.removeItem(at: tmp)
        print(failures == 0 ? "SELF-TEST COMPLETE" : "SELF-TEST FAILED \(failures)")
        exit(failures == 0 ? 0 : 1)
    }
}
