import AppKit

/// 一套排版参数：字体、字号、行高、颜色。设置或皮肤变了就换一份新的。
final class Look {
    let size: CGFloat, ink: Ink, face: String
    let line: CGFloat, code: CGFloat
    static let scale: [CGFloat] = [1.8, 1.45, 1.22, 1.08, 1, 0.94]
    private var fonts = [Int: CTFont]()

    init(size: CGFloat, face: String, ink: Ink) {
        self.size = size; self.face = face; self.ink = ink
        line = round(size * 1.75)
        code = round(size * 0.88 * 1.6)
    }
    func heading(_ level: Int) -> (size: CGFloat, line: CGFloat, top: CGFloat, bottom: CGFloat) {
        let s = round(size * Self.scale[min(max(level, 1), 6) - 1])
        return (s, round(s * 1.42), level == 1 ? round(size * 0.3) : round(size * 0.55), round(size * 0.2))
    }
    /// flags：1 粗 2 斜 4 等宽
    func font(_ size: CGFloat, _ flags: Int) -> CTFont {
        let key = Int(size * 4) << 3 | flags
        if let f = fonts[key] { return f }
        let bold = flags & 1 != 0
        var d: NSFontDescriptor
        if flags & 4 != 0 || face == "mono" {
            d = NSFont.monospacedSystemFont(ofSize: size, weight: bold ? .semibold : .regular).fontDescriptor
        } else if face == "serif" {
            let base = NSFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular).fontDescriptor
            d = (base.withDesign(.serif) ?? base).addingAttributes([.cascadeList: [
                NSFontDescriptor(name: bold ? "STSongti-SC-Bold" : "STSongti-SC-Regular", size: size)]])
        } else {
            d = NSFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular).fontDescriptor
        }
        // 中文字体没有斜体，统一用倾斜变换
        var skew = CGAffineTransform(a: 1, b: 0, c: 0.2, d: 1, tx: 0, ty: 0)
        let f = flags & 2 != 0 ? CTFontCreateWithFontDescriptor(d, size, &skew) : CTFontCreateWithFontDescriptor(d, size, nil)
        fonts[key] = f
        return f
    }
}

/// 一段连续排版的文字，map 把显示位置对应回源码位置（收起的符号不在显示串里）。
final class Strip {
    enum Deco { case chip, mark, strike }
    let text: CFAttributedString
    let map: [Int]
    let decos: [(Deco, Int, Int)]
    lazy var setter = CTTypesetterCreateWithAttributedString(text)
    var count: Int { map.count - 1 }
    init(_ text: CFAttributedString, _ map: [Int], _ decos: [(Deco, Int, Int)]) { self.text = text; self.map = map; self.decos = decos }
    var natural: CGFloat { count == 0 ? 0 : CGFloat(CTLineGetTypographicBounds(CTTypesetterCreateLine(setter, CFRange(location: 0, length: 0)), nil, nil, nil)) }
}

/// 屏幕上的一排文字。坐标相对所在行的左上角。
final class Frag {
    let line: CTLine, strip: Strip
    let lo, hi: Int // 显示串范围
    let x, top, height, base, width: CGFloat
    let wraps: Bool // 后面还有折行
    init(_ strip: Strip, _ lo: Int, _ hi: Int, x: CGFloat, top: CGFloat, height: CGFloat, base: CGFloat, wraps: Bool) {
        self.strip = strip; self.lo = lo; self.hi = hi; self.x = x; self.top = top; self.height = height; self.base = base; self.wraps = wraps
        line = CTTypesetterCreateLine(strip.setter, CFRange(location: lo, length: hi - lo))
        width = hi > lo ? CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) : 0
    }
    var a: Int { strip.map[lo] }
    var b: Int { strip.map[hi] }
    func x(display d: Int) -> CGFloat { hi == lo ? x : x + CTLineGetOffsetForStringIndex(line, min(max(d, lo), hi), nil) }
    func x(source s: Int) -> CGFloat {
        var l = lo, h = hi
        while l < h { let m = (l + h) / 2; if strip.map[m] >= s { h = m } else { l = m + 1 } }
        return x(display: l)
    }
    func source(at px: CGFloat) -> Int {
        guard hi > lo else { return a }
        if px <= x { return strip.map[lo] }
        var d = CTLineGetStringIndexForPosition(line, CGPoint(x: px - x, y: 0))
        d = min(max(d, lo), hi)
        // 落点来自左边的字，就贴着那个字，不跨过后面收起的符号
        if d > lo, px < x(display: d) || d == hi { return strip.map[d - 1] + 1 }
        return strip.map[d]
    }
}

