import AppKit

/// 跟随皮肤重画的视图基类。
class Plate: NSView {
    var hover = false { didSet { if hover != oldValue { needsDisplay = true } } }
    var onClick: (() -> Void)?
    var tip: String? { didSet { toolTip = tip; setAccessibilityLabel(tip) } }
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { onClick == nil }
    override init(frame: NSRect) {
        super.init(frame: frame)
        for n in [Theme.changed, Language.changed] { NotificationCenter.default.addObserver(self, selector: #selector(themed), name: n, object: nil) }
    }
    required init?(coder: NSCoder) { nil }
    @objc func themed() { needsDisplay = true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        if onClick != nil { addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)) }
    }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { if onClick == nil { super.mouseDown(with: event) } }
    override func mouseUp(with event: NSEvent) { if let onClick, bounds.contains(convert(event.locationInWindow, from: nil)) { onClick() } }
    override func isAccessibilityElement() -> Bool { onClick != nil }
    override func accessibilityRole() -> NSAccessibility.Role? { onClick == nil ? .group : .button }
    override func accessibilityPerformPress() -> Bool { onClick?(); return onClick != nil }
}

/// 只有图标的小按钮。
final class IconButton: Plate {
    required init?(coder: NSCoder) { nil }
    var symbol: String { didSet { needsDisplay = true } }
    var on = false { didSet { needsDisplay = true } }
    init(_ symbol: String, _ tip: String, _ action: @escaping () -> Void) {
        self.symbol = symbol
        super.init(frame: CGRect(x: 0, y: 0, width: 30, height: 28))
        onClick = action
        self.tip = tip
        toolTip = tip
        setAccessibilityLabel(tip)
    }
    override func draw(_ dirtyRect: NSRect) {
        let ink = Theme.ink
        if hover || on { Draw.box(bounds, ink.tint.blended(withFraction: 0.4, of: ink.soft)!, 8) }
        Draw.symbol(symbol, bounds, on ? ink.accent : hover ? ink.text : ink.quiet, 13.5)
    }
}

/// 图标加文字的一行，侧栏里用。
final class RowButton: Plate {
    required init?(coder: NSCoder) { nil }
    var symbol: String, title: () -> String, hint: String
    var on = false { didSet { needsDisplay = true } }
    init(_ symbol: String, _ title: @escaping () -> String, _ hint: String = "", _ action: @escaping () -> Void) {
        self.symbol = symbol; self.title = title; self.hint = hint
        super.init(frame: .zero)
        onClick = action
        setAccessibilityLabel(title())
    }
    override func themed() { super.themed(); setAccessibilityLabel(title()) }
    override func draw(_ dirtyRect: NSRect) {
        let ink = Theme.ink
        if hover || on { Draw.box(bounds, on ? ink.soft : ink.tint, 9) }
        let c = on ? ink.accent : ink.text
        Draw.symbol(symbol, CGRect(x: 8, y: 0, width: 22, height: bounds.height), on ? ink.accent : ink.quiet, 13)
        Draw.text(title(), 37, bounds.midY, 13, c, on ? .semibold : .regular, width: bounds.width - 84)
        Draw.text(hint, bounds.width - 10, bounds.midY, 11, ink.quiet.withAlphaComponent(0.7), width: 60, right: true)
    }
}

/// 文字按钮：主按钮实心强调色，次按钮描边。
final class TextButton: Plate {
    required init?(coder: NSCoder) { nil }
    var title: () -> String, primary: Bool
    init(_ title: @escaping () -> String, primary: Bool = false, _ action: @escaping () -> Void) {
        self.title = title; self.primary = primary
        super.init(frame: .zero)
        onClick = action
        setAccessibilityLabel(title())
        frame.size = CGSize(width: ceil(Draw.width(title(), 12.5, .medium)) + 28, height: 28)
    }
    override func draw(_ dirtyRect: NSRect) {
        let ink = Theme.ink, r = bounds.insetBy(dx: 0.5, dy: 0.5)
        if primary { Draw.box(r, ink.accent.withAlphaComponent(hover ? 0.88 : 1), 8) }
        else { Draw.box(r, hover ? ink.tint : ink.side, 8); Draw.box(r, ink.rule, 8, stroke: 1) }
        let w = ceil(Draw.width(title(), 12.5, .medium))
        Draw.text(title(), bounds.midX - w / 2, bounds.midY, 12.5, primary ? ink.onAccent : ink.text, .medium)
    }
}

