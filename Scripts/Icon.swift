import AppKit

// 应用图标「一笔成念」：手写的 i，笔画是记录，最后落下的亮点是灵感。
// 玫红渐变底和淡粉圆点与 Seren 其他应用一致。坐标按 1024 画布、y 向下。
// 32 点及以下用加粗、去掉投影和光晕的专用版。
func rgb(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255)/255, green: CGFloat(hex >> 8 & 255)/255, blue: CGFloat(hex & 255)/255, alpha: alpha)
}
func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
    CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
}
let both: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]

/// 系统图标用的连续圆角，比普通圆角过渡更柔和。
func plate(_ r: CGRect, _ radius: CGFloat) -> CGPath {
    let path = CGMutablePath()
    // 每个角从一条边走到下一条边，(a, b) 是离角点的距离：a 沿来边，b 沿去边
    let steps: [(CGFloat, CGFloat)] = [(1.08849, 0), (0.86841, 0), (0.63149, 0.07491), (0.37282, 0.16906), (0.16906, 0.37282),
                                       (0.07491, 0.63149), (0, 0.86841), (0, 1.08849), (0, 1.52866)]
    let corners: [(CGPoint, CGVector, CGVector)] = [
        (p(r.maxX, r.minY), CGVector(dx: -1, dy: 0), CGVector(dx: 0, dy: 1)), (p(r.maxX, r.maxY), CGVector(dx: 0, dy: -1), CGVector(dx: -1, dy: 0)),
        (p(r.minX, r.maxY), CGVector(dx: 1, dy: 0), CGVector(dx: 0, dy: -1)), (p(r.minX, r.minY), CGVector(dx: 0, dy: 1), CGVector(dx: 1, dy: 0))]
    path.move(to: p(r.minX + 1.52866 * radius, r.minY))
    for (c, from, to) in corners {
        let at = { (s: (CGFloat, CGFloat)) in p(c.x + (from.dx * s.0 + to.dx * s.1) * radius, c.y + (from.dy * s.0 + to.dy * s.1) * radius) }
        path.addLine(to: at((1.52866, 0)))
        for i in stride(from: 0, to: 9, by: 3) { path.addCurve(to: at(steps[i + 2]), control1: at(steps[i]), control2: at(steps[i + 1])) }
    }
    path.closeSubpath()
    return path
}