/// 一行源码的完整排版结果。
final class LineLayout {
    var key: UInt64 = 0
    var frags = [Frag]()
    var prefix: Frag? // 行首符号的原文，光标进到里面才画
    var showPrefix = false
    var mute = false // 整行都是符号，光标不在时不画文字，但仍能点进去
    var height: CGFloat = 0
    var cls = 0
    var paint: ((CGContext, CGPoint) -> Void)?
    var check: CGRect? // 任务勾选框
    var links = [(a: Int, b: Int, ua: Int, ub: Int)]()
    var content = 0

    var all: [Frag] { prefix.map { [$0] + frags } ?? frags }
    /// 光标所在的一排。upstream 表示折行处停在上一排末尾。
    func frag(for s: Int, upstream: Bool = false) -> Frag? {
        if s < content, let p = prefix { return p }
        var hit: Frag?
        for f in frags where f.a <= s && s <= f.b {
            if hit == nil { hit = f }
            else if !upstream || f.a < s { hit = f }
        }
        return hit ?? frags.min { min(abs($0.a - s), abs($0.b - s)) < min(abs($1.a - s), abs($1.b - s)) }
    }
    func pick(_ x: CGFloat, _ y: CGFloat) -> Frag? {
        func gap(_ v: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat { v < a ? a - v : v > b ? v - b : 0 }
        return frags.min {
            let u = gap(y, $0.top, $0.top + $0.height), v = gap(y, $1.top, $1.top + $1.height)
            return u != v ? u < v : gap(x, $0.x, $0.x + $0.width) < gap(x, $1.x, $1.x + $1.width)
        }
    }
}

/// 把一行源码排成 LineLayout。
struct Typesetter {
    let text: Text, look: Look
    let width: CGFloat
    let source: Bool
    var images: ((String) -> ImageState)?
    enum ImageState { case ready(CGImage, CGSize), loading, remote, missing }

    private var ink: Ink { look.ink }

    private func strip(_ v: InspLine, _ a: Int, _ b: Int, size: CGFloat, flags: Int = 0, color: NSColor, raw: Bool = false) -> Strip {
        let out = NSMutableAttributedString()
        var map = [Int](), decos = [(Strip.Deco, Int, Int)]()
        let chars = UnsafeBufferPointer(start: v.text, count: v.len)
        for r in UnsafeBufferPointer(start: v.runs, count: v.run_count) {
            let s = max(a, Int(r.start)), e = min(b, Int(r.end)), st = Int(r.style)
            guard s < e, raw || st & Int(SHide) == 0 else { continue }
            var f = flags, c = color, z = size
            let kind = st >> 16
            if raw { c = ink.quiet }
            else if kind > 0 { c = ink.token(kind) }
            else {
                if st & Int(SBold) != 0 { f |= 1 }
                if st & Int(SItalic) != 0 { f |= 2 }
                if st & Int(SCode) != 0 { f |= 4; z = round(size * 0.9 * 2) / 2 }
                if st & Int(SLink) != 0 { c = ink.accent }
                if st & Int(SSyntax) != 0 { c = ink.quiet.withAlphaComponent(0.75); f &= 4 }
                if st & Int(SUrl) != 0 { c = ink.quiet; z = round(size * 0.88) }
            }
            let at = map.count
            out.append(NSAttributedString(string: String(decoding: UnsafeBufferPointer(rebasing: chars[s..<e]), as: UTF16.self), attributes: [
                .init(kCTFontAttributeName as String): look.font(z, f), .init(kCTForegroundColorAttributeName as String): c.cgColor]))
            map.append(contentsOf: s..<e)
            if st & Int(SSyntax) == 0, !raw {
                if st & Int(SCode) != 0 { decos.append((.chip, at, map.count)) }
                if st & Int(SMark) != 0 { decos.append((.mark, at, map.count)) }
                if st & Int(SStrike) != 0 { decos.append((.strike, at, map.count)) }
            }
        }
        map.append(b)
        if out.length > 0 {
            var tab = CTFontGetAdvance(look.font(size, flags)) * 4
            let style = withUnsafeBytes(of: &tab) { p -> CTParagraphStyle in
                var s = [CTParagraphStyleSetting(spec: .defaultTabInterval, valueSize: MemoryLayout<CGFloat>.size, value: p.baseAddress!)]
                return CTParagraphStyleCreate(&s, 1)
            }
            out.addAttribute(.init(kCTParagraphStyleAttributeName as String), value: style, range: NSRange(location: 0, length: out.length))
        }
        return Strip(out, map, decos)
    }
    /// 折行。返回占用的高度。
    private func flow(_ s: Strip, x: CGFloat, top: CGFloat, width: CGFloat, line: CGFloat, font: CTFont, align: Int = 0, into out: inout [Frag]) -> CGFloat {
        let asc = CTFontGetAscent(font), desc = CTFontGetDescent(font)
        let base = round((line - asc - desc) / 2 + asc)
        var at = 0, y = top
        repeat {
            var n = s.count - at
            if n > 0 { n = max(1, min(n, CTTypesetterSuggestLineBreak(s.setter, at, Double(width)))) }
            let more = at + n < s.count
            var f = Frag(s, at, at + n, x: x, top: y, height: line, base: base, wraps: more)
            if align > 0, f.width < width {
                f = Frag(s, at, at + n, x: x + (width - f.width) / (align == 1 ? 2 : 1), top: y, height: line, base: base, wraps: more)
            }
            out.append(f)
            at += n
            y += line
        } while at < s.count
        return y - top
    }