/// 分段开关。
final class Segment: Plate {
    required init?(coder: NSCoder) { nil }
    let items: () -> [String]
    var index: Int { didSet { needsDisplay = true } }
    var pick: (Int) -> Void
    init(_ items: @escaping () -> [String], _ index: Int, _ pick: @escaping (Int) -> Void) {
        self.items = items; self.index = index; self.pick = pick
        super.init(frame: .zero)
        onClick = {}
        frame.size = CGSize(width: widths.reduce(0, +) + 6, height: 28)
    }
    private var widths: [CGFloat] { items().map { ceil(Draw.width($0, 12.5, .medium)) + 24 } }
    override func draw(_ dirtyRect: NSRect) {
        let ink = Theme.ink, r = bounds.insetBy(dx: 0.5, dy: 0.5)
        Draw.box(r, ink.side, r.height / 2)
        Draw.box(r, ink.rule, r.height / 2, stroke: 1)
        var x: CGFloat = 3
        for (i, t) in items().enumerated() {
            let w = widths[i], c = CGRect(x: x, y: 3, width: w, height: bounds.height - 6)
            if i == index { Draw.box(c, ink.accent, c.height / 2) }
            Draw.text(t, c.minX + 12, bounds.midY, 12.5, i == index ? ink.onAccent : ink.quiet, .medium)
            x += w
        }
    }
    override func mouseUp(with event: NSEvent) {
        var x = convert(event.locationInWindow, from: nil).x - 3
        for (i, w) in widths.enumerated() { if x >= 0, x < w { choose(i); return }; x -= w }
    }
    func choose(_ i: Int) { index = i; pick(i) }
    override func accessibilityRole() -> NSAccessibility.Role? { .radioGroup }
    override func accessibilityValue() -> Any? { items()[index] }
    override func accessibilityPerformPress() -> Bool { choose((index + 1) % items().count); return true }
}

/// 开关。
final class Switch: Plate {
    required init?(coder: NSCoder) { nil }
    var on: Bool { didSet { needsDisplay = true } }
    init(_ on: Bool, _ label: String, _ change: @escaping (Bool) -> Bool) {
        self.on = on
        super.init(frame: CGRect(x: 0, y: 0, width: 38, height: 22))
        setAccessibilityLabel(label)
        onClick = { [unowned self] in self.on = change(!self.on) }
    }
    override func draw(_ dirtyRect: NSRect) {
        let ink = Theme.ink, k = bounds.height - 4
        Draw.box(bounds, on ? ink.accent : ink.rule, bounds.height / 2)
        Draw.box(CGRect(x: on ? bounds.maxX - k - 2 : 2, y: 2, width: k, height: k), on ? ink.onAccent : .white, k / 2)
    }
    override func accessibilityRole() -> NSAccessibility.Role? { .checkBox }
    override func accessibilityValue() -> Any? { on ? 1 : 0 }
}

/// 无边框输入框，配色跟随皮肤。
final class Field: NSTextField {
    var hint: () -> String = { "" }
    init(_ hint: @escaping () -> String, size: CGFloat = 13) {
        super.init(frame: .zero)
        self.hint = hint
        isBordered = false
        drawsBackground = false
        focusRingType = .none
        font = Draw.font(size)
        cell?.usesSingleLineMode = true
        cell?.isScrollable = true
        themed()
        for n in [Theme.changed, Language.changed] { NotificationCenter.default.addObserver(self, selector: #selector(themed), name: n, object: nil) }
    }
    required init?(coder: NSCoder) { nil }
    @objc private func themed() {
        textColor = Theme.ink.text
        placeholderAttributedString = NSAttributedString(string: hint(), attributes: [.foregroundColor: Theme.ink.quiet.withAlphaComponent(0.7), .font: font!])
        setAccessibilityLabel(hint())
    }
    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        (currentEditor() as? NSTextView)?.insertionPointColor = Theme.ink.accent
        return ok
    }
}

/// 品牌图形：手写的 i，一笔写到底，最后落下一点。与 Scripts/Icon.swift 是同一个字形。
enum Mark {
    static func draw(_ r: CGRect, _ stroke: NSColor, _ dot: NSColor, flipped: Bool, weight: CGFloat = 1) {
        // 字形按 1024 画布、y 向下描述，取中间 784 见方的一块铺满 r
        let k = r.width / 784
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + (x - 120) * k, y: flipped ? r.minY + (y - 120) * k : r.maxY - (y - 120) * k) }
        let path = NSBezierPath()
        path.move(to: p(250, 690))
        path.curve(to: p(512, 436), controlPoint1: p(370, 660), controlPoint2: p(450, 570))
        path.curve(to: p(440, 676), controlPoint1: p(480, 530), controlPoint2: p(440, 600))
        path.curve(to: p(604, 756), controlPoint1: p(440, 760), controlPoint2: p(520, 800))
        path.curve(to: p(790, 560), controlPoint1: p(690, 712), controlPoint2: p(742, 650))
        path.lineWidth = 92 * k * weight
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        stroke.setStroke()
        path.stroke()
        let c = p(584, 238), d = 72 * k * (1 + (weight - 1) / 2)
        Draw.box(CGRect(x: c.x - d, y: c.y - d, width: 2 * d, height: 2 * d), dot, d)
    }
}

/// 自检时代替用户作答。
var answer: ((String) -> Int)?

func alert(_ title: String, _ body: String, _ buttons: [String], in window: NSWindow?, _ done: @escaping (Int) -> Void = { _ in }) {
    if let answer { return done(answer(title)) }
    let a = NSAlert()
    a.messageText = title
    a.informativeText = body
    buttons.forEach { a.addButton(withTitle: $0) }
    let back = { (r: NSApplication.ModalResponse) in done(r.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue) }
    if let window, window.isVisible { a.beginSheetModal(for: window, completionHandler: back) } else { back(a.runModal()) }
}
