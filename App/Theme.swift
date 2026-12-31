import AppKit

/// 与 CaptureAnything、TransToAny 同一套外观：四款皮肤、语义色名和尺寸。
struct Ink {
    let bg, side, text, quiet, rule, accent, tint, coral, hover, success, onAccent, soft: NSColor
    /// 代码里类型名和函数名的颜色，其余类别取自上面的语义色。
    let type, call: NSColor
    /// 代码块底色
    var code: NSColor { side }
    var select: NSColor { soft }

    func token(_ kind: Int) -> NSColor {
        switch kind {
        case 1: return accent
        case 2: return type
        case 3: return success
        case 4, 7: return coral
        case 5: return quiet.withAlphaComponent(0.8)
        case 6: return call
        case 8, 9: return type
        default: return text
        }
    }
}

func rgb(_ c: Int) -> NSColor {
    NSColor(srgbRed: CGFloat((c >> 16) & 255) / 255, green: CGFloat((c >> 8) & 255) / 255, blue: CGFloat(c & 255) / 255, alpha: 1)
}

enum Skin: String, CaseIterable {
    case rose, parasol, monochrome, pine
    var title: String {
        switch self {
        case .rose: return L("玫瑰轻语", "Rose Whisper")
        case .parasol: return L("晴光漫野", "Fields of Light")
        case .monochrome: return L("月下墨影", "Moonlit Ink")
        case .pine: return L("松林清泉", "Pine Spring")
        }
    }
    static let rosy = Ink(bg: rgb(0xfff7fa), side: rgb(0xfffbfc), text: rgb(0x39252e), quiet: rgb(0x916d7d), rule: rgb(0xe8d4dd),
                          accent: rgb(0xd1244f), tint: rgb(0xfff0f5), coral: rgb(0xc2603e), hover: rgb(0xfff1f6), success: rgb(0x178b69),
                          onAccent: .white, soft: rgb(0xf9dce7), type: rgb(0x8a4fb0), call: rgb(0x2f6fa8))
    static let sunny = Ink(bg: rgb(0xf2f8f9), side: rgb(0xfefdf9), text: rgb(0x263039), quiet: rgb(0x4c5b66), rule: rgb(0xd6dee4),
                           accent: rgb(0x35728e), tint: rgb(0xe5f3fa), coral: rgb(0xb7534b), hover: rgb(0xf2f9fd), success: rgb(0x4f5e39),
                           onAccent: .white, soft: rgb(0xcde7f5), type: rgb(0x7a5a9c), call: rgb(0x9a6a1f))
    static let green = Ink(bg: rgb(0xffffff), side: rgb(0xf9fbfa), text: rgb(0x20332d), quiet: rgb(0x63756e), rule: rgb(0xe1ebe6),
                           accent: rgb(0x16745c), tint: rgb(0xe5f5ee), coral: rgb(0xba534c), hover: rgb(0xf1f8f5), success: rgb(0x5d7a1f),
                           onAccent: .white, soft: rgb(0xc5e8dc), type: rgb(0x6b5aa8), call: rgb(0x2c6f9e))
    static let night = Ink(bg: rgb(0x09090b), side: rgb(0x18181b), text: rgb(0xe9e9ec), quiet: rgb(0x9d9da8), rule: rgb(0x3f3f46),
                           accent: rgb(0xfafafa), tint: rgb(0x27272a), coral: rgb(0xfb8a7a), hover: rgb(0x27272a), success: rgb(0x34d399),
                           onAccent: rgb(0x18181b), soft: rgb(0x3f3f46), type: rgb(0xc4a7f0), call: rgb(0x8cc4f5))
    var ink: Ink {
        switch self {
        case .rose: return Self.rosy
        case .parasol: return Self.sunny
        case .pine: return Self.green
        case .monochrome: return Self.night
        }
    }
}

enum Theme {
    static let changed = Notification.Name("InspireThemeChanged")
    static var skin: Skin = Skin(rawValue: Prefs.store.string(forKey: "skin") ?? "") ?? .rose {
        didSet {
            Prefs.store.set(skin.rawValue, forKey: "skin")
            NotificationCenter.default.post(name: changed, object: nil)
        }
    }
    static var ink: Ink { skin.ink }
    static func style(_ window: NSWindow) {
        window.appearance = NSAppearance(named: skin == .monochrome ? .darkAqua : .aqua)
        window.backgroundColor = ink.bg
    }
}

/// 界面里用到的少量绘制原语。
enum Draw {
    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont { .systemFont(ofSize: size, weight: weight) }
    static func box(_ rect: CGRect, _ color: NSColor, _ radius: CGFloat = 0, stroke: CGFloat = 0) {
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        color.set()
        if stroke > 0 { path.lineWidth = stroke; path.stroke() } else { path.fill() }
    }
    static func width(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font(size, weight)]).width
    }
    /// 在翻转坐标里按垂直中线排字。right 为 true 时 x 是右边界。
    static func text(_ text: String, _ x: CGFloat, _ center: CGFloat, _ size: CGFloat, _ color: NSColor,
                     _ weight: NSFont.Weight = .regular, width limit: CGFloat = 999, right: Bool = false) {
        guard !text.isEmpty, limit > 0 else { return }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [.font: font(size, weight), .foregroundColor: color, .paragraphStyle: style]
        let measured = (text as NSString).size(withAttributes: attributes)
        let w = min(limit, ceil(measured.width))
        (text as NSString).draw(in: CGRect(x: right ? x - w : x, y: center - measured.height / 2, width: w, height: measured.height), withAttributes: attributes)
    }
    static func line(_ points: [CGPoint], _ color: NSColor, _ width: CGFloat = 1.6) {
        let path = NSBezierPath()
        path.move(to: points[0])
        for p in points.dropFirst() { path.line(to: p) }
        color.setStroke()
        path.lineWidth = width
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.stroke()
    }
    /// 在翻转坐标里画一排 CoreText 文字。翻转整个画布而不是文字矩阵，否则斜体会往左倒。
    static func glyphs(_ line: CTLine, _ c: CGContext, _ x: CGFloat, _ base: CGFloat) {
        c.saveGState()
        c.translateBy(x: x, y: base)
        c.scaleBy(x: 1, y: -1)
        c.textMatrix = .identity
        c.textPosition = .zero
        CTLineDraw(line, c)
        c.restoreGState()
    }
    static func symbol(_ name: String, _ rect: CGRect, _ color: NSColor, _ size: CGFloat = 13, _ weight: NSFont.Weight = .regular) {
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: weight).applying(.init(paletteColors: [color]))
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return }
        let s = image.size
        image.draw(in: CGRect(x: rect.midX - s.width / 2, y: rect.midY - s.height / 2, width: s.width, height: s.height),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}