    func lay(_ i: Int) -> LineLayout {
        let v = insp_read(text.core, i)
        let out = LineLayout()
        out.key = v.key
        out.cls = Int(v.cls)
        out.links = UnsafeBufferPointer(start: v.links, count: v.link_count).map { (Int($0.a), Int($0.b), Int($0.url_a), Int($0.url_b)) }
        let n = v.len, ink = ink, look = look, width = width
        let focus = v.key & 1 != 0, inside = v.key & 2 != 0
        let size = look.size
        if !text.markdown || source {
            let mono = !text.markdown
            let z = mono ? round(size * 0.88) : size, lh = mono ? look.code : look.line
            let h = v.cls == UInt8(CHeading) ? 1 : 0
            out.height = flow(strip(v, 0, n, size: z, flags: 4 | h, color: ink.text), x: 0, top: 0, width: width, line: lh, font: look.font(z, 4), into: &out.frags)
            return out
        }
        let quote = CGFloat(v.quote) * 20
        if v.quote > 0 {
            let depth = Int(v.quote)
            out.paint = { [unowned out] _, p in
                for k in 0..<depth { Draw.box(CGRect(x: p.x + CGFloat(k) * 20, y: p.y, width: 3, height: out.height), ink.soft.blended(withFraction: 0.35, of: ink.accent)!) }
            }
        }
        let body = v.quote > 0 ? ink.quiet : ink.text
        let font = look.font(size, 0)
        func raw(_ end: Int, _ x: CGFloat, _ top: CGFloat, _ line: CGFloat, size z: CGFloat, like: CTFont) {
            guard end > 0 else { return }
            let s = strip(v, 0, end, size: z, color: ink.quiet, raw: true)
            let asc = CTFontGetAscent(like), desc = CTFontGetDescent(like)
            let f = Frag(s, 0, s.count, x: 0, top: top, height: line, base: round((line - asc - desc) / 2 + asc), wraps: false)
            out.prefix = Frag(s, 0, s.count, x: x - f.width, top: top, height: line, base: f.base, wraps: false)
            out.content = end
        }
        /// 整行显示原文（分隔线、代码围栏这类整行都是符号的行）
        func bare(_ x: CGFloat, _ line: CGFloat, top: CGFloat = 0) {
            let z = round(size * 0.85)
            _ = flow(strip(v, 0, n, size: z, flags: 4, color: ink.quiet, raw: true), x: x, top: top, width: width - x, line: line, font: look.font(z, 4), into: &out.frags)
        }
        let content = Int(v.content)
        switch v.cls {
        case UInt8(CHeading):
            let h = look.heading(Int(v.level))
            let f = look.font(h.size, 1)
            let top = i == 0 ? 0 : h.top
            out.height = top + h.bottom + flow(strip(v, content, n, size: h.size, flags: 1, color: ink.text), x: quote, top: top, width: width - quote, line: h.line, font: f, into: &out.frags)
            raw(content, quote, top, h.line, size: round(min(h.size, size * 1.1) * 0.9), like: f)
            out.showPrefix = focus
        case UInt8(CBlank):
            let lh = round(look.line * 0.72)
            _ = flow(strip(v, n, n, size: size, color: body), x: quote, top: 0, width: width, line: lh, font: font, into: &out.frags)
            raw(n, quote, 0, lh, size: size, like: font)
            out.showPrefix = inside
            out.height = lh
        case UInt8(CRule):
            out.height = look.line
            bare(quote, look.line)
            out.mute = !focus
            if !focus {
                let old = out.paint
                out.paint = { c, p in old?(c, p); Draw.box(CGRect(x: p.x + quote, y: p.y + round(look.line / 2), width: width - quote, height: 1), ink.rule) }
            }
        case UInt8(CFenceOpen), UInt8(CFenceClose), UInt8(CCode), UInt8(CFront):
            let first = v.cls == UInt8(CFenceOpen), last = v.cls == UInt8(CFenceClose), front = v.cls == UInt8(CFront)
            let x = quote + (front ? 0 : 16)
            if first || last {
                out.height = first ? round(look.code * 1.25) : round(look.code * 0.75)
                bare(x, out.height)
                out.mute = !focus
            } else {
                let z = round(size * 0.88), from = min(Int(v.quote_end), n)
                out.height = flow(strip(v, from, n, size: z, flags: 4, color: front ? ink.quiet : ink.text, raw: front), x: x, top: 0, width: width - x - 16, line: look.code, font: look.font(z, 4), into: &out.frags)
                raw(from, quote, 0, look.code, size: z, like: look.font(z, 4))
                out.showPrefix = inside && from > 0
            }
            if front { break }
            let old = out.paint, label = first ? String(decoding: UnsafeBufferPointer(start: v.text, count: n), as: UTF16.self).trimmingCharacters(in: CharacterSet(charactersIn: "`~> ")) : ""
            out.paint = { [unowned out] _, p in
                old?(NSGraphicsContext.current!.cgContext, p)
                let r = CGRect(x: p.x + quote, y: p.y, width: width - quote, height: out.height)
                (ink.bg.luminance < 0.3 ? ink.side : ink.text.withAlphaComponent(0.04)).setFill()
                Self.card(r, top: first, bottom: last).fill()
                if first, !focus, !label.isEmpty {
                    Draw.text(label, r.maxX - 14, r.minY + 15, 11, ink.quiet.withAlphaComponent(0.8), .medium, width: 200, right: true)
                }
            }
        case UInt8(CTableHead), UInt8(CTableRow): table(i, v, out)
        case UInt8(CTableDelim):
            if focus { bare(0, look.line); out.height = look.line }
            else { _ = flow(strip(v, 0, 0, size: size, color: ink.quiet), x: 0, top: 0, width: 10, line: 1, font: font, into: &out.frags); out.height = 1
                out.paint = { _, p in Draw.box(CGRect(x: p.x, y: p.y, width: width, height: 1), ink.rule) }
            }
        case UInt8(CImage):
            var top: CGFloat = 0
            let s = strip(v, content, n, size: size, color: body)
            if focus { top = flow(s, x: quote, top: 0, width: width - quote, line: look.line, font: font, into: &out.frags) }
            let url = out.links.first.map { String(decoding: UnsafeBufferPointer(rebasing: UnsafeBufferPointer(start: v.text, count: n)[$0.ua..<$0.ub]), as: UTF16.self) } ?? ""
            var box = CGRect(x: quote, y: top + 6, width: width - quote, height: 64), note = ""
            var picture: CGImage?
            switch images?(url) ?? .missing {
            case .ready(let im, let sz):
                let k = min(1, (width - quote) / sz.width, 520 / sz.height)
                box.size = CGSize(width: round(sz.width * k), height: round(sz.height * k))
                picture = im
            case .loading: note = L("正在读取图片", "Loading image")
            case .remote: note = L("网络图片不会自动加载，以保护隐私", "Remote images stay unloaded to protect your privacy")
            case .missing: note = L("找不到图片 ", "Image not found ") + url
            }
            out.height = box.maxY + 8
            if !focus {
                // 图片左右两侧各能停一个光标
                let e = strip(v, n, n, size: size, color: body)
                out.frags = [Frag(e, 0, 0, x: box.maxX + 3, top: box.minY, height: box.height, base: 0, wraps: false)]
            }
            let old = out.paint
            out.paint = { c, p in
                old?(c, p)
                let r = box.offsetBy(dx: p.x, dy: p.y)
                if let picture {
                    c.saveGState()
                    c.addPath(CGPath(roundedRect: r, cornerWidth: 8, cornerHeight: 8, transform: nil)); c.clip()
                    c.translateBy(x: 0, y: r.minY + r.maxY); c.scaleBy(x: 1, y: -1)
                    c.interpolationQuality = .high
                    c.draw(picture, in: r)
                    c.restoreGState()
                } else {
                    Draw.box(r.insetBy(dx: 0.5, dy: 0.5), ink.rule, 10, stroke: 1)
                    Draw.symbol("photo", CGRect(x: r.minX + 14, y: r.minY, width: 24, height: r.height), ink.quiet, 15)
                    Draw.text(note, r.minX + 48, r.midY, 12.5, ink.quiet, width: r.width - 60)
                }
            }
        default:
            let list = v.cls == UInt8(CList)
            let indent = quote + CGFloat(v.level) * 26 + (list ? 26 : 0)
            let done = v.task == 2
            let s = strip(v, content, n, size: size, color: done ? ink.quiet : body)
            out.height = flow(s, x: indent, top: 0, width: max(80, width - indent), line: look.line, font: font, into: &out.frags)
            if list { out.height += 2 }
            raw(content, indent, 0, look.line, size: size, like: font)
            out.showPrefix = inside
            guard list, !inside else { break }
            let old = out.paint, mid = round(look.line / 2)
            if v.task > 0 {
                let box = CGRect(x: indent - 24, y: mid - 8, width: 16, height: 16)
                out.check = box.insetBy(dx: -4, dy: -4)
                out.paint = { c, p in
                    old?(c, p)
                    let r = box.offsetBy(dx: p.x, dy: p.y)
                    if done {
                        Draw.box(r, ink.accent, 5)
                        Draw.line([CGPoint(x: r.minX + 4.2, y: r.midY + 0.2), CGPoint(x: r.minX + 7, y: r.midY + 3), CGPoint(x: r.minX + 11.8, y: r.midY - 3)], ink.onAccent, 1.7)
                    } else { Draw.box(r.insetBy(dx: 0.7, dy: 0.7), ink.quiet.withAlphaComponent(0.6), 4.5, stroke: 1.4) }
                }
            } else if v.ordered != 0 {
                let mark = Strip(NSAttributedString(string: String(decoding: UnsafeBufferPointer(rebasing: UnsafeBufferPointer(start: v.text, count: n)[Int(v.marker)..<content]), as: UTF16.self).trimmingCharacters(in: .whitespaces), attributes: [
                    .init(kCTFontAttributeName as String): font, .init(kCTForegroundColorAttributeName as String): ink.accent.cgColor]), [], [])
                let l = CTLineCreateWithAttributedString(mark.text), w = CGFloat(CTLineGetTypographicBounds(l, nil, nil, nil))
                let base = out.frags[0].base
                out.paint = { c, p in
                    old?(c, p)
                    Draw.glyphs(l, c, p.x + indent - 8 - w, p.y + base)
                }
            } else {
                let level = Int(v.level)
                out.paint = { c, p in
                    old?(c, p)
                    let o = CGPoint(x: p.x + indent - 15, y: p.y + mid)
                    switch level % 3 {
                    case 0: Draw.box(CGRect(x: o.x - 2.75, y: o.y - 2.75, width: 5.5, height: 5.5), ink.accent, 2.75)
                    case 1: Draw.box(CGRect(x: o.x - 2.5, y: o.y - 2.5, width: 5, height: 5), ink.accent, 2.5, stroke: 1.2)
                    default: Draw.box(CGRect(x: o.x - 2.2, y: o.y - 2.2, width: 4.4, height: 4.4), ink.accent, 1)
                    }
                }
            }
        }
        return out
    }

