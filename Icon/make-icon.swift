// Peeko 아이콘을 그린다: swift Icon/make-icon.swift <출력.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func rgb(_ hex: Int, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
}
func gradient(_ c: [CGColor]) -> CGGradient { CGGradient(colorsSpace: space, colors: c as CFArray, locations: nil)! }

/// 1024 기준 좌표로 그린다. 작은 크기에서는 선을 굵게 해 모양을 살린다.
func draw(_ ctx: CGContext, pixels: Int) {
    ctx.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    let zoom = CGFloat(pixels) / 1024
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: body, cornerWidth: 190, cornerHeight: 190, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * zoom), blur: 26 * zoom, color: rgb(0x27276B, 0.35))
    ctx.addPath(shape); ctx.setFillColor(rgb(0x7B80F5)); ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(shape); ctx.clip()
    ctx.drawLinearGradient(gradient([rgb(0xA974F7), rgb(0x7B78F6), rgb(0x3F8CF7)]),
                           start: CGPoint(x: 140, y: 924), end: CGPoint(x: 884, y: 100), options: [])
    ctx.drawRadialGradient(gradient([rgb(0xFFFFFF, 0.45), rgb(0xFFFFFF, 0)]),
                           startCenter: CGPoint(x: 330, y: 850), startRadius: 0,
                           endCenter: CGPoint(x: 330, y: 850), endRadius: 560, options: [])
    ctx.restoreGState()

    // 캡처 모서리
    let small = pixels <= 32
    let a: CGFloat = 262, b: CGFloat = 762, arm: CGFloat = small ? 135 : 118, r: CGFloat = 78
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -5 * zoom), blur: 14 * zoom, color: rgb(0x2C2A7D, 0.28))
    ctx.setStrokeColor(rgb(0xFFFFFF)); ctx.setLineWidth(small ? 72 : 50); ctx.setLineCap(.round)
    for (x, y, sx, sy) in [(a, a, 1, 1), (b, a, -1, 1), (a, b, 1, -1), (b, b, -1, -1)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
        ctx.move(to: CGPoint(x: x, y: y + sy * arm))
        ctx.addArc(tangent1End: CGPoint(x: x, y: y), tangent2End: CGPoint(x: x + sx * r, y: y), radius: r)
        ctx.addLine(to: CGPoint(x: x + sx * arm, y: y))
    }
    ctx.strokePath()
    ctx.restoreGState()

    // 오른쪽 위를 살짝 엿보는 눈
    let ball = CGRect(x: 512 - 150, y: 512 - 150, width: 300, height: 300).insetBy(dx: small ? -12 : 0, dy: small ? -12 : 0)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12 * zoom), blur: 34 * zoom, color: rgb(0x2C2A7D, 0.38))
    ctx.setFillColor(rgb(0xF4F2FF)); ctx.fillEllipse(in: ball)
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addEllipse(in: ball); ctx.clip()
    ctx.drawLinearGradient(gradient([rgb(0xFFFFFF), rgb(0xD5DEFF)]), start: CGPoint(x: 440, y: 662), end: CGPoint(x: 580, y: 362), options: [])
    ctx.restoreGState()
    let pupil: CGFloat = small ? 172 : 150
    ctx.setFillColor(rgb(0x2B2A6B)); ctx.fillEllipse(in: CGRect(x: 552 - pupil / 2, y: 550 - pupil / 2, width: pupil, height: pupil))
    if !small { ctx.setFillColor(rgb(0xFFFFFF)); ctx.fillEllipse(in: CGRect(x: 562, y: 566, width: 46, height: 46)) }
}

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let n = size * scale
        let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        draw(ctx, pixels: n)
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name))
    }
}
