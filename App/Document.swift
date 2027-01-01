import AppKit
import CryptoKit

/// 一份打开的文稿。保存时先核对磁盘上的文件有没有被别处改过，绝不悄悄覆盖。
final class Document {
    struct Stamp: Equatable { let time: Date, size: Int }
    enum Failure: LocalizedError {
        case binary, gone
        var errorDescription: String? {
            switch self {
            case .binary: return L("这不是文本文件，或者编码无法识别。", "This is not a text file, or its encoding is unknown.")
            case .gone: return L("找不到这个文件。", "The file could not be found.")
            }
        }
    }
    enum Outcome { case saved, clean, conflict }

    private(set) var url: URL
    private(set) var text: Text
    private var encoding = String.Encoding.utf8
    private var bom = Data()
    private var disk: Stamp?
    private var digest: SHA256.Digest?
    private var saved: UInt64
    var scroll: CGFloat = 0
    var dirty: Bool { text.rev != saved }

    static let gb = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
    static func stamp(_ url: URL) -> Stamp? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path),
              let t = a[.modificationDate] as? Date, let s = a[.size] as? Int else { return nil }
        return Stamp(time: t, size: s)
    }
    static func markdown(_ url: URL) -> Bool { ["md", "markdown", "mdown", "txt", "text", ""].contains(url.pathExtension.lowercased()) }

    init(_ url: URL) throws {
        self.url = url
        disk = Self.stamp(url)
        guard disk != nil else { throw Failure.gone }
        text = Text()
        saved = 0
        try load()
    }
    private func load() throws {
        // 先记时间再读内容：读的途中被改了，下次核对就能发现
        let before = Self.stamp(url)
        var data = try Data(contentsOf: url)
        let sum = SHA256.hash(data: data)
        encoding = .utf8
        bom = Data()
        for (mark, enc) in [([0xef, 0xbb, 0xbf], String.Encoding.utf8), ([0xff, 0xfe], .utf16LittleEndian), ([0xfe, 0xff], .utf16BigEndian)] as [([UInt8], String.Encoding)]
        where data.starts(with: mark) {
            bom = Data(mark)
            encoding = enc
            data = Data(data.dropFirst(mark.count))
            break
        }
        let md = Self.markdown(url), lang = md ? 0 : Text.lang(url.pathExtension)
        if encoding != .utf8 {
            guard let s = String(data: data, encoding: encoding) else { throw Failure.binary }
            data = Data(s.utf8)
        } else if data.prefix(8192).contains(0) { throw Failure.binary }
        if let t = Text(data, markdown: md, lang: lang) { text = t }
        else if let s = String(data: data, encoding: Self.gb), let t = Text(Data(s.utf8), markdown: md, lang: lang) {
            encoding = Self.gb
            text = t
        } else { throw Failure.binary }
        disk = before
        digest = sum
        saved = text.rev
    }
    /// 磁盘上的内容和上次读写时不一样。只是修改时间变了、内容没变的不算。
    func changedOutside() -> Bool {
        guard let now = Self.stamp(url), now != disk else { return false }
        if let d = try? Data(contentsOf: url), SHA256.hash(data: d) == digest { disk = now; return false }
        return true
    }
    func reload() throws { try load() }
    private func encoded() -> Data {
        let d = text.utf8()
        guard encoding != .utf8 else { return bom + d }
        return bom + (String(decoding: d, as: UTF8.self).data(using: encoding) ?? d)
    }
    /// force 表示用户已经确认以当前内容为准。
    @discardableResult func save(force: Bool = false) throws -> Outcome {
        guard dirty || force else { return .clean }
        if !force, changedOutside() { return .conflict }
        let rev = text.rev
        let data = encoded()
        try Self.write(data, to: url)
        disk = Self.stamp(url)
        digest = SHA256.hash(data: data)
        saved = rev
        return .saved
    }
    /// 另存一份当前内容，不改变这份文稿本身。
    func saveCopy() throws -> URL {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HHmmss"
        let name = url.deletingPathExtension().lastPathComponent + L("（我的副本 ", " (my copy ") + f.string(from: Date()) + L("）", ")")
        let to = Library.free(url.deletingLastPathComponent(), name, url.pathExtension)
        try Self.write(encoded(), to: to)
        return to
    }
    func moved(to url: URL) { self.url = url; disk = Self.stamp(url) }

    /// 先写临时文件再原子替换，写到一半断电也不会损坏原文件；权限和标签等信息保留。
    static func write(_ data: Data, to target: URL) throws {
        let fm = FileManager.default, url = target.resolvingSymlinksInPath()
        guard fm.fileExists(atPath: url.path) else {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            return try data.write(to: url, options: .atomic)
        }
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".inspire-\(UUID().uuidString)")
        do {
            try data.write(to: tmp)
            _ = try fm.replaceItemAt(url, withItemAt: tmp)
        } catch {
            try? fm.removeItem(at: tmp)
            throw error
        }
    }
}