func draw(_ g: CGContext, small: Bool, scale: CGFloat) {
    let base = plate(CGRect(x: 100, y: 100, width: 824, height: 824), 186)
    g.saveGState()
    g.addPath(base)
    g.clip()
    g.drawLinearGradient(gradient([(0, rgb(0xE16C94)), (0.55, rgb(0xD1244F)), (1, rgb(0xB91F46))]), start: p(250, 90), end: p(760, 940), options: both)

    let rise = CGMutablePath(), fall = CGMutablePath()
    let line: CGFloat, dot: CGRect
    if small {
        rise.move(to: p(236, 672)); rise.addCurve(to: p(512, 430), control1: p(352, 656), control2: p(446, 566))
        fall.move(to: p(512, 430)); fall.addCurve(to: p(440, 664), control1: p(486, 510), control2: p(444, 590))
        fall.addCurve(to: p(594, 756), control1: p(436, 754), control2: p(512, 796)); fall.addCurve(to: p(790, 560), control1: p(676, 716), control2: p(742, 648))
        line = 122
        dot = CGRect(x: 504, y: 168, width: 164, height: 164)
    } else {
        rise.move(to: p(262, 668)); rise.addCurve(to: p(520, 420), control1: p(366, 652), control2: p(452, 566))
        fall.move(to: p(520, 420)); fall.addCurve(to: p(450, 662), control1: p(494, 500), control2: p(456, 590))
        fall.addCurve(to: p(588, 752), control1: p(444, 748), control2: p(512, 786)); fall.addCurve(to: p(778, 560), control1: p(668, 716), control2: p(730, 650))
        line = 92
        dot = CGRect(x: 526, y: 200, width: 124, height: 124)
        g.drawRadialGradient(gradient([(0, rgb(0xFFDBE6, 0.62)), (1, rgb(0xFFDBE6, 0))]), startCenter: p(588, 262), startRadius: 0, endCenter: p(588, 262), endRadius: 330, options: [])
    }
    // 投影不随画布缩放，要自己乘比例；填色前开一层，投影才按整个形状算
    func fill(_ shape: CGPath, shadow: Bool, _ paint: () -> Void) {
        g.saveGState()
        if shadow && !small { g.setShadow(offset: CGSize(width: 0, height: -16 * scale), blur: 32 * scale, color: rgb(0x7A0F2C, 0.34)) }
        g.beginTransparencyLayer(auxiliaryInfo: nil)
        g.addPath(shape)
        g.clip()
        paint()
        g.endTransparencyLayer()
        g.restoreGState()
    }
    let stroked = { (s: CGPath) in s.copy(strokingWithWidth: line, lineCap: .round, lineJoin: .round, miterLimit: 10) }
    fill(stroked(rise), shadow: false) {
        let end = small ? p(512, 430) : p(520, 420), start = small ? p(236, 672) : p(262, 668)
        g.drawLinearGradient(gradient([(0, rgb(0xFFFFFF)), (small ? 0.5 : 0.55, rgb(0xFFDBE6)), (1, rgb(0xEE9DB6))]), start: start, end: end, options: both)
    }
    fill(stroked(fall), shadow: true) {
        g.drawLinearGradient(gradient([(0, rgb(0xFFFFFF)), (0.6, rgb(small ? 0xFFFFFF : 0xFFF7FA)), (1, rgb(small ? 0xFFFFFF : 0xFFDBE6))]), start: p(500, 420), end: p(778, 700), options: both)
    }
    fill(CGPath(ellipseIn: dot, transform: nil), shadow: true) {
        g.drawRadialGradient(gradient([(0, rgb(0xFFFFFF)), (1, rgb(0xFFDBE6))]), startCenter: p(dot.midX - 18, dot.midY - 22), startRadius: 0,
                             endCenter: p(dot.midX - 18, dot.midY - 22), endRadius: small ? 180 : 110, options: both)
    }
    // 上亮下暗的一圈细边
    g.addPath(base.copy(strokingWithWidth: 8, lineCap: .butt, lineJoin: .round, miterLimit: 10))
    g.clip()
    g.drawLinearGradient(gradient([(0, rgb(0xFFFFFF, 0.5)), (0.35, rgb(0xFFFFFF, 0.06)), (1, rgb(0xFFFFFF, 0.16))]), start: p(512, 100), end: p(512, 924), options: both)
    g.restoreGState()
}

for base in [16, 32, 128, 256, 512] {
    for factor in [1, 2] {
        let px = base * factor, scale = CGFloat(px) / 1024
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        // 用浮点画布画，再自己取整到 8 位：直接画 8 位时系统会给渐变掺抖动噪点，PNG 压不下去
        let g = CGContext(data: nil, width: px, height: px, bitsPerComponent: 32, bytesPerRow: px * 16, space: space,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        g.translateBy(x: 0, y: CGFloat(px))
        g.scaleBy(x: scale, y: -scale)
        draw(g, small: base <= 32, scale: scale)
        let out = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: px * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let from = g.data!.bindMemory(to: Float.self, capacity: px * px * 4), to = out.data!.bindMemory(to: UInt8.self, capacity: px * px * 4)
        for i in 0..<px * px * 4 { to[i] = UInt8((min(max(from[i], 0), 1) * 255).rounded()) }
        let rep = NSBitmapImageRep(cgImage: out.makeImage()!)
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "build/AppIcon.iconset/icon_\(base)x\(base)\(factor == 1 ? "" : "@2x").png"))
    }
}
