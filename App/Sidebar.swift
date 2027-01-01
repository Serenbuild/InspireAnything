import AppKit

/// 侧栏：字标、常用入口、目录树、皮肤。
final class Sidebar: Plate, NSOutlineViewDataSource, NSOutlineViewDelegate, NSTextFieldDelegate, NSMenuDelegate {
    unowned let desk: Desk
    private let tree = Tree(), scroll = NSScrollView()
    private(set) var nodes = [Library.Node]()
    private var list = [(path: String, dir: Bool, modified: Double)]()
    private var rows = [RowButton]()
    private var section: IconButton!, gear: IconButton!
    private var swatches = [Swatch]()
    private var editing: Library.Node?
    private var quiet = false

    init(_ desk: Desk) {
        self.desk = desk
        super.init(frame: .zero)
        rows = [
            RowButton("square.and.pencil", { L("新文稿", "New Note") }, "⌘N") { [unowned desk] in desk.newNote() },
            RowButton("calendar", { L("今天的手帐", "Today") }, "⌘T") { [unowned desk] in desk.openToday() },
            RowButton("magnifyingglass", { L("查找文稿", "Find Notes") }, "⌘P") { [unowned desk] in desk.palette(full: false) },
        ]
        rows.forEach(addSubview)
        section = IconButton("folder.badge.plus", L("新建文件夹", "New Folder")) { [unowned self] in self.newFolder() }
        gear = IconButton("gearshape", L("设置", "Settings")) { App.shared.settings(nil) }
        addSubview(section); addSubview(gear)
        swatches = Skin.allCases.map { s in Swatch(s) }
        swatches.forEach(addSubview)
        let col = NSTableColumn(identifier: .init("name"))
        tree.addTableColumn(col)
        tree.outlineTableColumn = col
        tree.headerView = nil
        tree.backgroundColor = .clear
        tree.rowHeight = 30
        tree.indentationPerLevel = 14
        tree.intercellSpacing = CGSize(width: 0, height: 1)
        tree.style = .plain
        tree.columnAutoresizingStyle = .noColumnAutoresizing
        tree.selectionHighlightStyle = .regular
        tree.focusRingType = .none
        tree.dataSource = self
        tree.delegate = self
        tree.registerForDraggedTypes([.fileURL])
        tree.setDraggingSourceOperationMask([.move, .copy], forLocal: false)
        tree.target = self
        tree.action = #selector(clicked)
        tree.setAccessibilityLabel(L("文稿目录", "Notes"))
        let menu = NSMenu()
        menu.delegate = self
        tree.menu = menu
        scroll.documentView = tree
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        addSubview(scroll)
    }
    required init?(coder: NSCoder) { nil }
    override var mouseDownCanMoveWindow: Bool { true }
    override func layout() {
        super.layout()
        let w = bounds.width
        for (i, r) in rows.enumerated() { r.frame = CGRect(x: 12, y: 92 + CGFloat(i) * 34, width: w - 24, height: 32) }
        section.frame.origin = CGPoint(x: w - 44, y: 207)
        scroll.frame = CGRect(x: 8, y: 238, width: w - 16, height: max(0, bounds.height - 238 - 50))
        tree.tableColumns[0].width = scroll.frame.width - 24
        for (i, s) in swatches.enumerated() { s.frame = CGRect(x: 18 + CGFloat(i) * 24, y: bounds.height - 34, width: 20, height: 20) }
        gear.frame.origin = CGPoint(x: w - 44, y: bounds.height - 38)
    }
    override func draw(_ dirtyRect: NSRect) {
        let ink = Theme.ink
        Draw.box(bounds, ink.side)
        Draw.box(CGRect(x: bounds.maxX - 1, y: 0, width: 1, height: bounds.height), ink.rule)
        // 字标：前半正文色，后半强调色
        let logo = CGRect(x: 20, y: 50, width: 26, height: 26)
        Draw.box(logo, ink.accent, 7.5)
        Mark.draw(logo.insetBy(dx: 1.75, dy: 1.75), ink.onAccent, ink.onAccent, flipped: true, weight: 1.15)
        Draw.text("Inspire", 55, 63, 16.5, ink.text, .bold)
        Draw.text("Anything", 55 + Draw.width("Inspire", 16.5, .bold), 63, 16.5, ink.accent, .bold)
        Draw.text(L("文稿", "NOTES"), 20, 221, 11, ink.quiet, .semibold)
        Draw.box(CGRect(x: 16, y: bounds.height - 48, width: bounds.width - 32, height: 1), ink.rule)
        if nodes.isEmpty { Draw.text(L("还没有文稿，按 ⌘N 新建", "No notes yet. Press ⌘N."), 20, 260, 12, ink.quiet) }
    }
    override func themed() { super.themed(); tree.reloadData(); mark() }