/// 文稿库：一个普通文件夹。
enum Library {
    final class Node {
        let url: URL, dir: Bool, modified: Date
        var children = [Node]()
        init(_ url: URL, dir: Bool, modified: Date) { self.url = url; self.dir = dir; self.modified = modified }
        var name: String { dir || !Document.markdown(url) ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent }
    }
    static var journal: String { L("手帐", "Journal") }
    static let journals = ["手帐", "Journal"]

    static func list(_ root: URL) -> [(path: String, dir: Bool, modified: Double)] {
        final class Sink { var v = [(path: String, dir: Bool, modified: Double)]() }
        let sink = Sink(), p = Array(root.path.utf8)
        insp_walk(p, p.count, Unmanaged.passUnretained(sink).toOpaque()) { ctx, s, n, dir, t in
            Unmanaged<Sink>.fromOpaque(ctx!).takeUnretainedValue().v.append((String(decoding: UnsafeBufferPointer(start: s, count: n), as: UTF8.self), dir, t))
        }
        return sink.v
    }
    static func tree(_ root: URL, _ list: [(path: String, dir: Bool, modified: Double)]) -> [Node] {
        let top = Node(root, dir: true, modified: .distantPast)
        var dirs = ["": top]
        for e in list.sorted(by: { $0.path.count < $1.path.count }) {
            let node = Node(root.appendingPathComponent(e.path, isDirectory: e.dir), dir: e.dir, modified: Date(timeIntervalSince1970: e.modified))
            if e.dir { dirs[e.path] = node }
            dirs[(e.path as NSString).deletingLastPathComponent]?.children.append(node)
        }
        for d in dirs.values {
            let journal = d.url.deletingLastPathComponent().path == root.path && journals.contains(d.url.lastPathComponent)
            d.children.sort { a, b in
                if a.dir != b.dir { return a.dir }
                if d === top, a.dir, journals.contains(a.name) != journals.contains(b.name) { return journals.contains(a.name) }
                let up = a.name.localizedStandardCompare(b.name) == .orderedAscending
                return journal ? !up : up // 手帐按日期倒序
            }
        }
        return top.children
    }
    /// 不重名的路径。
    static func free(_ dir: URL, _ name: String, _ ext: String) -> URL {
        let clean = safe(name)
        var k = 1
        while true {
            let base = dir.appendingPathComponent(k == 1 ? clean : "\(clean) \(k)")
            let u = ext.isEmpty ? base : base.appendingPathExtension(ext)
            if !FileManager.default.fileExists(atPath: u.path) { return u }
            k += 1
        }
    }
    static func safe(_ name: String) -> String {
        let s = name.replacingOccurrences(of: "/", with: "／").replacingOccurrences(of: ":", with: "：").replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        let t = String(s.drop { $0 == "." }.prefix(80))
        return t.isEmpty ? L("无标题", "Untitled") : t
    }
    static func rename(_ url: URL, _ name: String) throws -> URL {
        // 没写扩展名就沿用原来的
        let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
        let given = (name as NSString).pathExtension.lowercased(), old = url.pathExtension
        let keep = !isDir && !old.isEmpty && given != old.lowercased() && !(Text.lang(given) > 0 || ["md", "txt"].contains(given))
        let clean = safe(name) + (keep ? "." + old : "")
        let to = url.deletingLastPathComponent().appendingPathComponent(clean, isDirectory: isDir)
        if to.path == url.path { return url }
        // moveItem 遇到同名会报错，不会覆盖；只改大小写时是同一个文件，允许
        try FileManager.default.moveItem(at: url, to: to)
        return to
    }
    static func move(_ url: URL, into dir: URL) throws -> URL {
        if url.deletingLastPathComponent().path == dir.path { return url }
        let to = dir.appendingPathComponent(url.lastPathComponent)
        try FileManager.default.moveItem(at: url, to: to)
        return to
    }

