import AppKit

/// 文内查找替换条。
final class FindBar: Plate, NSTextFieldDelegate {
    unowned var desk: Desk!
    let query = Field({ L("查找", "Find") }), swap = Field({ L("替换为", "Replace with") })
    private(set) var replacing = false
    private var cased = false, whole = false
    private var note = "" { didSet { needsDisplay = true } }
    private var buttons = [NSView](), second = [NSView]()
    private var a: IconButton!, w: IconButton!
    var height: CGFloat { replacing ? 84 : 46 }

    override init(frame: NSRect) {
        super.init(frame: frame)
        query.delegate = self
        swap.delegate = self
        a = IconButton("textformat", L("区分大小写", "Match Case")) { [unowned self] in self.cased.toggle(); self.a.on = self.cased; self.search(jump: true) }
        w = IconButton("text.word.spacing", L("全字匹配", "Whole Word")) { [unowned self] in self.whole.toggle(); self.w.on = self.whole; self.search(jump: true) }
        buttons = [a, w, IconButton("chevron.up", L("上一处", "Previous")) { [unowned self] in self.step(back: true) },
                   IconButton("chevron.down", L("下一处", "Next")) { [unowned self] in self.step(back: false) },
                   IconButton("xmark", L("关闭", "Close")) { [unowned self] in self.close() }]
        second = [TextButton({ L("替换", "Replace") }) { [unowned self] in self.replaceOne() }, TextButton({ L("全部替换", "Replace All") }) { [unowned self] in self.replaceAll() }]
        ([query, swap] + buttons + second).forEach(addSubview)
    }
    required init?(coder: NSCoder) { nil }
    private var box: CGRect { CGRect(x: 20, y: 6, width: max(120, min(420, bounds.width - 20 - 190)), height: 32) }
    override func layout() {
        super.layout()
        query.frame = CGRect(x: box.minX + 34, y: box.minY + 8, width: box.width - 110, height: 18)
        swap.frame = query.frame.offsetBy(dx: 0, dy: 38)
        var x = box.maxX + 8
        for b in buttons { b.frame.origin = CGPoint(x: x, y: 8); x += 32 }
        x = box.maxX + 8
        for b in second { b.frame.origin = CGPoint(x: x, y: 46); x += b.frame.width + 8 }
        (second + [swap]).forEach { $0.isHidden = !replacing }
    }
    override func draw(_: NSRect) {
        let ink = Theme.ink
        for (i, r) in [box, box.offsetBy(dx: 0, dy: 38)].enumerated() where i == 0 || replacing {
            Draw.box(r.insetBy(dx: 0.5, dy: 0.5), ink.side, 9)
            Draw.box(r.insetBy(dx: 0.5, dy: 0.5), ink.rule, 9, stroke: 1)
            Draw.symbol(i == 0 ? "magnifyingglass" : "arrow.2.squarepath", CGRect(x: r.minX + 8, y: r.minY, width: 20, height: r.height), ink.quiet, 12)
        }
        Draw.text(note, box.maxX - 12, box.midY, 11.5, ink.quiet, width: 80, right: true)
    }
    func open(replace: Bool) {
        let t = desk.editor.text, r = desk.editor.selectedRange()
        if r.length > 0, r.length < 200 { let s = t.string(r.location, NSMaxRange(r)); if !s.contains("\n") { query.stringValue = s } }
        isHidden = false
        replacing = replace
        needsLayout = true
        window?.makeFirstResponder(query)
        query.currentEditor()?.selectAll(nil)
        search(jump: false)
    }
    func close() {
        guard !isHidden else { return }
        isHidden = true
        desk.editor.text.find("", cased: false, word: false)
        desk.editor.needsDisplay = true
        desk.arrange()
        desk.focus()
    }
    func search(jump: Bool) {
        let t = desk.editor.text
        let n = t.find(query.stringValue, cased: cased, word: whole)
        note = query.stringValue.isEmpty ? "" : n == 0 ? L("没有", "None") : "\(n)"
        if jump, n > 0 { go(from: min(t.main.anchor, t.main.head), back: false) }
        desk.editor.needsDisplay = true
    }
    private func go(from: Int, back: Bool) {
        var r = InspRange()
        let t = desk.editor.text, k = insp_match_from(t.core, from, back, &r)
        guard k >= 0 else { return NSSound.beep() }
        note = "\(k + 1)/\(t.find(query.stringValue, cased: cased, word: whole))"
        desk.editor.center(r.a, r.b)
    }
    func step(back: Bool) {
        if isHidden { return open(replace: false) }
        let m = desk.editor.text.main
        go(from: back ? min(m.anchor, m.head) : max(m.anchor, m.head), back: back)
    }
    private var onMatch: Bool {
        let t = desk.editor.text, m = t.main, a = min(m.anchor, m.head), b = max(m.anchor, m.head)
        return a < b && t.matches(a, b).contains { $0.a == a && $0.b == b }
    }
    func replaceOne() {
        if onMatch { desk.editor.text.insert(swap.stringValue); desk.editor.refresh(); search(jump: false) }
        go(from: max(desk.editor.text.main.anchor, desk.editor.text.main.head), back: false)
    }
    func replaceAll() {
        let u = Array(swap.stringValue.utf16), n = insp_replace_all(desk.editor.text.core, u, u.count)
        desk.editor.refresh()
        search(jump: false)
        note = L("已替换 \(n)", "\(n) replaced")
    }
    func controlTextDidChange(_ n: Notification) { if n.object as? Field === query { search(jump: true) } }
    func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
        switch s {
        case #selector(NSResponder.insertNewline(_:)):
            if c === swap { replaceOne() } else { step(back: NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false) }
        case #selector(NSResponder.cancelOperation(_:)): close()
        default: return false
        }
        return true
    }
}

