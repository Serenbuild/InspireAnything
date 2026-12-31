import AppKit
import UniformTypeIdentifiers

// 键盘、输入法、鼠标与剪贴板
extension EditorView: NSTextInputClient {
    override func keyDown(with event: NSEvent) {
        NSCursor.setHiddenUntilMouseMoves(true)
        interpretKeyEvents([event])
    }
    /// 执行一条引擎命令并刷新。
    @discardableResult func run(_ cmd: Int, _ arg: Int = 0) -> Bool {
        settle()
        let r = text.run(cmd, arg)
        upstream = false
        refresh()
        return r
    }
    /// 未上屏的组合文字先定下来。
    func settle() {
        guard text.composing else { return }
        insp_finish(text.core)
        inputContext?.discardMarkedText()
    }

    // —— 输入法 ——

    private func plain(_ s: Any) -> String {
        ((s as? NSAttributedString)?.string ?? s as? String ?? "").replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }
    func insertText(_ string: Any, replacementRange r: NSRange) {
        let s = plain(string), composing = text.composing
        if composing { text.compose("", NSRange(location: 0, length: 0)) }
        else if r.location != NSNotFound, insp_sel_count(text.core) == 1 { text.select(r.location, NSMaxRange(r)) }
        text.insert(s, typed: !composing && s != "\n")
        upstream = false
        refresh()
    }
    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange r: NSRange) {
        if !text.composing, r.location != NSNotFound, insp_sel_count(text.core) == 1 { text.select(r.location, NSMaxRange(r)) }
        text.compose(plain(string), selectedRange)
        upstream = false
        refresh()
    }
    func unmarkText() { if text.composing { insp_finish(text.core); refresh() } }
    func hasMarkedText() -> Bool { text.composing }
    func markedRange() -> NSRange {
        var r = InspRange()
        return insp_marked(text.core, &r) ? NSRange(location: r.a, length: r.b - r.a) : NSRange(location: NSNotFound, length: 0)
    }
    func selectedRange() -> NSRange { let m = text.main; return NSRange(location: min(m.anchor, m.head), length: abs(m.anchor - m.head)) }
    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
    func attributedSubstring(forProposedRange r: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? {
        guard r.location != NSNotFound, r.location <= text.length else { return nil }
        let e = min(NSMaxRange(r), text.length)
        actualRange?.pointee = NSRange(location: r.location, length: e - r.location)
        return NSAttributedString(string: text.string(r.location, e))
    }
    func firstRect(forCharacterRange r: NSRange, actualRange: NSRangePointer?) -> NSRect {
        let at = r.location == NSNotFound ? text.main.head : min(r.location, text.length)
        actualRange?.pointee = NSRange(location: at, length: 0)
        return window?.convertToScreen(convert(caret(at), to: nil)) ?? .zero
    }
    func characterIndex(for point: NSPoint) -> Int {
        guard let window else { return NSNotFound }
        return offset(at: convert(window.convertPoint(fromScreen: point), from: nil)).at
    }

    // —— 键盘命令 ——

    override func doCommand(by s: Selector) {
        switch s {
        case #selector(insertNewline(_:)): run(Int(KNewline))
        case #selector(insertLineBreak(_:)), #selector(insertNewlineIgnoringFieldEditor(_:)): run(Int(KNewline), 1)
        case #selector(insertTab(_:)): run(Int(KTab))
        case #selector(insertBacktab(_:)): run(Int(KTab), 1)
        case #selector(deleteBackward(_:)), #selector(deleteBackwardByDecomposingPreviousCharacter(_:)): run(Int(KBackspace))
        case #selector(deleteForward(_:)): run(Int(KDelete))
        case #selector(deleteWordBackward(_:)): run(Int(KBackspace), 1)
        case #selector(deleteWordForward(_:)): run(Int(KDelete), 1)
        case #selector(deleteToBeginningOfLine(_:)), #selector(deleteToBeginningOfParagraph(_:)): erase(false)
        case #selector(deleteToEndOfLine(_:)), #selector(deleteToEndOfParagraph(_:)): erase(true)
        case #selector(moveLeft(_:)), #selector(moveBackward(_:)): run(Int(KMove), 0)
        case #selector(moveRight(_:)), #selector(moveForward(_:)): run(Int(KMove), 1)
        case #selector(moveLeftAndModifySelection(_:)), #selector(moveBackwardAndModifySelection(_:)): run(Int(KMove), 4)
        case #selector(moveRightAndModifySelection(_:)), #selector(moveForwardAndModifySelection(_:)): run(Int(KMove), 5)
        case #selector(moveWordLeft(_:)), #selector(moveWordBackward(_:)): run(Int(KMove), 2)
        case #selector(moveWordRight(_:)), #selector(moveWordForward(_:)): run(Int(KMove), 3)
        case #selector(moveWordLeftAndModifySelection(_:)), #selector(moveWordBackwardAndModifySelection(_:)): run(Int(KMove), 6)
        case #selector(moveWordRightAndModifySelection(_:)), #selector(moveWordForwardAndModifySelection(_:)): run(Int(KMove), 7)
        case #selector(moveUp(_:)): vertical(-1, false)
        case #selector(moveDown(_:)): vertical(1, false)
        case #selector(moveUpAndModifySelection(_:)): vertical(-1, true)
        case #selector(moveDownAndModifySelection(_:)): vertical(1, true)
        case #selector(moveToLeftEndOfLine(_:)), #selector(moveToBeginningOfLine(_:)), #selector(moveToBeginningOfParagraph(_:)): edge(false, false)
        case #selector(moveToRightEndOfLine(_:)), #selector(moveToEndOfLine(_:)), #selector(moveToEndOfParagraph(_:)): edge(true, false)
        case #selector(moveToLeftEndOfLineAndModifySelection(_:)), #selector(moveToBeginningOfLineAndModifySelection(_:)),
             #selector(moveToBeginningOfParagraphAndModifySelection(_:)), #selector(moveParagraphBackwardAndModifySelection(_:)): edge(false, true)
        case #selector(moveToRightEndOfLineAndModifySelection(_:)), #selector(moveToEndOfLineAndModifySelection(_:)),
             #selector(moveToEndOfParagraphAndModifySelection(_:)), #selector(moveParagraphForwardAndModifySelection(_:)): edge(true, true)
        case #selector(moveToBeginningOfDocument(_:)), #selector(scrollToBeginningOfDocument(_:)): jump(0, false)
        case #selector(moveToEndOfDocument(_:)), #selector(scrollToEndOfDocument(_:)): jump(text.length, false)
        case #selector(moveToBeginningOfDocumentAndModifySelection(_:)): jump(0, true)
        case #selector(moveToEndOfDocumentAndModifySelection(_:)): jump(text.length, true)
        case #selector(pageUp(_:)), #selector(scrollPageUp(_:)): page(-1, false)
        case #selector(pageDown(_:)), #selector(scrollPageDown(_:)): page(1, false)
        case #selector(pageUpAndModifySelection(_:)): page(-1, true)
        case #selector(pageDownAndModifySelection(_:)): page(1, true)
        case #selector(cancelOperation(_:)): if !run(Int(KSingle)) { nextResponder?.tryToPerform(#selector(cancelOperation(_:)), with: nil) }
        default: break
        }
    }
    /// 某个光标向上或向下一排后的位置。
    func shifted(_ c: InspCursor, _ dir: Int, keep: Bool) -> InspCursor {
        let from = keep || c.anchor == c.head ? c.head : dir < 0 ? min(c.anchor, c.head) : max(c.anchor, c.head)
        var i = text.line(of: from)
        let l = layout(i), s = from - text.range(line: i).a
        guard let f = l.frag(for: s, upstream: upstream) else { return c }
        let x = c.goal >= 0 ? CGFloat(c.goal) : f.x(source: s)
        // 同一行里的下一排（折行，或表格单元格内的折行）
        let peers = l.frags.filter { $0 !== f && (dir > 0 ? $0.top >= f.top + f.height - 0.5 : $0.top + $0.height <= f.top + 0.5) && $0.strip === f.strip }
        var at: Int
        if let g = dir > 0 ? peers.first : peers.last { at = text.range(line: i).a + g.source(at: x); if g.wraps, at >= text.range(line: i).a + g.b { at = max(at - 1, 0) } }
        else {
            i += dir
            while i > 0, i + 1 < text.lines, insp_class(text.core, i) == UInt8(CTableDelim), !source { i += dir }
            if i < 0 { at = 0 } else if i >= text.lines { at = text.length }
            else {
                let r = offset(in: i, x: x, y: dir > 0 ? 0 : layout(i).height - 1)
                at = r.up ? r.at - 1 : r.at
            }
        }
        return InspCursor(anchor: keep ? c.anchor : at, head: at, goal: Float(x))
    }
    private func vertical(_ dir: Int, _ keep: Bool) {
        settle()
        let v = text.cursors.map { shifted($0, dir, keep: keep) }
        text.select(v, main: insp_sel_main(text.core))
        upstream = false
        refresh()
    }
    /// 所在一排的行首或行尾。行首先到正文开头，再按一次到真正的行首。
    private func edgeOf(_ c: InspCursor, _ end: Bool) -> (Int, Bool) {
        let i = text.line(of: c.head), a = text.range(line: i).a, l = layout(i), s = c.head - a
        guard let f = l.frag(for: s, upstream: upstream) else { return (c.head, false) }
        if end { return (a + (f === l.prefix ? l.frags.first?.b ?? f.b : f.b), f.wraps) }
        if s == l.content || f === l.prefix { return (a, false) }
        var to = f.a
        if numbers, f === l.frags.first {
            let lead = text.string(a, a + f.b).prefix { $0 == " " || $0 == "\t" }.count
            to = s == lead ? 0 : lead
        }
        return (a + to, false)
    }
    private func edge(_ end: Bool, _ keep: Bool) {
        settle()
        var up = false
        let v = text.cursors.map { c -> InspCursor in
            let (at, u) = edgeOf(c, end)
            up = up || u
            return InspCursor(anchor: keep ? c.anchor : at, head: at, goal: -1)
        }
        text.select(v, main: insp_sel_main(text.core))
        upstream = up
        refresh()
    }
    private func erase(_ end: Bool) {
        settle()
        let t = text.cursors.map { c -> Int in
            let (at, _) = edgeOf(c, end)
            return at == c.head ? (end ? min(c.head + 1, text.length) : max(c.head - 1, 0)) : at
        }
        insp_erase_to(text.core, t, t.count)
        upstream = false
        refresh()
    }
    private func jump(_ at: Int, _ keep: Bool) {
        settle()
        let m = text.main
        text.select(keep ? m.anchor : at, at)
        upstream = false
        refresh()
    }
    private func page(_ dir: CGFloat, _ keep: Bool) {
        settle()
        guard let clip = enclosingScrollView?.contentView else { return }
        let m = text.main, r = caret(m.head), step = max(40, clip.bounds.height - 60) * dir
        clip.setBoundsOrigin(CGPoint(x: 0, y: max(0, min(clip.bounds.minY + step, frame.height - clip.bounds.height))))
        measure()
        let at = offset(at: CGPoint(x: r.minX, y: r.midY + step)).at
        text.select(keep ? m.anchor : at, at)
        upstream = false
        refresh()
    }
    func addCaret(_ dir: Int) {
        settle()
        let old = text.cursors, edge = dir < 0 ? old.first! : old.last!
        upstream = false
        text.select(old + [shifted(InspCursor(anchor: edge.head, head: edge.head, goal: edge.goal), dir, keep: false)])
        refresh()
    }

    // —— 菜单动作 ——

    @objc func undo(_: Any?) { run(Int(KUndo)) }
    @objc func redo(_: Any?) { run(Int(KRedo)) }
    @objc override func selectAll(_: Any?) { settle(); text.select(0, text.length); upstream = false; refresh(reveal: false) }
    @objc func copy(_: Any?) { settle(); put(text.copy()) }
    @objc func cut(_: Any?) {
        settle()
        let c = text.copy()
        put(c)
        if c.whole { text.run(Int(KDeleteLines)) } else { text.insert("") }
        refresh()
    }
    private static let wholeLine = NSPasteboard.PasteboardType("com.serenbuild.inspire.line")
    private func put(_ c: (text: String, whole: Bool)) {
        guard !c.text.isEmpty else { return }
        let p = NSPasteboard.general
        p.clearContents()
        p.setString(c.text, forType: .string)
        if c.whole { p.setString("1", forType: Self.wholeLine) }
    }
    @objc func paste(_: Any?) { paste(from: .general) }
    func paste(from p: NSPasteboard) {
        guard let s = p.string(forType: .string).map({ plain($0) }), !s.isEmpty else { return NSSound.beep() }
        settle()
        let one = text.cursors.count == 1, m = text.main
        if p.string(forType: Self.wholeLine) != nil, one, m.anchor == m.head {
            // 复制的是整行，就插到当前行上方
            let a = text.range(line: text.line(of: m.head)).a, n = s.utf16.count
            text.replace(a, a, s)
            text.select(m.head + n, m.head + n)
        } else if text.markdown, one, m.anchor != m.head, s.hasPrefix("http"), !s.contains(where: { $0.isWhitespace }),
                  text.line(of: m.anchor) == text.line(of: m.head) {
            let u = Array(s.utf16) // 选中文字时粘贴网址，直接变成链接
            insp_link(text.core, u, u.count)
        } else { text.paste(s) }
        upstream = false
        refresh()
    }
    /// 菜单项把命令编号放在 tag 里：命令 × 100 + 参数。
    @objc func command(_ sender: NSMenuItem) { run(sender.tag / 100, sender.tag % 100) }
    @objc func caretAbove(_: Any?) { addCaret(-1) }
    @objc func caretBelow(_: Any?) { addCaret(1) }
    @objc func makeLink(_: Any?) {
        settle()
        insp_link(text.core, [], 0)
        refresh()
    }
    @objc func toggleTask(_: Any?) {
        settle()
        let i = text.line(of: text.main.head)
        if insp_read(text.core, i).task > 0 { run(Int(KTask), i) } else { run(Int(KPrefix), 10) }
    }
    @objc func toggleSource(_: Any?) { settle(); if text.markdown { source.toggle(); refresh() } else { run(Int(KComment)) } }
    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(undo(_:)): return text.composing || text.run(Int(KCanUndo))
        case #selector(redo(_:)): return text.run(Int(KCanRedo))
        case #selector(paste(_:)): return NSPasteboard.general.availableType(from: [.string]) != nil
        case #selector(toggleSource(_:)): item.state = source ? .on : .off; return true
        case #selector(makeLink(_:)), #selector(toggleTask(_:)): return text.markdown
        case #selector(command(_:)): return text.markdown || item.tag / 100 < Int(KWrap)
        default: return true
        }
    }

    // —— 鼠标 ——

    private func link(at p: CGPoint) -> URL? {
        let i = insp_line_at(text.core, Double(max(0, p.y - inset)))
        let l = layout(i), q = CGPoint(x: p.x - left, y: p.y - y(i))
        guard let f = l.frags.first(where: { q.y >= $0.top && q.y < $0.top + $0.height && q.x >= $0.x && q.x <= $0.x + $0.width }) else { return nil }
        let s = f.source(at: q.x), a = text.range(line: i).a
        guard let k = l.links.first(where: { $0.a <= s && s < $0.b }) else { return nil }
        return resolve(text.string(a + k.ua, a + k.ub))
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        settle()
        let p = convert(event.locationInWindow, from: nil), flags = event.modifierFlags
        let i = insp_line_at(text.core, Double(max(0, p.y - inset)))
        if let box = layout(i).check, box.contains(CGPoint(x: p.x - left, y: p.y - y(i))) {
            text.run(Int(KTask), i)
            return refresh(reveal: false)
        }
        if flags.contains(.command), let url = link(at: p) { onOpen?(url); return }
        let (at, up) = offset(at: p)
        insp_hold(text.core, true) // 拖选期间不展开语法，免得文字在鼠标下移动
        upstream = up
        if flags.contains(.option) {
            drag = .column(p, flags.contains(.command) ? text.cursors : [])
            text.select((flags.contains(.command) ? text.cursors : []) + [InspCursor(anchor: at, head: at, goal: -1)])
        } else if flags.contains(.command) {
            var v = text.cursors
            if v.count > 1, let k = v.firstIndex(where: { $0.anchor == $0.head && $0.head == at }) { v.remove(at: k); text.select(v) }
            else { drag = .add(v, at); text.select(v + [InspCursor(anchor: at, head: at, goal: -1)]) }
        } else if flags.contains(.shift) {
            let a = text.main.anchor
            drag = .unit(1, InspRange(a: a, b: a))
            text.select(a, at)
        } else {
            let r = unit(at, event.clickCount)
            drag = .unit(event.clickCount, r)
            text.select(r.a, r.b)
        }
        refresh(reveal: false)
    }
    private func unit(_ at: Int, _ clicks: Int) -> InspRange {
        if clicks == 2 { return insp_word(text.core, at) }
        if clicks >= 3 { let i = text.line(of: at), r = text.range(line: i); return InspRange(a: r.a, b: i + 1 < text.lines ? r.b + 1 : r.b) }
        return InspRange(a: at, b: at)
    }
    override func mouseDragged(with event: NSEvent) {
        guard let drag else { return }
        _ = autoscroll(with: event)
        let p = convert(event.locationInWindow, from: nil), (at, up) = offset(at: p)
        upstream = up
        switch drag {
        case .unit(let clicks, let r):
            let u = unit(at, clicks)
            if at < r.a { text.select(r.b, u.a) } else { text.select(r.a, max(r.b, u.b)) }
        case .add(let v, let from): text.select(v + [InspCursor(anchor: from, head: at, goal: -1)])
        case .column(let from, let v): text.select(v + box(from, p))
        }
        refresh(reveal: false)
    }
    /// ⌥ 拖动的列选择：经过的每一排各得一个选区。
    func box(_ p: CGPoint, _ q: CGPoint) -> [InspCursor] {
        var out = [InspCursor]()
        let (t, b) = (min(p.y, q.y), max(p.y, q.y))
        var i = insp_line_at(text.core, Double(max(0, t - inset)))
        while i < text.lines, y(i) <= b, out.count < 5000 {
            let l = layout(i), o = y(i), a = text.range(line: i).a
            for f in l.frags where o + f.top <= b && o + f.top + f.height > t {
                out.append(InspCursor(anchor: a + f.source(at: p.x - left), head: a + f.source(at: q.x - left), goal: -1))
            }
            i += 1
        }
        return out.isEmpty ? [text.main] : p.y <= q.y ? out : out.reversed()
    }
    override func mouseUp(with event: NSEvent) {
        guard drag != nil else { return }
        drag = nil
        insp_hold(text.core, false)
        refresh(reveal: false)
    }
    override func resetCursorRects() { addCursorRect(visibleRect, cursor: .iBeam) }
    override func menu(for event: NSEvent) -> NSMenu? {
        let at = offset(at: convert(event.locationInWindow, from: nil)).at, m = text.main
        if m.anchor == m.head || at < min(m.anchor, m.head) || at > max(m.anchor, m.head) {
            let r = insp_word(text.core, at)
            text.select(r.a, r.b)
            refresh(reveal: false)
        }
        let menu = NSMenu()
        menu.addItem(withTitle: L("剪切", "Cut"), action: #selector(cut(_:)), keyEquivalent: "")
        menu.addItem(withTitle: L("拷贝", "Copy"), action: #selector(copy(_:)), keyEquivalent: "")
        menu.addItem(withTitle: L("粘贴", "Paste"), action: #selector(paste(_:)), keyEquivalent: "")
        if text.markdown {
            menu.addItem(.separator())
            for (k, t) in [L("加粗", "Bold"), L("斜体", "Italic"), L("行内代码", "Inline Code"), L("删除线", "Strikethrough"), L("高亮", "Highlight")].enumerated() {
                menu.addItem(withTitle: t, action: #selector(command(_:)), keyEquivalent: "").tag = Int(KWrap) * 100 + k
            }
        }
        menu.items.forEach { $0.target = self }
        return menu
    }

    // —— 旁白 ——

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .textArea }
    override func accessibilityLabel() -> String? { L("正文", "Document text") }
    override func accessibilityValue() -> Any? { text.length < 200_000 ? text.string : text.string(0, 200_000) }
    override func accessibilityNumberOfCharacters() -> Int { text.length }
    override func accessibilitySelectedTextRange() -> NSRange { selectedRange() }
    override func setAccessibilitySelectedTextRange(_ r: NSRange) { settle(); text.select(r.location, NSMaxRange(r)); refresh() }
    override func accessibilitySelectedText() -> String? { let r = selectedRange(); return text.string(r.location, NSMaxRange(r)) }
    override func accessibilityString(for r: NSRange) -> String? { text.string(r.location, NSMaxRange(r)) }
    override func accessibilityLine(for index: Int) -> Int { text.line(of: index) }
    override func accessibilityRange(forLine line: Int) -> NSRange { let r = text.range(line: line); return NSRange(location: r.a, length: r.b - r.a) }
    override func accessibilityFrame(for r: NSRange) -> NSRect { firstRect(forCharacterRange: r, actualRange: nil) }
}
