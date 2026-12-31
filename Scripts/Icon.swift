import AppKit

// 与 Seren 其他应用同一套做法：玫红渐变圆角底、白色圆头细线、一个淡粉圆点。
// 图形是一个输入光标加一个圆点，合起来是 inspire 的 i。
func rgb(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255)/255, green: CGFloat(hex >> 8 & 255)/255, blue: CGFloat(hex & 255)/255, alpha: 1)
}
for base in [16, 32, 128, 256, 512] {
    for factor in [1, 2] {
        let px = base * factor
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        let g = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current = g
        g.cgContext.scaleBy(x: CGFloat(px)/1024, y: CGFloat(px)/1024)
        // 渐变用纯色细条拼：系统渐变会掺抖动噪点，PNG 压不下去
        let stops = NSGradient(colorsAndLocations: (rgb(0xE16C94), 0), (rgb(0xD1244F), 0.55), (rgb(0xB91F46), 1))!
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: CGRect(x: 95, y: 95, width: 834, height: 834), xRadius: 190, yRadius: 190).addClip()
        let angle = -60 * CGFloat.pi / 180, reach = 834 / 2 * (abs(cos(angle)) + abs(sin(angle))), steps = 192
        let turn = NSAffineTransform()
        turn.translateX(by: 512, yBy: 512)
        turn.rotate(byRadians: angle)
        turn.concat()
        for i in 0..<steps {
            let w = 2 * reach / CGFloat(steps)
            stops.interpolatedColor(atLocation: (CGFloat(i) + 0.5) / CGFloat(steps)).setFill()
            CGRect(x: -reach + CGFloat(i) * w, y: -720, width: w + 2, height: 1440).fill()
        }
        NSGraphicsContext.restoreGraphicsState()

        let line: CGFloat = px <= 32 ? 78 : px <= 64 ? 62 : 48, dot: CGFloat = px <= 32 ? 56 : 44
        NSColor.white.setStroke()
        let p = NSBezierPath()
        p.move(to: CGPoint(x: 408, y: 588)); p.line(to: CGPoint(x: 512, y: 588)); p.line(to: CGPoint(x: 512, y: 296))
        p.move(to: CGPoint(x: 400, y: 296)); p.line(to: CGPoint(x: 624, y: 296))
        p.lineWidth = line
        p.lineCapStyle = .round
        p.lineJoinStyle = .round
        p.stroke()
        rgb(0xFFDBE6).setFill()
        NSBezierPath(ovalIn: CGRect(x: 512 - dot, y: 738 - dot, width: 2 * dot, height: 2 * dot)).fill()
        g.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "build/AppIcon.iconset/icon_\(base)x\(base)\(factor == 1 ? "" : "@2x").png"))
    }
}
