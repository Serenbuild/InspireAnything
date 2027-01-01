// 片子里的界面都从这里来：sh film/tools/ui.sh。文稿、草稿、偏好都用临时的一份。
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let out = URL(fileURLWithPath: CommandLine.arguments[1]), lib = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true).resolvingSymlinksInPath()
let suite = "inspire-film-\(getpid())"
Prefs.store = UserDefaults(suiteName: suite)!
Language.forced = true
Prefs.library = lib
Capture.draft = lib.deletingLastPathComponent().appendingPathComponent("draft.md")
var meta = [String: Any]()
func spin(_ s: Double = 0.3) { RunLoop.main.run(until: Date(timeIntervalSinceNow: s)) }

/// 截下 view 里的 r（左上角为原点，单位是点）。
func shot(_ view: NSView, _ name: String, _ r: CGRect, _ scale: CGFloat) {
    view.layoutSubtreeIfNeeded()
    let b = view.bounds
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(b.width * scale), pixelsHigh: Int(b.height * scale), bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = b.size
    view.cacheDisplay(in: b, to: rep)
    let c = rep.cgImage!.cropping(to: CGRect(x: r.minX * scale, y: r.minY * scale, width: r.width * scale, height: r.height * scale))!
    try! NSBitmapImageRep(cgImage: c).representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name + ".png"))
}
func box(_ r: CGRect) -> [CGFloat] { [r.minX, r.minY, r.width, r.height].map { ($0 * 100).rounded() / 100 } }
func stage(_ size: CGSize) -> (NSWindow, EditorView) {
    let w = NSWindow(contentRect: CGRect(origin: CGPoint(x: -9000, y: -9000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    let (s, v) = EditorView.make()
    s.frame = CGRect(origin: .zero, size: size)
    s.hasVerticalScroller = false
    Theme.style(w)
    w.contentView!.addSubview(s)
    return (w, v)
}
final class Paper: NSView { override var isFlipped: Bool { true }; override func draw(_ r: NSRect) { Theme.ink.bg.setFill(); r.fill() } }

MainActor.assumeIsolated {
    let fm = FileManager.default
    try! fm.createDirectory(at: lib, withIntermediateDirectories: true)
    var cal = Calendar(identifier: .gregorian); cal.locale = Locale(identifier: "zh_CN")
    func day(_ h: Int, _ m: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 5, day: 8, hour: h, minute: m))! }
    let none = NSRange(location: NSNotFound, length: 0)

    // —— 速记窗 ——
    let cap = Capture()
    let card = cap.panel.contentView as! Capture.Card
    card.date = day(9, 41)
    func quick(_ name: String) {
        cap.editor.refresh()
        shot(card, name, card.bounds, 3)
        let c = cap.editor.caret(cap.editor.text.main.head)
        meta[name] = ["rect": box(card.bounds), "carets": [box(card.convert(c, from: cap.editor))]]
    }
    quick("quick-0")
    for (i, s) in ["周末", "去", "海边", "等", "日出"].enumerated() { cap.editor.insertText(s, replacementRange: none); quick("quick-\(i + 1)") }
    let idea = cap.editor.text.string

    // —— 手帐页：从收进来的那一句，一直写到最后 ——
    let url = try! Library.ensureToday(day(8, 20)), doc = try! Document(url)
    Library.append("给阳台的薄荷浇水。", to: doc, day(8, 20))
    try! doc.save(force: true)
    let size = CGSize(width: 664, height: 1500)
    let (win, v) = stage(size)
    let paper = Paper(frame: CGRect(origin: .zero, size: size))
    win.contentView!.addSubview(paper, positioned: .below, relativeTo: nil)
    v.inset = 36
    func page(_ name: String, _ top: CGFloat, _ bottom: CGFloat, carets: Bool = true, marks: [String: Int] = [:], scale: CGFloat = 3) {
        v.refresh(reveal: false); v.measure(); v.refresh(reveal: false)
        let r = CGRect(x: 0, y: top, width: size.width, height: bottom - top)
        v.subviews.forEach { $0.isHidden = true }    // 光标由片子画
        shot(win.contentView!, name, r, scale)
        var m: [String: Any] = ["rect": box(r), "carets": carets ? v.text.cursors.map { box(v.caret($0.head)) } : []]
        if !marks.isEmpty { m["marks"] = marks.mapValues { box(v.caret($0)) } }
        meta[name] = m
    }
    func lineY(_ s: String) -> CGFloat { let t = v.text.string as NSString; return v.y(v.text.line(of: t.range(of: s).location)) }
    func type(_ s: String) { v.insertText(s, replacementRange: none) }
    func enter() { v.run(Int(KNewline)) }
    v.show(Text(doc.text.utf8(), markdown: true, lang: 0)!, folder: lib)
    v.text.select(0, 0); let end0 = v.text.length; v.text.select(end0, end0)
    page("page-0", 0, 420, carets: false)
    Library.append(idea, to: doc, day(9, 41))
    try! doc.save(force: true)
    v.show(Text(doc.text.utf8(), markdown: true, lang: 0)!, folder: lib)
    var at = (v.text.string as NSString).range(of: idea).location
    v.text.select(at, at)
    page("page-1", 0, 420)
    meta["idea"] = box(CGRect(x: v.left, y: v.y(v.text.line(of: at)), width: v.caret(at + (idea as NSString).length).minX - v.left, height: v.caret(at).height))
    type("#"); page("head-1", 0, 420)
    type(" "); page("head-2", 0, 420, marks: ["text": at + 2])
    v.text.select(at + 2 + (idea as NSString).length, at + 2 + (idea as NSString).length); page("head-3", 0, 420)
    // 末尾已有一个换行，直接走到下一行
    v.text.select(v.text.length, v.text.length); page("head-4", 0, 420, marks: ["text": at + 2])
    for (i, c) in ["天亮前", "到", "沙滩，", "*", "*", "带够", "厚", "衣服", "*", "*", "，", "别睡", "过头。"].enumerated() { type(c); page("body-\(i)", 0, 420) }
    precondition(v.text.string.hasSuffix("天亮前到沙滩，**带够厚衣服**，别睡过头。"), v.text.string)
    let line = (v.text.string as NSString).range(of: "天亮前").location, open = line + 7, close = open + 2 + 5
    let tail = v.text.length
    for (i, o) in [tail, tail - 3, close + 2, close, close - 2, open + 2, open, open - 2].enumerated() {
        v.text.select(o, o)
        page("bold-\(i)", 260, 370, marks: ["a": open, "b": open + 2, "c": close, "d": close + 2, "e": tail, "s": line], scale: 6)
    }

    // —— 清单、表格、代码 ——
    v.text.select(tail, tail)
    enter(); enter()
    v.paste(from: { let p = NSPasteboard(name: .init("inspire-film")); p.clearContents(); p.setString("- [ ] 订一晚民宿\n- [ ] 查日出时间\n- [ ] 借三脚架\n\n| 班次 | 出发 | 到海边 |\n|:--|:--|:--|\n| 夜班大巴 | 02:40 | 04:10 |\n| 头班渡轮 | 04:30 |  |\n", forType: .string); return p }())
    let whole: (CGFloat, CGFloat) = (0, 1180)
    func find(_ s: String) -> Int { (v.text.string as NSString).range(of: s).location }
    func away() { v.text.select(0, 0) }
    away(); page("list-0", whole.0, whole.1, carets: false)
    meta["tasks"] = ["订一晚", "查日出", "借三脚"].map { s in box(CGRect(x: v.left, y: lineY(s), width: 30, height: v.look.line)) }
    for (i, s) in ["订一晚", "查日出"].enumerated() { let p = find(s); v.text.select(p, p); v.toggleTask(nil); away(); page("list-\(i + 1)", whole.0, whole.1, carets: false) }
    let cell = find("04:30 |") + 6
    v.text.select(cell - 1, cell - 1); page("table-0", whole.0, whole.1)
    v.run(Int(KTab)); page("table-1", whole.0, whole.1)
    type("05:00"); page("table-2", whole.0, whole.1)
    v.text.select(v.text.length, v.text.length)
    type("\n```js\n\n```\n")
    var code = find("```js\n") + 6
    for (i, s) in ["const 日出 = new Date('2026-05-10T05:12')", "\nconst 还有 = 日出 - Date.now() // 倒计时"].enumerated() {
        v.text.select(code, code); v.text.insert(s); code += (s as NSString).length
        page("code-\(i + 1)", whole.0, whole.1)
    }

    // —— 多光标 ——
    v.text.select(v.text.length, v.text.length)
    type("\n### 两个人去，都要双份\n\n- 相机\n- 外套\n- 水壶\n- 手电\n")
    let first = find("- 相机"), list = ["- 相机", "- 外套", "- 水壶", "- 手电"]
    let y0 = lineY("### 两个人去") - 90, y1 = lineY("- 手电") + 110
    away(); page("multi-0", whole.0, y1, carets: false)
    meta["multi"] = [y0, y1]
    v.forceCaret = true    // 选区用有焦点的颜色
    // 从最后一行往上选，松手时光标在每行行首，按 → 才看得出它们跑到行末
    let bottom = find(list[3]) + 4
    v.text.select(bottom, bottom); page("sel-0", y0, y1)
    for (i, s) in list.reversed().enumerated() { v.text.select(bottom, find(s) + 2); page("sel-\(i + 1)", y0, y1) }
    v.run(Int(KSplitLines)); page("split", y0, y1)
    v.doCommand(by: #selector(NSResponder.moveRight(_:))); page("ends", y0, y1)
    let pinyin = ["l", "li", "lia", "lian", "liang", "liang f", "liang fe", "liang fen"]
    type("，")
    page("ends-1", y0, y1)
    for (i, s) in pinyin.enumerated() { v.setMarkedText(s, selectedRange: NSRange(location: (s as NSString).length, length: 0), replacementRange: none); page("ime-\(i)", y0, y1) }
    type("两份"); page("done", y0, y1)
    v.forceCaret = false
    let final = v.text.string
    try! Document.write(Data(final.utf8), to: url)
    away(); page("whole", 0, 988, carets: false)

    // —— 一个月里写下的其他文稿 ——
    let notes: [(String, String)] = [
        ("旅行/旅行清单.md", "# 旅行清单\n\n- [x] 身份证\n- [x] 充电器\n- [ ] 防晒霜\n- [ ] 垃圾袋，把海滩带干净\n\n> 看日出要早到半小时。\n"),
        ("旅行/海边民宿.md", "# 海边民宿\n\n老板说推窗就能看到**日出**。\n\n- 两间房\n- 有早餐\n"),
        ("旅行/坐夜车.md", "# 坐夜车\n\n凌晨两点四十发车，靠窗。\n\n带颈枕，带耳塞。\n"),
        ("旅行/回程.md", "# 回程\n\n下午三点的船，别买太多贝壳。\n"),
        ("摄影/逆光.md", "# 逆光\n\n日出前二十分钟，天是紫的。\n\n| 光圈 | 快门 |\n|:--|:--|\n| f/8 | 1/60 |\n| f/11 | 1/30 |\n"),
        ("摄影/三脚架.md", "# 三脚架\n\n- 沙地要踩实\n- 海风大，挂个包压住\n"),
        ("摄影/胶片.md", "# 胶片\n\n还剩两卷，留给**日出**。\n"),
        ("摄影/选片.md", "# 选片\n\n1. 先删糊的\n2. 再删重复的\n3. 剩下的隔天再看\n"),
        ("读书/夜航.md", "# 夜航\n\n> 黑暗里飞久了，会想念日出。\n\n读到第三章。\n"),
        ("读书/海浪.md", "# 海浪\n\n一句话写六个人，慢慢读。\n"),
        ("读书/种子.md", "# 种子\n\n- 休眠不是死\n- 等的是温度\n"),
        ("读书/书单.md", "# 书单\n\n- [x] 夜航\n- [ ] 海浪\n- [ ] 种子\n- [ ] 星图\n"),
        ("厨房/番茄面.md", "# 番茄面\n\n1. 番茄去皮\n2. 炒出沙\n3. 加一勺糖\n"),
        ("厨房/面包.md", "# 面包\n\n| 材料 | 克 |\n|:--|:--|\n| 面粉 | 500 |\n| 水 | 340 |\n| 盐 | 10 |\n"),
        ("厨房/梅子酒.md", "# 梅子酒\n\n五月买青梅，`1 : 0.6 : 1`。\n\n三个月后再开。\n"),
        ("厨房/早餐.md", "# 早餐\n\n日出那天吃热粥。\n"),
        ("代码/倒计时.js", "// 离日出还有多久\nconst left = sunrise - Date.now()\nconst h = Math.floor(left / 36e5)\nconsole.log(`${h} 小时`)\n"),
        ("代码/整理照片.py", "import pathlib\n\nfor p in pathlib.Path('海边').glob('*.jpg'):\n    day = p.stat().st_mtime\n    print(day, p.name)\n"),
        ("代码/脚本备忘.md", "# 脚本备忘\n\n```sh\nls -t | head -20\n```\n\n先看再删。\n"),
        ("项目/周会.md", "# 周会\n\n- 改到两点\n- 先讲结论\n"),
        ("项目/三季度.md", "# 三季度\n\n只做==两件事==，做完再加。\n"),
        ("项目/访谈.md", "# 访谈\n\n问「上一次是什么时候」，\n\n不问「你会不会用」。\n"),
        ("项目/命名.md", "# 命名\n\n叫得出口，写得下来。\n"),
        ("随手/薄荷.md", "# 薄荷\n\n两天一次水，晒到太阳就长。\n"),
        ("随手/猫.md", "# 猫\n\n它也在等日出，其实是等早饭。\n"),
        ("随手/声音.md", "# 声音\n\n- 海浪\n- 水壶快开的时候\n- 翻书\n"),
        ("随手/路名.md", "# 路名\n\n海角路、灯塔巷、潮声里。\n"),
        ("随手/信.md", "# 信\n\n写给明年这个时候的自己。\n\n> 你去看日出了吗？\n"),
        ("随手/梦.md", "# 梦\n\n在水底走路，鞋是干的。\n"),
        ("随手/天气.md", "# 天气\n\n周日晴，微风，能看到日出。\n"),
        ("随手/开场白.md", "# 开场白\n\n先说结果，再说为什么。\n"),
        ("读书/摘抄.md", "# 摘抄\n\n> 灯塔不找船，它只是亮着。\n"),
        ("厨房/咖啡.md", "# 咖啡\n\n| 豆 | 水温 |\n|:--|:--|\n| 浅烘 | 93 |\n| 深烘 | 88 |\n"),
        ("摄影/延时.md", "# 延时\n\n日出前后各半小时，`5` 秒一张。\n"),
    ]
    let (w2, n) = stage(CGSize(width: 664, height: 760))
    let p2 = Paper(frame: CGRect(x: 0, y: 0, width: 664, height: 760))
    w2.contentView!.addSubview(p2, positioned: .below, relativeTo: nil)
    var wall = [[String: Any]]()
    for (i, (path, s)) in notes.enumerated() {
        let u = lib.appendingPathComponent(path)
        try! fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! Document.write(Data(s.utf8), to: u)
        try! fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_780_000_000 - Double(i) * 3600)], ofItemAtPath: u.path)
        let md = u.pathExtension == "md"
        n.show(Text(Data(s.utf8), markdown: md, lang: md ? 0 : Text.lang(u.pathExtension))!, folder: lib)
        n.text.select(n.text.length, n.text.length); n.refresh(reveal: false); n.measure(); n.refresh(reveal: false)
        shot(w2.contentView!, "note-\(i)", CGRect(x: 0, y: 0, width: 664, height: 460), 1.5)
        wall.append(["path": path, "hit": s.contains("日出")])
    }
    meta["wall"] = wall

    // —— 主窗口、搜索、四款皮肤 ——
    try! fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_777_000_000)], ofItemAtPath: url.path)
    let d = Desk(visible: false)
    App.shared.adopt(d)
    d.window.setContentSize(CGSize(width: 900, height: 600))
    spin()
    d.open(url)
    d.editor.text.select(0, 0); d.editor.refresh()
    spin()
    let root = d.window.contentView!
    for s in Skin.allCases { Theme.skin = s; spin(0.1); shot(root, "desk-\(s.rawValue)", root.bounds, 2.5) }
    Theme.skin = .rose; spin(0.1)
    func palette() -> Palette { root.subviews.compactMap { $0 as? Palette }.first! }
    func ask(_ name: String, _ q: String, full: Bool) {
        let p = palette(), f = p.subviews.compactMap { $0 as? Field }.first!
        if p.full != full { p.full = full }
        f.stringValue = q; p.search(); spin(0.5)
        d.window.makeFirstResponder(nil)
        let h = CGFloat(64 + max(1, min(p.items.count, 8)) * 44 + 12)
        let r = CGRect(x: 140, y: 84, width: 620, height: min(h, 480))
        shot(root, name, r, 3)
        meta[name] = ["rect": box(r), "caret": Draw.width(q, 16), "items": p.items.map { [$0.title, $0.detail] }]
    }
    d.palette(full: false)
    ask("find-0", "", full: false); ask("find-1", "旅", full: false); ask("find-2", "旅行", full: false)
    ask("search-0", "", full: true); ask("search-1", "日", full: true); ask("search-2", "日出", full: true)
    meta["raw"] = final
    try! JSONSerialization.data(withJSONObject: meta, options: [.sortedKeys, .prettyPrinted]).write(to: out.appendingPathComponent("meta.json"))
}
Prefs.store.removePersistentDomain(forName: suite)
print("界面素材", try! FileManager.default.contentsOfDirectory(atPath: out.path).count)
exit(0)