    // —— 数据 ——

    /// 后台重新扫描，内容没变就不刷新，免得打断展开和滚动。
    func rescan(then: (() -> Void)? = nil) {
        let root = Prefs.library
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let l = Library.list(root).sorted { $0.path < $1.path }
            DispatchQueue.main.async {
                guard let self else { return }
                let same = l.count == self.list.count && zip(l, self.list).allSatisfy { $0.path == $1.path && $0.dir == $1.dir }
                self.list = l
                if !same || self.nodes.first.map({ !$0.url.path.hasPrefix(root.path) }) ?? true, self.editing == nil { self.fill(root) }
                then?()
            }
        }
    }
    private func fill(_ root: URL) {
        var open = Set(Prefs.store.stringArray(forKey: "openFolders") ?? Library.journals)
        nodes = Library.tree(root, list)
        quiet = true
        tree.reloadData()
        func expand(_ ns: [Library.Node]) {
            for n in ns where n.dir && open.contains(relative(n.url)) { tree.expandItem(n); expand(n.children) }
        }
        expand(nodes)
        quiet = false
        open.removeAll()
        needsDisplay = true
        mark()
    }
    func relative(_ url: URL) -> String { String(url.path.dropFirst(Prefs.library.path.count + 1)) }
    /// 标出当前文稿。
    func mark() {
        guard let path = desk.current?.url.path else { tree.deselectAll(nil); rows[1].on = false; return }
        rows[1].on = path == Library.today().path
        func find(_ ns: [Library.Node]) -> Library.Node? {
            for n in ns {
                if n.url.path == path { return n }
                if n.dir, path.hasPrefix(n.url.path + "/"), let hit = find(n.children) { if !tree.isItemExpanded(n) { tree.expandItem(n) }; return hit }
            }
            return nil
        }
        quiet = true
        if let n = find(nodes) {
            let r = tree.row(forItem: n)
            if r >= 0 { tree.selectRowIndexes([r], byExtendingSelection: false); if tree.window != nil { tree.scrollRowToVisible(r) } }
        } else { tree.deselectAll(nil) }
        quiet = false
        for r in 0..<tree.numberOfRows { tree.rowView(atRow: r, makeIfNecessary: false)?.needsDisplay = true; tree.view(atColumn: 0, row: r, makeIfNecessary: false)?.needsDisplay = true }
    }
    /// 新建文稿放在哪个文件夹：选中的文件夹，或当前文稿所在处；手帐文件夹除外。
    var target: URL {
        let root = Prefs.library
        guard let n = tree.item(atRow: tree.selectedRow) as? Library.Node else { return root }
        let d = n.dir ? n.url : n.url.deletingLastPathComponent()
        return Library.journals.contains(relative(d)) ? root : d
    }

    func outlineView(_: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int { (item as? Library.Node)?.children.count ?? nodes.count }
    func outlineView(_: NSOutlineView, child i: Int, ofItem item: Any?) -> Any { (item as? Library.Node)?.children[i] ?? nodes[i] }
    func outlineView(_: NSOutlineView, isItemExpandable item: Any) -> Bool { (item as! Library.Node).dir }
    func outlineView(_: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? { Pill() }
    func outlineView(_: NSOutlineView, viewFor _: NSTableColumn?, item: Any) -> NSView? {
        let n = item as! Library.Node
        let c = tree.makeView(withIdentifier: .init("cell"), owner: nil) as? Cell ?? Cell()
        c.identifier = .init("cell")
        c.node = n
        c.toolTip = n.url.lastPathComponent
        c.setAccessibilityLabel(n.name)
        c.needsDisplay = true
        return c
    }
    func outlineViewItemDidExpand(_ note: Notification) { remember() }
    func outlineViewItemDidCollapse(_ note: Notification) { remember() }
    private func remember() {
        guard !quiet else { return }
        Prefs.store.set((0..<tree.numberOfRows).compactMap { tree.item(atRow: $0) as? Library.Node }.filter { $0.dir && tree.isItemExpanded($0) }.map { relative($0.url) }, forKey: "openFolders")
    }
    @objc private func clicked() {
        guard let n = tree.item(atRow: tree.clickedRow) as? Library.Node else { return }
        if n.dir { tree.isItemExpanded(n) ? tree.animator().collapseItem(n) : tree.animator().expandItem(n) } else { desk.open(n.url) }
    }
    func outlineViewSelectionDidChange(_: Notification) {
        guard !quiet, NSApp.currentEvent?.type == .keyDown, let n = tree.item(atRow: tree.selectedRow) as? Library.Node, !n.dir else { return }
        desk.open(n.url, focus: false)
    }

    // —— 拖放 ——

    func outlineView(_: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? { (item as! Library.Node).url as NSURL }
    func outlineView(_ v: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        let n = item as? Library.Node
        if let n, !n.dir { v.setDropItem(v.parent(forItem: n), dropChildIndex: NSOutlineViewDropOnItemIndex) } else { v.setDropItem(item, dropChildIndex: NSOutlineViewDropOnItemIndex) }
        return info.draggingSource as? NSOutlineView === tree ? .move : .copy
    }
    func outlineView(_: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex: Int) -> Bool {
        let dir = (item as? Library.Node)?.url ?? Prefs.library
        guard let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] else { return false }
        let inside = info.draggingSource as? NSOutlineView === tree
        for u in urls {
            desk.attempt {
                if inside { self.desk.relocated(u, try Library.move(u, into: dir)) }
                else { try FileManager.default.copyItem(at: u, to: Library.free(dir, u.deletingPathExtension().lastPathComponent, u.pathExtension)) } // 从外面拖进来的只复制，原件不动
            }
        }
        rescan()
        return true
    }

    // —— 菜单与改名 ——

    private var clickedNode: Library.Node? { tree.item(atRow: tree.clickedRow >= 0 ? tree.clickedRow : tree.selectedRow) as? Library.Node }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ t: String, _ f: Selector) { menu.addItem(withTitle: t, action: f, keyEquivalent: "").target = self }
        if clickedNode != nil {
            add(L("重命名", "Rename"), #selector(rename))
            add(L("在访达中显示", "Show in Finder"), #selector(show))
            menu.addItem(.separator())
            add(L("移到废纸篓", "Move to Trash"), #selector(trash))
        } else {
            add(L("新文稿", "New Note"), #selector(add(_:)))
            add(L("新建文件夹", "New Folder"), #selector(newFolder))
        }
    }
    @objc private func add(_: Any?) { desk.newNote() }
    @objc private func show() { if let n = clickedNode { NSWorkspace.shared.activateFileViewerSelecting([n.url]) } }
    @objc private func trash() { if let n = clickedNode { desk.trash(n.url) } }
    @objc func newFolder() {
        desk.attempt {
            let u = Library.free(Prefs.library, L("新建文件夹", "New Folder"), "")
            try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
            self.rescan { self.begin(u) }
        }
    }
    @objc private func rename() { if let n = clickedNode { begin(n.url) } }
    /// 就地改名。
    func begin(_ url: URL) {
        for r in 0..<tree.numberOfRows {
            guard let n = tree.item(atRow: r) as? Library.Node, n.url.path == url.path,
                  let c = tree.view(atColumn: 0, row: r, makeIfNecessary: true) as? Cell else { continue }
            tree.scrollRowToVisible(r)
            editing = n
            let f = Field({ "" })
            f.stringValue = n.name
            f.delegate = self
            f.frame = CGRect(x: 24, y: 6, width: c.bounds.width - 30, height: 18)
            c.renaming = true
            c.addSubview(f)
            window?.makeFirstResponder(f)
            return
        }
    }
    func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
        guard s == #selector(NSResponder.cancelOperation(_:)) else { return false }
        (c as? NSTextField)?.stringValue = editing?.name ?? ""
        window?.makeFirstResponder(nil)
        return true
    }
    func controlTextDidEndEditing(_ note: Notification) {
        guard let f = note.object as? Field, let n = editing else { return }
        editing = nil
        (f.superview as? Cell)?.renaming = false
        f.removeFromSuperview()
        let name = f.stringValue.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty, name != n.name { desk.attempt { self.desk.relocated(n.url, try Library.rename(n.url, name)) } }
        list = [] // 强制刷新一次
        rescan()
        desk.focus()
    }

    final class Tree: NSOutlineView {
        override func frameOfOutlineCell(atRow row: Int) -> NSRect { .zero } // 折叠箭头由单元格自己画
        override func keyDown(with e: NSEvent) {
            if e.keyCode == 36, let c = delegate as? Sidebar { c.rename() } else { super.keyDown(with: e) }
        }
        override var mouseDownCanMoveWindow: Bool { false }
    }
    final class Pill: NSTableRowView {
        /// 行可能比可见区域宽，按看得见的宽度画，圆角才完整。
        private var pill: CGRect { CGRect(x: 2, y: 0, width: min(bounds.width, enclosingScrollView?.contentSize.width ?? bounds.width) - 4, height: bounds.height) }
        override func drawSelection(in _: NSRect) { Draw.box(pill, Theme.ink.soft, 8) }
        override func drawDraggingDestinationFeedback(in _: NSRect) { Draw.box(pill.insetBy(dx: 0, dy: 1), Theme.ink.accent, 8, stroke: 1.5) }
        override var isEmphasized: Bool { get { false } set {} }
        override var isSelected: Bool { didSet { needsDisplay = true; subviews.forEach { $0.needsDisplay = true } } }
    }
    final class Cell: NSView {
        var node: Library.Node!
        var renaming = false { didSet { needsDisplay = true } }
        override var isFlipped: Bool { true }
        override func draw(_: NSRect) {
            let ink = Theme.ink, row = superview as? NSTableRowView, on = row?.isSelected ?? false
            let tree = row?.superview as? NSOutlineView
            if node.dir {
                let open = tree?.isItemExpanded(node) ?? false
                Draw.symbol(open ? "chevron.down" : "chevron.right", CGRect(x: 4, y: 0, width: 16, height: bounds.height), ink.quiet, 9, .semibold)
            } else {
                Draw.symbol(Document.markdown(node.url) ? "doc.text" : "chevron.left.forwardslash.chevron.right", CGRect(x: 3, y: 0, width: 18, height: bounds.height), on ? ink.accent : ink.quiet.withAlphaComponent(0.75), Document.markdown(node.url) ? 11.5 : 9)
            }
            if !renaming { Draw.text(node.name, 26, bounds.midY, 13, on ? ink.accent : ink.text, node.dir || on ? .medium : .regular, width: bounds.width - 32) }
        }
        override func isAccessibilityElement() -> Bool { true }
        override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    }
    final class Swatch: Plate {
        required init?(coder: NSCoder) { nil }
        let skin: Skin
        init(_ skin: Skin) {
            self.skin = skin
            super.init(frame: .zero)
            onClick = { Theme.skin = skin }
            tip = skin.title
            toolTip = skin.title
            setAccessibilityLabel(skin.title)
        }
        override func themed() { super.themed(); tip = skin.title }
        override func draw(_: NSRect) {
            let on = Theme.skin == skin, r = bounds.insetBy(dx: 3, dy: 3)
            let c = skin == .monochrome ? rgb(0x2b2b30) : skin.ink.accent
            Draw.box(r, c, r.width / 2)
            if skin == .monochrome { Draw.box(r.insetBy(dx: 0.5, dy: 0.5), rgb(0x8a8a94), r.width / 2, stroke: 1) }
            if on || hover { Draw.box(bounds.insetBy(dx: 1, dy: 1), (on ? Theme.ink.accent : Theme.ink.rule), bounds.width / 2, stroke: 1.3) }
        }
    }
}