    // —— 手帐 ——

    static func today(_ date: Date = Date(), in root: URL = Prefs.library) -> URL {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        let known = journals.map { root.appendingPathComponent($0, isDirectory: true) }.first { FileManager.default.fileExists(atPath: $0.path) }
        return (known ?? root.appendingPathComponent(journal, isDirectory: true)).appendingPathComponent(f.string(from: date) + ".md")
    }
    static func heading(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: Language.chinese ? "zh_CN" : "en_US")
        f.dateFormat = Language.chinese ? "yyyy年M月d日 EEEE" : "EEEE, MMMM d, yyyy"
        return "# " + f.string(from: date) + "\n"
    }
    /// 新建当天手帐（已有就不动）。
    static func ensureToday(_ date: Date = Date(), in root: URL = Prefs.library) throws -> URL {
        let url = today(date, in: root)
        if !FileManager.default.fileExists(atPath: url.path) { try Document.write(Data(heading(date).utf8), to: url) }
        return url
    }
    /// 把一条灵感写到文稿末尾。
    static func append(_ note: String, to doc: Document, _ date: Date = Date()) {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        let t = doc.text, n = t.length, tail = t.string(n - min(n, 2), n)
        let gap = n == 0 || tail == "\n\n" ? "" : tail.hasSuffix("\n") ? "\n" : "\n\n"
        let old = t.cursors, main = insp_sel_main(t.core)
        t.replace(n, n, gap + "### " + f.string(from: date) + "\n\n" + note.trimmingCharacters(in: .whitespacesAndNewlines) + "\n")
        t.select(old, main: main) // 正在别处编辑时光标不动
    }

    static let welcome = L("""
    # 欢迎

    这里的每一篇都是普通的 `.md` 文件，放在你自己的文件夹里。应用不联网，也没有账号。

    ## 随手记

    在任何应用里按 **⌥⌘N**，写完按 **⌘↩**，就收进当天的手帐。按 `esc` 先收起来，写了一半的内容会留着。

    ## 写作

    输入 Markdown 立刻看到效果，光标碰到哪里，哪里才显示符号。

    - [x] 点一下方框就能勾选
    - [ ] 选中文字再粘贴网址，会直接变成链接
    - [ ] 在表格里按 `Tab` 跳到下一格，最后一格再按会新增一行

    ## 多光标

    | 按键 | 作用 |
    |:--|:--|
    | ⇧⌘L | 把选区拆到每一行，光标停在各行行末，按 → 接着写 |
    | ⌘D | 选中下一处相同的词 |
    | ⌃⌘G | 选中全部相同的词 |
    | ⌃⇧↑ / ⌃⇧↓ | 向上或向下加一个光标 |
    | ⌥ 拖动 | 列选择 |
    | ⌃⌘↑ / ⌃⌘↓ | 整行上下移动 |

    ## 找东西

    - **⌘P** 按名字打开文稿，**⇧⌘F** 搜索全部内容，**⌘F** 在当前文稿里查找替换
    - **⌘/** 切换源码，**⌘\\\\** 收起侧栏

    """, """
    # Welcome

    Everything here is a plain `.md` file in a folder you own. The app never goes online and has no accounts.

    ## Quick notes

    Press **⌥⌘N** in any app, write, then press **⌘↩** to file the note in today's journal. `esc` hides the panel and keeps your draft.

    ## Writing

    Markdown renders as you type. Symbols appear only where the caret is.

    - [x] Click a box to tick it
    - [ ] Select text and paste a URL to make a link
    - [ ] Press `Tab` inside a table to move to the next cell

    ## Multiple carets

    | Keys | Action |
    |:--|:--|
    | ⇧⌘L | Put a caret at the end of every selected line; press → to keep typing |
    | ⌘D | Select the next match |
    | ⌃⌘G | Select every match |
    | ⌃⇧↑ / ⌃⇧↓ | Add a caret above or below |
    | ⌥ drag | Column selection |
    | ⌃⌘↑ / ⌃⌘↓ | Move lines |

    ## Finding things

    - **⌘P** opens a note by name, **⇧⌘F** searches everything, **⌘F** finds and replaces in this note
    - **⌘/** shows the source, **⌘\\\\** hides the sidebar

    """).replacingOccurrences(of: "\\\\", with: "\\")
}
