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
    static func main() -> Never {
        setvbuf(stdout, nil, _IONBF, 0)
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Language.forced = true
        if let i = CommandLine.arguments.firstIndex(of: "--shots"), i + 1 < CommandLine.arguments.count { out = URL(fileURLWithPath: CommandLine.arguments[i + 1]) }
        editor()
        speed()
        print(failures == 0 ? "SELF-TEST COMPLETE" : "SELF-TEST FAILED \(failures)")
        exit(failures == 0 ? 0 : 1)
    }
}