    // —— 表格 ——

    /// 各列宽度。整张表一起量，超宽时按比例收。
    static var columns = [UInt32: (CGFloat, [CGFloat], [Int])]()
    private func columns(_ i: Int) -> ([CGFloat], [Int]) {
        var r = InspRange()
        guard insp_table(text.core, i, &r) else { return ([width], [0]) }
        let id = insp_stamp(text.core, r.a) ^ UInt32(truncatingIfNeeded: Int(bitPattern: UnsafeRawPointer(text.core)) << 8)
        if let hit = Self.columns[id], hit.0 == width { return (hit.1, hit.2) }
        var w = [CGFloat]()
        for l in r.a...min(r.b, r.a + 300) where insp_class(text.core, l) != UInt8(CTableDelim) {
            let cells = text.cells(l), v = insp_read(text.core, l)
            for (k, c) in cells.enumerated() {
                if l == r.a { w.append(48) } else if k >= w.count { break }
                w[k] = max(w[k], ceil(strip(v, c.a, c.b, size: look.size, flags: l == r.a ? 1 : 0, color: ink.text).natural) + 28)
            }
        }
        let sum = w.reduce(0, +)
        if sum > width {
            // 窄列保持原宽，宽列分剩下的
            let fair = width / CGFloat(w.count)
            let small = w.filter { $0 <= fair }.reduce(0, +), big = sum - small
            w = w.map { $0 <= fair ? $0 : max(56, floor($0 * (width - small) / big)) }
        } else if !w.isEmpty { let extra = (width - sum) / CGFloat(w.count); w = w.map { floor($0 + extra) } }
        let align = r.a + 1 < text.lines ? text.cells(r.a + 1, align: true).map { Int($0.a) } : []
        if Self.columns.count > 200 { Self.columns.removeAll() }
        Self.columns[id] = (width, w, align)
        return (w, align)
    }
    private func table(_ i: Int, _ v: InspLine, _ out: LineLayout) {
        let head = v.cls == UInt8(CTableHead), key = v.key
        let (w, align) = columns(i)
        let view = insp_read(text.core, i) // 量列宽时读过别的行，这里重读
        out.key = key
        let cells = text.cells(i)
        var x: CGFloat = 0, h = look.line
        for (k, c) in cells.enumerated() where k < w.count {
            let s = strip(view, c.a, c.b, size: look.size, flags: head ? 1 : 0, color: ink.text)
            h = max(h, flow(s, x: x + 14, top: 6, width: w[k] - 28, line: look.line, font: look.font(look.size, 0), align: k < align.count ? align[k] : 0, into: &out.frags))
            x += w[k]
        }
        out.height = h + 12
        let total = w.reduce(0, +), ink = ink, height = out.height
        out.paint = { _, p in
            let r = CGRect(x: p.x, y: p.y, width: total, height: height)
            if head {
                (ink.bg.luminance < 0.3 ? ink.side : ink.text.withAlphaComponent(0.04)).setFill()
                Self.card(r, top: true, bottom: false).fill()
            } else { Draw.box(CGRect(x: r.minX, y: r.maxY - 1, width: total, height: 1), ink.rule) }
        }
    }
    static func card(_ r: CGRect, top: Bool, bottom: Bool, radius: CGFloat = 9) -> NSBezierPath {
        let p = NSBezierPath(), t = top ? radius : 0, b = bottom ? radius : 0
        p.move(to: CGPoint(x: r.minX, y: r.midY))
        p.appendArc(from: CGPoint(x: r.minX, y: r.minY), to: CGPoint(x: r.midX, y: r.minY), radius: t)
        p.appendArc(from: CGPoint(x: r.maxX, y: r.minY), to: CGPoint(x: r.maxX, y: r.midY), radius: t)
        p.appendArc(from: CGPoint(x: r.maxX, y: r.maxY), to: CGPoint(x: r.midX, y: r.maxY), radius: b)
        p.appendArc(from: CGPoint(x: r.minX, y: r.maxY), to: CGPoint(x: r.minX, y: r.midY), radius: b)
        p.close()
        return p
    }
}
/// 半角字符宽度，用来定制表位。
func CTFontGetAdvance(_ f: CTFont) -> CGFloat {
    var g = CGGlyph(0), c: UniChar = 48, s = CGSize.zero
    CTFontGetGlyphsForCharacters(f, &c, &g, 1)
    CTFontGetAdvancesForGlyphs(f, .horizontal, &g, &s, 1)
    return s.width
}
extension NSColor {
    var luminance: CGFloat {
        guard let c = usingColorSpace(.sRGB) else { return 0.5 }
        return 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
    }
}