/// 快速打开与全文搜索，共用一个面板。
final class Palette: Plate, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    struct Item { let path: String, title: String, detail: String, line: Int?, col: Int, len: Int, at: Int }
    unowned let desk: Desk
    private let field = Field({ "" }, size: 16), table = NSTableView(), scroll = NSScrollView()
    private var tabs: Segment!
    private(set) var items = [Item]()
    private var files = [(path: String, dir: Bool, modified: Double)]()
    private var flag: UnsafeMutablePointer<Int32>?
    private var serial = 0
    private var done = true
    private let root = Prefs.library
    var full: Bool { didSet { tabs.index = full ? 1 : 0; hint(); search() } }

    init(_ desk: Desk, full: Bool) {
        self.desk = desk
        self.full = full
        super.init(frame: .zero)
        onClick = { [unowned self] in self.desk.closePalette() } // 点空白处关闭
        tabs = Segment({ [L("文件名", "Names"), L("全文", "Contents")] }, full ? 1 : 0) { [unowned self] i in self.full = i == 1; self.focus() }
        field.delegate = self
        hint()
        table.addTableColumn(NSTableColumn(identifier: .init("item")))
        table.headerView = nil
        table.backgroundColor = .clear
        table.rowHeight = 44
        table.intercellSpacing = .zero
        table.style = .plain
        table.focusRingType = .none
        table.refusesFirstResponder = true
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(choose)
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        [field, tabs, scroll].forEach(addSubview)
        files = Library.list(root).filter { !$0.dir }.sorted { $0.modified > $1.modified }
        search()
    }
    required init?(coder: NSCoder) { nil }
    deinit { stop() }
    private func hint() {
        field.hint = { [unowned self] in self.full ? L("搜索全部文稿的内容", "Search inside every note") : L("输入文件名", "Type a file name") }
        NotificationCenter.default.post(name: Language.changed, object: field) // 只为刷新占位文字
    }
    func focus() { window?.makeFirstResponder(field); field.currentEditor()?.selectAll(nil) }
    private var card: CGRect {
        let w = min(620, bounds.width - 40), h = min(CGFloat(64 + max(1, min(items.count, 8)) * 44 + 12), bounds.height - 120)
        return CGRect(x: (bounds.width - w) / 2, y: 84, width: w, height: h)
    }
    override func layout() {
        super.layout()
        let c = card
        tabs.frame.origin = CGPoint(x: c.maxX - tabs.frame.width - 14, y: c.minY + 15)
        field.frame = CGRect(x: c.minX + 46, y: c.minY + 18, width: tabs.frame.minX - c.minX - 58, height: 22)
        scroll.frame = CGRect(x: c.minX + 8, y: c.minY + 60, width: c.width - 16, height: c.height - 68)
        table.tableColumns[0].width = scroll.frame.width
    }
    override func draw(_: NSRect) {
        let ink = Theme.ink, c = card
        Draw.box(bounds, ink.bg.withAlphaComponent(0.55))
        NSGraphicsContext.saveGraphicsState()
        let s = NSShadow()
        s.shadowColor = NSColor.black.withAlphaComponent(0.18)
        s.shadowBlurRadius = 30
        s.shadowOffset = CGSize(width: 0, height: -10)
        s.set()
        Draw.box(c, ink.side, 14)
        NSGraphicsContext.restoreGraphicsState()
        Draw.box(c.insetBy(dx: 0.5, dy: 0.5), ink.rule, 14, stroke: 1)
        Draw.symbol("magnifyingglass", CGRect(x: c.minX + 14, y: c.minY + 14, width: 26, height: 30), ink.quiet, 15)
        Draw.box(CGRect(x: c.minX + 1, y: c.minY + 57, width: c.width - 2, height: 1), ink.rule)
        if items.isEmpty {
            let t = !done ? L("正在搜索", "Searching") : full && field.stringValue.isEmpty ? L("输入要找的内容", "Type something to look for") : L("没有找到", "Nothing found")
            Draw.text(t, c.minX + 20, c.minY + 82, 13, ink.quiet)
        }
    }
    override func mouseUp(with e: NSEvent) { if !card.contains(convert(e.locationInWindow, from: nil)) { desk.closePalette() } }

    private func stop() { if let f = flag { insp_cancel(f) }; flag = nil }
    private func show(_ v: [Item]) {
        items = v
        done = true
        table.reloadData()
        if !v.isEmpty { table.selectRowIndexes([0], byExtendingSelection: false); table.scrollRowToVisible(0) }
        needsLayout = true
        needsDisplay = true
    }
    func search() {
        stop()
        serial += 1
        let q = field.stringValue.trimmingCharacters(in: .whitespaces)
        if !full {
            let u = Array(q.utf8)
            let v = files.lazy.map { f -> (Int32, String) in
                let p = Array(Self.bare(f.path).utf8)
                return (insp_fuzzy(u, u.count, p, p.count), f.path)
            }.filter { $0.0 > 0 }
            // 分数相同时保持最近修改在前
            let sorted = q.isEmpty ? Array(v.prefix(50)) : Array(v.enumerated().sorted { $0.element.0 != $1.element.0 ? $0.element.0 > $1.element.0 : $0.offset < $1.offset }.prefix(50).map(\.element))
            return show(sorted.map { Item(path: $0.1, title: ((Self.bare($0.1)) as NSString).lastPathComponent, detail: ($0.1 as NSString).deletingLastPathComponent, line: nil, col: 0, len: 0, at: 0) })
        }
        guard !q.isEmpty else { return show([]) }
        let id = serial, f = UnsafeMutablePointer<Int32>.allocate(capacity: 1), dir = Array(root.path.utf8), u = Array(q.utf8)
        f.initialize(to: 0)
        flag = f
        done = false
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            final class Sink { var v = [Item]() }
            let sink = Sink()
            insp_search(dir, dir.count, u, u.count, 300, f, Unmanaged.passUnretained(sink).toOpaque()) { ctx, h in
                let h = h!.pointee
                func s(_ p: UnsafePointer<UInt8>?, _ n: Int) -> String { String(decoding: UnsafeBufferPointer(start: p, count: n), as: UTF8.self) }
                let path = s(h.path, h.path_len)
                Unmanaged<Sink>.fromOpaque(ctx!).takeUnretainedValue().v.append(Item(path: path, title: s(h.preview, h.preview_len), detail: Palette.bare(path), line: h.line, col: h.col, len: h.len, at: h.at))
            }
            DispatchQueue.main.async {
                if let self, self.serial == id { self.flag = nil; self.show(sink.v) }
                f.deallocate()
            }
        }
    }
    private static func bare(_ p: String) -> String { p.hasSuffix(".md") ? String(p.dropLast(3)) : p }
    @objc func choose() {
        let r = table.clickedRow >= 0 ? table.clickedRow : table.selectedRow
        guard items.indices.contains(r) else { return }
        let i = items[r]
        desk.closePalette()
        desk.open(root.appendingPathComponent(i.path), line: i.line, col: i.col, len: i.len)
    }
    func controlTextDidChange(_: Notification) { search() }
    func control(_: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
        func move(_ d: Int) {
            guard !items.isEmpty else { return }
            let r = max(0, min(items.count - 1, table.selectedRow + d))
            table.selectRowIndexes([r], byExtendingSelection: false)
            table.scrollRowToVisible(r)
        }
        switch s {
        case #selector(NSResponder.moveDown(_:)): move(1)
        case #selector(NSResponder.moveUp(_:)): move(-1)
        case #selector(NSResponder.insertNewline(_:)): choose()
        case #selector(NSResponder.insertTab(_:)): full.toggle()
        case #selector(NSResponder.cancelOperation(_:)): desk.closePalette()
        default: return false
        }
        return true
    }
    func numberOfRows(in _: NSTableView) -> Int { items.count }
    func tableView(_: NSTableView, rowViewForRow _: Int) -> NSTableRowView? { Sidebar.Pill() }
    func tableView(_: NSTableView, viewFor _: NSTableColumn?, row: Int) -> NSView? { let l = Line(); l.item = items[row]; l.setAccessibilityLabel(items[row].title + " " + items[row].detail); return l }
    final class Line: NSView {
        var item: Item!
        override var isFlipped: Bool { true }
        override func isAccessibilityElement() -> Bool { true }
        override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
        override func draw(_: NSRect) {
            let ink = Theme.ink, w = bounds.width - 28
            guard item.line != nil else {
                Draw.text(item.title, 14, item.detail.isEmpty ? bounds.midY : 15, 13.5, ink.text, .medium, width: w)
                return Draw.text(item.detail, 14, 32, 11.5, ink.quiet, width: w)
            }
            let s = NSMutableAttributedString(string: item.title, attributes: [.font: Draw.font(13), .foregroundColor: ink.text])
            let r = NSRange(location: item.at, length: item.len)
            if NSMaxRange(r) <= s.length { s.addAttributes([.foregroundColor: ink.accent, .font: Draw.font(13, .semibold)], range: r) }
            let p = NSMutableParagraphStyle()
            p.lineBreakMode = .byTruncatingTail
            s.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: s.length))
            s.draw(with: CGRect(x: 14, y: 6, width: w, height: 18), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            Draw.text(item.detail, 14, 32, 11, ink.quiet, width: w)
        }
    }
}
