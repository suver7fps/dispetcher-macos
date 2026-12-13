// Рисует иконку приложения: swift Icon/render.swift <вариант A3|A|B|C> <out.png> [размер]
import AppKit
import CoreGraphics

let args = CommandLine.arguments
let variant = args.count > 1 ? args[1] : "A"
let outPath = args.count > 2 ? args[2] : "icon.png"
let S = CGFloat(args.count > 3 ? Double(args[3])! : 1024)

let cs = CGColorSpaceCreateDeviceRGB()
let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0,
                    space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.scaleBy(x: S / 1024, y: S / 1024)   // рисуем в координатах 1024×1024, ось Y вверх

func rgb(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor { CGColor(red: r, green: g, blue: b, alpha: a) }
func hex(_ h: UInt32, _ a: Double = 1) -> CGColor {
    rgb(Double(h >> 16 & 0xff) / 255, Double(h >> 8 & 0xff) / 255, Double(h & 0xff) / 255, a)
}
func rounded(_ r: CGRect, _ radius: CGFloat) -> CGPath { CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil) }

func linear(_ path: CGPath, _ colors: [CGColor], from: CGPoint, to: CGPoint) {
    ctx.saveGState(); ctx.addPath(path); ctx.clip()
    let g = CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: nil)!
    ctx.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()
}
func fill(_ path: CGPath, _ c: CGColor) { ctx.addPath(path); ctx.setFillColor(c); ctx.fillPath() }
func stroke(_ path: CGPath, _ c: CGColor, _ w: CGFloat, cap: CGLineCap = .round) {
    ctx.addPath(path); ctx.setStrokeColor(c); ctx.setLineWidth(w); ctx.setLineCap(cap); ctx.setLineJoin(.round); ctx.strokePath()
}

// Подложка macOS: «сквиркл» 824×824 с тенью (сетка иконок Big Sur и новее).
let plate = CGRect(x: 100, y: 100, width: 824, height: 824)
let platePath = rounded(plate, 185)
func drawPlate(_ colors: [CGColor]) {
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: rgb(0, 0, 0, 0.35))
    fill(platePath, colors[0])
    ctx.restoreGState()
    linear(platePath, colors, from: CGPoint(x: 512, y: 924), to: CGPoint(x: 512, y: 100))
}

/// Линия графика «загрузки» внутри прямоугольника.
func chartPoints(in r: CGRect) -> [CGPoint] {
    let ys: [CGFloat] = [0.22, 0.30, 0.24, 0.42, 0.34, 0.62, 0.48, 0.86, 0.55, 0.40, 0.58, 0.46, 0.70]
    return ys.enumerated().map { i, y in
        CGPoint(x: r.minX + r.width * CGFloat(i) / CGFloat(ys.count - 1), y: r.minY + r.height * y)
    }
}
func linePath(_ pts: [CGPoint]) -> CGPath {
    let p = CGMutablePath(); p.addLines(between: pts); return p
}
func areaPath(_ pts: [CGPoint], bottom: CGFloat) -> CGPath {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: pts[0].x, y: bottom)); for pt in pts { p.addLine(to: pt) }
    p.addLine(to: CGPoint(x: pts.last!.x, y: bottom)); p.closeSubpath(); return p
}
func grid(in r: CGRect, cols: Int, rows: Int, _ c: CGColor, _ w: CGFloat) {
    let p = CGMutablePath()
    for i in 1..<cols { let x = r.minX + r.width * CGFloat(i) / CGFloat(cols); p.move(to: CGPoint(x: x, y: r.minY)); p.addLine(to: CGPoint(x: x, y: r.maxY)) }
    for i in 1..<rows { let y = r.minY + r.height * CGFloat(i) / CGFloat(rows); p.move(to: CGPoint(x: r.minX, y: y)); p.addLine(to: CGPoint(x: r.maxX, y: y)) }
    stroke(p, c, w, cap: .butt)
}

