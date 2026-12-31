import AppKit

/// Rust 编辑引擎的 Swift 外壳。所有偏移都是 UTF-16。
final class Text {
    let core: OpaquePointer
    let crlf: Bool
    let markdown: Bool
    let lang: UInt8

    private static let ready: Void = {
        // 字符和词的边界交给系统，中文分词也在本机完成
        insp_probe { kind, p, n, at in
            guard let p, n > 0 else { return 0 }
            let s = CFStringCreateWithCharactersNoCopy(nil, p, n, kCFAllocatorNull)!
            switch kind {
            case 0: return at == 0 ? 0 : CFStringGetRangeOfComposedCharactersAtIndex(s, at - 1).location
            case 1:
                guard at < n else { return n }
                let r = CFStringGetRangeOfComposedCharactersAtIndex(s, at)
                return r.location + r.length
            default: return Text.word(kind, s, n, at)
            }
        }
    }()
    private static func word(_ kind: Int32, _ s: CFString, _ n: Int, _ at: Int) -> Int {
        // 长行只看附近一段，避免整行分词
        let from = max(0, at - 400), to = min(n, at + 400)
        let set = CFCharacterSetGetPredefined(.alphaNumeric)!
        func solid(_ i: Int) -> Bool {
            let c = CFStringGetCharacterAtIndex(s, i)
            return c == 95 || (0xd800..<0xe000).contains(c) || CFCharacterSetIsCharacterMember(set, c)
        }
        let tok = CFStringTokenizerCreate(nil, s, CFRange(location: from, length: to - from), kCFStringTokenizerUnitWord, nil)!
        func token(_ i: Int) -> (Int, Int) {
            CFStringTokenizerGoToTokenAtIndex(tok, i)
            let r = CFStringTokenizerGetCurrentTokenRange(tok)
            guard r.location != kCFNotFound, r.length > 0 else { return (i, i + 1) }
            var a = r.location, b = r.location + r.length
            // snake_case 当作一个词
            while a > from, CFStringGetCharacterAtIndex(s, a - 1) < 128, solid(a - 1), CFStringGetCharacterAtIndex(s, a) < 128 { a -= 1 }
            while b < to, CFStringGetCharacterAtIndex(s, b) < 128, solid(b), CFStringGetCharacterAtIndex(s, b - 1) < 128 { b += 1 }
            return (a, b)
        }
        switch kind {
        case 2:
            var i = at
            while i > from, !solid(i - 1) { i -= 1 }
            return i > from ? min(i, token(i - 1).0) : i
        case 3:
            var i = at
            while i < to, !solid(i) { i += 1 }
            return i < to ? max(i, token(i).1) : i
        default:
            // 光标在词尾时算作前一个词
            var i = at
            if i >= n || !solid(i) { i -= 1 }
            guard i >= 0, solid(i) else { return at }
            let t = token(i)
            return kind == 4 ? t.0 : t.1
        }
    }

    /// 不是合法 UTF-8 时返回 nil。
    init?(_ data: Data, markdown: Bool, lang: UInt8) {
        _ = Self.ready
        var flag: UInt8 = 0
        let p = data.withUnsafeBytes { insp_open($0.bindMemory(to: UInt8.self).baseAddress, data.count, markdown ? 1 : lang > 0 ? 2 : 0, lang, &flag) }
        guard let p else { return nil }
        core = p
        crlf = flag != 0
        self.markdown = markdown
        self.lang = lang
    }
    convenience init(_ string: String = "", markdown: Bool = true) { self.init(Data(string.utf8), markdown: markdown, lang: 0)! }
    deinit { insp_free(core) }

    var length: Int { insp_len(core) }
    var lines: Int { insp_lines(core) }
    var rev: UInt64 { insp_rev(core) }
    var composing: Bool { insp_composing(core) }
    func line(of at: Int) -> Int { insp_line_of(core, max(0, at)) }
    func range(line: Int) -> (a: Int, b: Int) { let r = insp_line_range(core, line); return (r.a, r.b) }
    func string(_ a: Int, _ b: Int) -> String {
        let b = min(b, length), a = max(0, min(a, b))
        guard b > a else { return "" }
        var buf = [UInt16](repeating: 0, count: b - a)
        let n = insp_text(core, a, b, &buf)
        return String(decoding: buf[..<n], as: UTF16.self)
    }
    var string: String { string(0, length) }
    func utf8(crlf: Bool? = nil) -> Data {
        final class Sink { var data = Data() }
        let out = Sink()
        insp_export(core, (crlf ?? self.crlf) ? 1 : 0, Unmanaged.passUnretained(out).toOpaque()) { ctx, p, n in
            if let p, n > 0 { Unmanaged<Sink>.fromOpaque(ctx!).takeUnretainedValue().data.append(p, count: n) }
        }
        return out.data
    }
    var cursors: [InspCursor] {
        let n = insp_sel_count(core)
        return Array(unsafeUninitializedCapacity: n) { b, c in insp_sels(core, b.baseAddress); c = n }
    }
    var main: InspCursor { cursors[insp_sel_main(core)] }
    func select(_ v: [InspCursor], main: Int? = nil) { insp_set_sels(core, v, v.count, main ?? v.count - 1) }
    func select(_ a: Int, _ b: Int) { select([InspCursor(anchor: a, head: b, goal: -1)]) }
    @discardableResult func run(_ cmd: Int, _ arg: Int = 0) -> Bool { insp_cmd(core, Int32(cmd), Int32(arg)) }
    func insert(_ s: String, typed: Bool = false) { let u = Array(s.utf16); insp_insert(core, u, u.count, typed) }
    func paste(_ s: String) { let u = Array(s.utf16); insp_paste(core, u, u.count) }
    func replace(_ a: Int, _ b: Int, _ s: String) { let u = Array(s.utf16); insp_replace(core, a, b, u, u.count) }
    func compose(_ s: String, _ r: NSRange) { let u = Array(s.utf16); insp_compose(core, u, u.count, r.location == NSNotFound ? u.count : r.location, r.length) }
    func copy() -> (text: String, whole: Bool) {
        var out = [UInt16]()
        let whole = insp_copy(core, &out) { ctx, p, n in ctx!.assumingMemoryBound(to: [UInt16].self).pointee.append(contentsOf: UnsafeBufferPointer(start: p, count: n)) }
        return (String(decoding: out, as: UTF16.self), whole)
    }
    @discardableResult func find(_ s: String, cased: Bool, word: Bool) -> Int { let u = Array(s.utf16); return insp_find(core, u, u.count, cased, word) }
    func matches(_ a: Int, _ b: Int) -> [InspRange] {
        Array(unsafeUninitializedCapacity: 256) { p, c in c = insp_matches(core, a, b, p.baseAddress, 256) }
    }
    func cells(_ line: Int, align: Bool = false) -> [InspRange] {
        Array(unsafeUninitializedCapacity: 64) { p, c in c = insp_cells(core, line, align, p.baseAddress, 64) }
    }
    static func lang(_ name: String) -> UInt8 { let b = Array(name.utf8); return insp_lang(b, b.count) }
    static func label(_ lang: UInt8) -> String {
        var b = [UInt8](repeating: 0, count: 32)
        let n = insp_lang_label(lang, &b, 32)
        return String(decoding: b[..<n], as: UTF8.self)
    }
}
