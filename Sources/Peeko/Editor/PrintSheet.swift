import AppKit

/// 이미지를 종이에 놓는다. 작은 것은 키우지 않고, 긴 스크롤 캡처는 읽을 수 있는 크기로 여러 장에 나눈다.
final class PrintSheet: NSView {
    static let margin: CGFloat = 28
    /// 종이마다 놓을 이미지의 세로 구간(위에서부터의 비율)과, 종이 위의 크기.
    struct Plan: Equatable { var scale: CGFloat, cuts: [ClosedRange<CGFloat>] }

    private let image: CGImage, size: CGSize
    private lazy var busy = Self.rows(image)
    private var plan = Plan(scale: 1, cuts: [0...1]), room = CGSize(width: 1, height: 1)

    init(_ image: CGImage, scale: CGFloat) {
        self.image = image; size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }

    static func operation(_ image: CGImage, scale: CGFloat, title: String, info: NSPrintInfo = .shared) -> NSPrintOperation {
        let info = info.copy() as! NSPrintInfo, v = PrintSheet(image, scale: scale)
        info.topMargin = margin; info.bottomMargin = margin; info.leftMargin = margin; info.rightMargin = margin
        info.isHorizontallyCentered = false; info.isVerticallyCentered = false
        // 세운 종이에 다 들어가지 않는 넓은 이미지는 종이도 눕힌다.
        let narrow = min(info.paperSize.width, info.paperSize.height)
        info.orientation = v.size.width > v.size.height && v.size.width > narrow - margin * 2 ? .landscape : .portrait
        v.lay(info)
        let op = NSPrintOperation(view: v, printInfo: info)
        op.jobTitle = title; op.printPanel.options = [.showsCopies, .showsPageRange, .showsPaperSize, .showsOrientation, .showsPreview]
        return op
    }

    /// 한 장에 들어가면 가운데에 놓는다. 조금 길면 줄이고, 많이 길면 폭에 맞춰 나눈다.
    static func plan(_ size: CGSize, _ room: CGSize, _ busy: [Double]) -> Plan {
        let k = min(1, room.width / size.width)
        if size.height * k <= room.height * 1.35 { return Plan(scale: min(k, room.height / size.height), cuts: [0...1]) }
        let page = room.height / (size.height * k)
        var out: [ClosedRange<CGFloat>] = [], at: CGFloat = 0
        while at + page < 1 - 1e-6 { let end = quiet(at + page * 0.82, at + page, busy); out.append(at...end); at = end }
        return Plan(scale: k, cuts: out + [at...1])
    }
    /// 글이나 그림이 가장 적은 줄. 비슷하면 아래쪽을 골라 종이를 채운다.
    private static func quiet(_ from: CGFloat, _ to: CGFloat, _ busy: [Double]) -> CGFloat {
        let n = CGFloat(busy.count), a = Int((from * n).rounded(.up)), b = min(busy.count - 1, Int(to * n))
        guard a <= b, let least = busy[a...b].min(), let i = (a...b).last(where: { busy[$0] <= least + 0.4 }) else { return to }
        return min(to, max(from, (CGFloat(i) + 0.5) / n))
    }
    /// 줄마다 비어 있지 않은 정도. 옆 점과의 차이로 글을, 가장 밝은 점과 어두운 점의 차이로 부드러운 그림을 알아본다.
    static func rows(_ image: CGImage) -> [Double] {
        let w = min(400, image.width), h = min(8000, image.height)
        var px = [UInt8](repeating: 255, count: w * h)
        px.withUnsafeMutableBytes { b in
            guard let c = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return (0..<h).map { y in
            let line = px[y * w..<(y + 1) * w]
            var s = 0; for x in line.indices.dropFirst() { s += abs(Int(line[x]) - Int(line[x - 1])) }
            return Double(s) / Double(w) + Double(line.max()! - line.min()!) * 0.1
        }
    }

    // MARK: 종이

    /// 인쇄 창에서 용지나 방향을 바꾸면 다시 놓는다.
    private func lay(_ info: NSPrintInfo) {
        room = CGSize(width: max(1, info.paperSize.width - info.leftMargin - info.rightMargin), height: max(1, info.paperSize.height - info.topMargin - info.bottomMargin))
        plan = Self.plan(size, room, busy)
        setFrameSize(CGSize(width: room.width, height: room.height * CGFloat(plan.cuts.count)))
    }
    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        if let info = NSPrintOperation.current?.printInfo { lay(info) }
        range.pointee = NSRange(location: 1, length: plan.cuts.count); return true
    }
    override func rectForPage(_ page: Int) -> NSRect { CGRect(x: 0, y: room.height * CGFloat(page - 1), width: room.width, height: room.height) }
    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.current?.imageInterpolation = .high
        for (i, c) in plan.cuts.enumerated() {
            let page = rectForPage(i + 1); guard page.intersects(dirtyRect) else { continue }
            let top = (c.lowerBound * CGFloat(image.height)).rounded(), end = (c.upperBound * CGFloat(image.height)).rounded()
            guard let part = image.cropping(to: CGRect(x: 0, y: top, width: CGFloat(image.width), height: end - top)) else { continue }
            let w = size.width * plan.scale, h = size.height * plan.scale * (c.upperBound - c.lowerBound)
            let r = CGRect(x: page.midX - w / 2, y: plan.cuts.count == 1 ? page.midY - h / 2 : page.minY, width: w, height: h)
            NSImage(cgImage: part, size: r.size).draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }
}
