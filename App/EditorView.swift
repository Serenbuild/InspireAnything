import AppKit
import ImageIO

/// 自绘编辑器。只排看得见的行，光标是独立的小视图，闪烁时不重画文字。
final class EditorView: NSView {
    private(set) var text = Text()
    var folder: URL? // 相对图片路径的起点
    private(set) var look = Look(size: Prefs.size, face: Prefs.face, ink: Theme.ink)
    var margin: CGFloat = 64
    var inset: CGFloat = 36
    var tail: CGFloat? // 文末留白；nil 表示半屏
    var fixedSize: CGFloat?
    var placeholder = ""
    var source = false { didSet { insp_source(text.core, source); reload() } }
    var onEdit: (() -> Void)?
    var onSelect: (() -> Void)?
    var onOpen: ((URL) -> Void)?

    private var cache = [UInt32: LineLayout]()
    private var rev: UInt64 = 0
    var upstream = false // 光标停在折行的上一排末尾
    private var carets = [NSView]()
    private var blink: Timer?
    private var lit = true
    private var busy = false
    var drag: Drag?
    enum Drag { case unit(Int, InspRange), column(CGPoint, [InspCursor]), add([InspCursor], Int) }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    /// 建好滚动视图并返回两者。
    static func make() -> (NSScrollView, EditorView) {
        let scroll = NSScrollView(), view = EditorView(frame: .zero)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.contentView.postsBoundsChangedNotifications = true
        scroll.documentView = view
        view.wantsLayer = true
        let nc = NotificationCenter.default
        nc.addObserver(view, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        nc.addObserver(view, selector: #selector(resized), name: NSView.frameDidChangeNotification, object: scroll)
        for n in [Theme.changed, Prefs.changed, Language.changed] { nc.addObserver(view, selector: #selector(restyle), name: n, object: nil) }
        scroll.postsFrameChangedNotifications = true
        return (scroll, view)
    }
    deinit { blink?.invalidate() }

    func show(_ t: Text, folder: URL?) {
        if text.composing { inputContext?.discardMarkedText(); insp_finish(text.core) }
        text = t
        self.folder = folder
        source = false
        rev = t.rev
        upstream = false
        reload()
    }

    // —— 几何 ——

    var numbers: Bool { !text.markdown }
    var left: CGFloat { numbers ? 60 : max(margin, floor((bounds.width - Prefs.width) / 2)) }
    var column: CGFloat { max(120, numbers ? bounds.width - 60 - 24 : min(Prefs.width, bounds.width - 2 * margin)) }
    private var clip: NSClipView? { enclosingScrollView?.contentView }

    @objc func restyle() { look = Look(size: fixedSize ?? Prefs.size, face: Prefs.face, ink: Theme.ink); reload() }
    @objc private func resized() {
        guard let clip, abs(clip.bounds.width - frame.width) > 0.5 else { return measure() }
        let was = column
        setFrameSize(CGSize(width: clip.bounds.width, height: frame.height))
        if column != was { reload() } else { measure(); needsDisplay = true }
    }
    @objc private func scrolled() { measure(); inputContext?.invalidateCharacterCoordinates() }

    /// 样式、宽度或文档变了：全部重排，但保持当前看到的位置。
    func reload() {
        guard let clip else { return }
        let top = max(0, clip.bounds.minY - inset)
        let line = insp_line_at(text.core, Double(top)), off = clip.bounds.minY - inset - CGFloat(insp_y(text.core, line))
        cache.removeAll()
        Typesetter.columns.removeAll()
        if frame.width != clip.bounds.width { setFrameSize(CGSize(width: clip.bounds.width, height: frame.height)) }
        let heads = (1...6).map { l -> Float in let h = look.heading(l); return Float(h.line + h.top + h.bottom) }
        insp_metrics(text.core, Float(numbers ? look.code : look.line), heads, Float(column / look.size))
        fit()
        if clip.bounds.minY > 1 { clip.setBoundsOrigin(CGPoint(x: 0, y: max(0, CGFloat(insp_y(text.core, line)) + inset + off))) }
        measure()
        needsDisplay = true
    }
    func layout(_ i: Int) -> LineLayout {
        let id = insp_stamp(text.core, i), key = insp_key(text.core, i)
        if let hit = cache[id], hit.key == key { return hit }
        let l = Typesetter(text: text, look: look, width: column, source: source, images: { [unowned self] in self.image($0) }).lay(i)
        cache[id] = l
        return l
    }
    func y(_ line: Int) -> CGFloat { inset + CGFloat(insp_y(text.core, line)) }
    private func fit() {
        guard let clip else { return }
        let end = tail ?? round(clip.bounds.height * 0.45)
        let h = max(clip.bounds.height, ceil(inset + CGFloat(insp_total(text.core)) + end))
        if h != frame.height { setFrameSize(CGSize(width: frame.width, height: h)) }
    }
    /// 量出可见区域附近各行的真实高度。上方高度变化时同步滚动位置，画面不跳。
    func measure() {
        guard let clip, !busy, clip.bounds.height > 0 else { return }
        busy = true
        defer { busy = false }
        let core = text.core, top = clip.bounds.minY - inset, n = text.lines
        let anchor = insp_line_at(core, Double(max(0, top)))
        let off = top - CGFloat(insp_y(core, anchor))
        var changed = false
        func fix(_ i: Int) -> CGFloat {
            let h = layout(i).height
            if insp_set_height(core, i, Float(h)) { changed = true }
            return h
        }
        var i = anchor, room: CGFloat = 900
        while i > 0, room > 0 { i -= 1; room -= fix(i) }
        let first = i
        i = anchor; room = clip.bounds.height + max(0, off) + 400
        while i < n, room > 0 { room -= fix(i); i += 1 }
        if changed {
            fit()
            let now = CGFloat(insp_y(core, anchor)) + off
            if abs(now - top) > 0.5, top > 0 { clip.setBoundsOrigin(CGPoint(x: 0, y: now + inset)); enclosingScrollView?.reflectScrolledClipView(clip) }
            needsDisplay = true
        } else { fit() }
        if cache.count > 1200 {
            var keep = [UInt32: LineLayout]()
            for k in first..<i { let id = insp_stamp(core, k); keep[id] = cache[id] }
            cache = keep
        }
        placeCarets()
    }
    override func prepareContent(in rect: NSRect) { super.prepareContent(in: visibleRect) }

    /// 内容或选区变了之后统一走这里。
    func refresh(reveal: Bool = true) {
        let edited = text.rev != rev
        rev = text.rev
        measure()
        if reveal { scrollToCaret() }
        needsDisplay = true
        lit = true
        placeCarets()
        startBlink()
        if edited { onEdit?() }
        onSelect?()
        inputContext?.invalidateCharacterCoordinates()
    }

    // —— 位置换算 ——

    func caret(_ at: Int, upstream up: Bool = false) -> CGRect {
        let i = text.line(of: at), l = layout(i), s = at - text.range(line: i).a
        guard let f = l.frag(for: s, upstream: up) else { return CGRect(x: left, y: y(i), width: 2, height: look.line) }
        let h = min(f.height, max(16, round(f.height * 0.72)))
        return CGRect(x: left + f.x(source: s) - 1, y: y(i) + f.top + round((f.height - h) / 2), width: 2, height: h)
    }
    /// 点到哪个字。up 表示落在折行处的上一排末尾。
    func offset(at p: CGPoint) -> (at: Int, up: Bool) {
        let i = insp_line_at(text.core, Double(max(0, p.y - inset)))
        if p.y - inset > CGFloat(insp_total(text.core)) { return (text.length, false) }
        return offset(in: i, x: p.x - left, y: p.y - y(i))
    }
    func offset(in i: Int, x: CGFloat, y: CGFloat) -> (at: Int, up: Bool) {
        let l = layout(i), a = text.range(line: i).a
        if l.showPrefix, let p = l.prefix, x < p.x + p.width - 1, x >= p.x - 8, y < p.top + p.height { return (a + p.source(at: x), false) }
        guard let f = l.pick(x, y) else { return (a, false) }
        let s = f.source(at: x)
        return (a + s, f.wraps && s >= f.b)
    }
    func scrollToCaret() {
        guard let clip else { return }
        for _ in 0..<3 {
            let r = caret(text.main.head, upstream: upstream), v = clip.bounds
            let pad = min(56, v.height / 5)
            var y = v.minY
            if r.minY - pad < v.minY { y = r.minY - pad } else if r.maxY + pad > v.maxY { y = r.maxY + pad - v.height }
            y = max(0, min(y, frame.height - v.height))
            if abs(y - v.minY) < 0.5 { return }
            clip.setBoundsOrigin(CGPoint(x: 0, y: y))
            enclosingScrollView?.reflectScrolledClipView(clip)
            measure()
        }
    }
    /// 把某一段放到视野中间，查找和搜索跳转用。
    func center(_ a: Int, _ b: Int) {
        text.select(a, b)
        upstream = false
        guard let clip else { return }
        for _ in 0..<3 {
            measure()
            let r = caret(b)
            if r.minY > clip.bounds.minY + 40, r.maxY < clip.bounds.maxY - 80 { break }
            clip.setBoundsOrigin(CGPoint(x: 0, y: max(0, min(r.midY - clip.bounds.height * 0.4, frame.height - clip.bounds.height))))
            enclosingScrollView?.reflectScrolledClipView(clip)
        }
        refresh(reveal: false)
    }

    // —— 光标 ——

    var focused: Bool { window?.firstResponder === self && window?.isKeyWindow == true }
    private func placeCarets() {
        let v = visibleRect.insetBy(dx: 0, dy: -20)
        var n = 0
        if focused || forceCaret {
            let a = text.range(line: insp_line_at(text.core, Double(max(0, v.minY - inset)))).a
            let b = text.range(line: insp_line_at(text.core, Double(max(0, v.maxY - inset)))).b
            for c in text.cursors where c.head >= a && c.head <= b {
                if n == carets.count {
                    let view = NSView()
                    view.wantsLayer = true
                    view.layer?.cornerRadius = 1
                    addSubview(view)
                    carets.append(view)
                }
                carets[n].frame = caret(c.head, upstream: upstream)
                carets[n].layer?.backgroundColor = look.ink.accent.cgColor
                carets[n].isHidden = !lit
                n += 1
            }
        }
        for k in n..<max(n, carets.count) { carets[k].isHidden = true }
        shown = n
    }
    private var shown = 0
    var forceCaret = false // 离屏渲染时用
    private func startBlink() {
        blink?.invalidate()
        blink = nil
        guard focused else { return }
        let t = Timer(timeInterval: 0.53, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.lit.toggle()
            for c in self.carets.prefix(self.shown) { c.isHidden = !self.lit }
        }
        t.tolerance = 0.1
        RunLoop.main.add(t, forMode: .common)
        blink = t
    }
    func focusChanged() { lit = true; placeCarets(); startBlink(); needsDisplay = true }
    override func becomeFirstResponder() -> Bool { DispatchQueue.main.async { [weak self] in self?.focusChanged() }; return true }
    override func resignFirstResponder() -> Bool { DispatchQueue.main.async { [weak self] in self?.focusChanged() }; return true }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let nc = NotificationCenter.default
        for n in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            nc.removeObserver(self, name: n, object: nil)
            if let window { nc.addObserver(self, selector: #selector(keyChanged), name: n, object: window) }
        }
        if window == nil { blink?.invalidate(); blink = nil }
    }
    @objc private func keyChanged() { focusChanged() }

    // —— 绘制 ——

    override func draw(_ dirty: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        let ink = look.ink, core = text.core
        if text.length == 0, !placeholder.isEmpty {
            Draw.text(placeholder, left, inset + look.line / 2, look.size, ink.quiet.withAlphaComponent(0.7))
        }
        let r = dirty.intersection(visibleRect.insetBy(dx: 0, dy: -200))
        guard !r.isEmpty else { return }
        var i = insp_line_at(core, Double(max(0, r.minY - inset)))
        var top = y(i)
        let sels = text.cursors.filter { $0.anchor != $0.head }
        var marks = [InspRange](repeating: InspRange(), count: text.composing ? insp_sel_count(core) : 0)
        if !marks.isEmpty { _ = insp_marked_all(core, &marks, marks.count) }
        while i < text.lines, top < r.maxY {
            let l = layout(i), o = CGPoint(x: left, y: top), (a, b) = text.range(line: i)
            l.paint?(c, o)
            for f in l.frags { chips(f, o) }
            for m in text.matches(a, b + 1) { for q in rects(l, m.a - a, m.b - a, tail: false) { Draw.box(q.offsetBy(dx: o.x, dy: o.y), ink.accent.withAlphaComponent(0.16), 3) } }
            for s in sels {
                let lo = min(s.anchor, s.head), hi = max(s.anchor, s.head)
                if hi < a || lo > b || hi == a && lo < a { continue }
                for q in rects(l, lo - a, hi - a, tail: hi > b) { Draw.box(q.offsetBy(dx: o.x, dy: o.y), focused || forceCaret ? ink.select : ink.rule, 3) }
            }
            for f in l.mute ? [] : l.showPrefix ? l.all : l.frags where f.hi > f.lo {
                Draw.glyphs(f.line, c, o.x + f.x, o.y + f.top + f.base)
                for d in f.strip.decos where d.0 == .strike && d.1 < f.hi && d.2 > f.lo {
                    let u = f.x(display: max(d.1, f.lo)), v = f.x(display: min(d.2, f.hi))
                    Draw.box(CGRect(x: o.x + u, y: o.y + f.top + f.base - round(look.size * 0.32), width: v - u, height: 1.2), ink.quiet)
                }
            }
            for m in marks where m.b > a && m.a <= b {
                for q in rects(l, m.a - a, m.b - a, tail: false) { Draw.box(CGRect(x: o.x + q.minX, y: o.y + q.maxY - 3, width: q.width, height: 1.5), ink.accent) }
            }
            if numbers { Draw.text("\(i + 1)", left - 18, top + look.code / 2, 10.5, ink.quiet.withAlphaComponent(0.55), width: 50, right: true) }
            top += l.height
            i += 1
        }
    }
    private func chips(_ f: Frag, _ o: CGPoint) {
        for d in f.strip.decos where d.0 != .strike && d.1 < f.hi && d.2 > f.lo {
            let a = f.x(display: max(d.1, f.lo)), b = f.x(display: min(d.2, f.hi))
            let h = round(look.size * 1.4), r = CGRect(x: o.x + a - 2, y: o.y + f.top + (f.height - h) / 2, width: b - a + 4, height: h)
            Draw.box(r, d.0 == .mark ? look.ink.accent.withAlphaComponent(0.18) : look.ink.text.withAlphaComponent(0.07), 4)
        }
    }
    /// 一行里某段源码占的矩形。tail 表示选区越过了行尾，多画一小截。
    func rects(_ l: LineLayout, _ lo: Int, _ hi: Int, tail: Bool) -> [CGRect] {
        var out = [CGRect]()
        for f in l.showPrefix ? l.all : l.frags {
            let a = max(lo, f.a), b = min(hi, f.b)
            let end = tail && f === l.frags.last
            if a > b || a == b && !end { continue }
            let x = f.x(source: a), w = (f.wraps && hi > f.b ? f.x + f.width : f.x(source: b)) - x + (end ? 7 : 0)
            if w > 0 { out.append(CGRect(x: x, y: f.top, width: w, height: f.height)) }
        }
        return out
    }

    // —— 图片 ——

    private var pictures = [String: Typesetter.ImageState]()
    private func image(_ path: String) -> Typesetter.ImageState {
        if path.hasPrefix("http://") || path.hasPrefix("https://") { return .remote }
        guard let url = resolve(path), url.isFileURL else { return .missing }
        if let hit = pictures[url.path] { return hit }
        pictures[url.path] = .loading
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var state = Typesetter.ImageState.missing
            if let src = CGImageSourceCreateWithURL(url as CFURL, nil),
               let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
               let w = p[kCGImagePropertyPixelWidth] as? CGFloat, let h = p[kCGImagePropertyPixelHeight] as? CGFloat, w > 0, h > 0,
               let im = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1600] as CFDictionary) {
                let turned = (p[kCGImagePropertyOrientation] as? Int ?? 1) > 4
                state = .ready(im, turned ? CGSize(width: h, height: w) : CGSize(width: w, height: h))
            }
            DispatchQueue.main.async {
                guard let self else { return }
                if self.pictures.count > 60 { self.pictures.removeAll() }
                self.pictures[url.path] = state
                self.cache = self.cache.filter { $0.value.cls != Int(CImage) }
                self.measure()
                self.needsDisplay = true
            }
        }
        return .loading
    }
    /// 链接或图片地址对应的位置。相对路径从当前文稿所在文件夹算起。
    func resolve(_ path: String) -> URL? {
        if let u = URL(string: path), let s = u.scheme, s.count > 1 { return u }
        let p = (path.removingPercentEncoding ?? path).components(separatedBy: "#")[0]
        if p.hasPrefix("/") { return URL(fileURLWithPath: p) }
        if p.hasPrefix("~") { return URL(fileURLWithPath: (p as NSString).expandingTildeInPath) }
        return p.isEmpty ? nil : folder.map { URL(fileURLWithPath: p, relativeTo: $0).standardizedFileURL }
    }
}