switch variant {
case "A3":
    // «Терминал»: вся иконка — чёрный экран с зелёной сеткой и светящимся графиком.
    drawPlate([hex(0x07120B), hex(0x07120B)])
    ctx.saveGState(); ctx.addPath(platePath); ctx.clip()
    let screen = CGRect(x: 100, y: 134, width: 824, height: 660)
    grid(in: screen, cols: 8, rows: 6, hex(0x1F7A3A, 0.6), 4.5)
    let pts = chartPoints(in: screen.insetBy(dx: 0, dy: 30))
    linear(areaPath(pts, bottom: 100), [hex(0x3DFF7A, 0.45), hex(0x3DFF7A, 0.04)],
           from: CGPoint(x: 0, y: screen.maxY), to: CGPoint(x: 0, y: 100))
    ctx.setShadow(offset: .zero, blur: 24, color: hex(0x3DFF7A, 0.9))
    stroke(linePath(pts), hex(0x5DFF8E), 23)
    ctx.restoreGState()
    stroke(rounded(plate.insetBy(dx: 3, dy: 3), 182), hex(0x1F7A3A), 6)

case "A":
    // Классика (Windows 7/10): тёмное окно-монитор с зелёным графиком на сетке.
    drawPlate([hex(0x2B3A55), hex(0x111827)])
    let win = CGRect(x: 190, y: 230, width: 644, height: 560)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: rgb(0, 0, 0, 0.45))
    fill(rounded(win, 46), hex(0xE5E9F0))
    ctx.restoreGState()
    linear(rounded(win, 46), [hex(0xF4F6FA), hex(0xC9D1DD)], from: CGPoint(x: 0, y: win.maxY), to: CGPoint(x: 0, y: win.minY))
    // три «кнопки» заголовка
    for (i, c) in [hex(0x9AA5B5), hex(0x9AA5B5), hex(0x9AA5B5)].enumerated() {
        fill(CGPath(ellipseIn: CGRect(x: 232 + CGFloat(i) * 46, y: 728, width: 26, height: 26), transform: nil), c)
    }
    let screen = CGRect(x: 226, y: 266, width: 572, height: 430)
    fill(rounded(screen, 22), hex(0x07120B))
    ctx.saveGState(); ctx.addPath(rounded(screen, 22)); ctx.clip()
    grid(in: screen, cols: 8, rows: 6, hex(0x1F7A3A, 0.55), 3)
    let pts = chartPoints(in: screen.insetBy(dx: 0, dy: 20))
    linear(areaPath(pts, bottom: screen.minY), [hex(0x3DFF7A, 0.45), hex(0x3DFF7A, 0.04)],
           from: CGPoint(x: 0, y: screen.maxY), to: CGPoint(x: 0, y: screen.minY))
    ctx.setShadow(offset: .zero, blur: 18, color: hex(0x3DFF7A, 0.9))
    stroke(linePath(pts), hex(0x5DFF8E), 14)
    ctx.restoreGState()

case "B":
    // Windows 11: светлая подложка, окно с сине-бирюзовым графиком загрузки.
    drawPlate([hex(0xFFFFFF), hex(0xDCE8F7)])
    let win = CGRect(x: 180, y: 230, width: 664, height: 540)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 34, color: hex(0x1B4A8A, 0.28))
    fill(rounded(win, 60), hex(0xFFFFFF))
    ctx.restoreGState()
    // полоса заголовка
    let bar = CGPath(rect: CGRect(x: win.minX, y: win.maxY - 110, width: win.width, height: 110), transform: nil)
    ctx.saveGState(); ctx.addPath(rounded(win, 60)); ctx.clip()
    linear(bar, [hex(0x2F80ED), hex(0x14B8C4)], from: CGPoint(x: win.minX, y: 0), to: CGPoint(x: win.maxX, y: 0))
    fill(CGPath(rect: CGRect(x: win.minX, y: win.maxY - 112, width: win.width, height: 4), transform: nil), hex(0xFFFFFF, 0.6))
    ctx.restoreGState()
    let chart = CGRect(x: 230, y: 280, width: 564, height: 330)
    grid(in: chart, cols: 6, rows: 4, hex(0x2F80ED, 0.12), 4)
    let pts = chartPoints(in: chart)
    linear(areaPath(pts, bottom: chart.minY), [hex(0x2F80ED, 0.35), hex(0x14B8C4, 0.05)],
           from: CGPoint(x: 0, y: chart.maxY), to: CGPoint(x: 0, y: chart.minY))
    ctx.saveGState(); ctx.addPath(linePath(pts)); ctx.setLineWidth(22); ctx.setLineCap(.round); ctx.setLineJoin(.round)
    ctx.replacePathWithStrokedPath(); ctx.clip()
    let g = CGGradient(colorsSpace: cs, colors: [hex(0x2F80ED), hex(0x14B8C4)] as CFArray, locations: nil)!
    ctx.drawLinearGradient(g, start: CGPoint(x: chart.minX, y: 0), end: CGPoint(x: chart.maxX, y: 0), options: [])
    ctx.restoreGState()

default:
    // «Пульс»: насыщенный градиент, белая линия загрузки и столбики под ней.
    drawPlate([hex(0x2F80ED), hex(0x0E9FA8)])
    // лёгкий блик сверху
    linear(platePath, [rgb(1, 1, 1, 0.18), rgb(1, 1, 1, 0)], from: CGPoint(x: 0, y: 924), to: CGPoint(x: 0, y: 620))
    let chart = CGRect(x: 200, y: 420, width: 624, height: 340)
    grid(in: chart.insetBy(dx: 0, dy: -20), cols: 6, rows: 4, rgb(1, 1, 1, 0.13), 4)
    let pts = chartPoints(in: chart)
    linear(areaPath(pts, bottom: chart.minY - 20), [rgb(1, 1, 1, 0.38), rgb(1, 1, 1, 0.02)],
           from: CGPoint(x: 0, y: chart.maxY), to: CGPoint(x: 0, y: chart.minY - 20))
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 16, color: rgb(0, 0, 0, 0.25))
    stroke(linePath(pts), rgb(1, 1, 1), 26)
    ctx.restoreGState()
    // столбики «ядер»
    let hs: [CGFloat] = [0.55, 0.85, 0.4, 0.7, 1.0, 0.6]
    for (i, h) in hs.enumerated() {
        let r = CGRect(x: 214 + CGFloat(i) * 104, y: 190, width: 76, height: 170 * h)
        fill(rounded(r, 20), rgb(1, 1, 1, 0.92))
    }
}

let img = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: img)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: outPath))
