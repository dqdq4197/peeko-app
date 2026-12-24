// 소개 영상용 화면을 때마다 그려 png로 남긴다: swiftc frames.swift -o frames; ./frames roastery.html 폴더 1280 800 14 2,5,8,11
// 누르고 0.7초 동안만 60장씩 그리고, 나머지는 바뀌지 않으므로 한 장씩만 남긴다. 파일 이름이 때(1/60초)다.
import WebKit
let a = CommandLine.arguments, W = Double(a[3])!, H = Double(a[4])!, end = Int(Double(a[5])! * 60), taps = a[6].split(separator: ",").map { Double($0)! }
let app = NSApplication.shared; app.setActivationPolicy(.prohibited)
let w = WKWebView(frame: NSRect(x: 0, y: 0, width: W, height: H))
func moving(_ f: Int) -> Bool {
    let t = Double(f) / 60
    return taps.contains { t >= $0 && t < $0 + 0.7 } || (t > 10.1 && t < 10.7)
}
var due: [Int] = (0..<end).filter { $0 % 60 == 0 || moving($0) }
func next() {
    guard !due.isEmpty else { exit(0) }
    let f = due.removeFirst()
    w.callAsyncJavaScript("show(t); await new Promise(r => setTimeout(r, 12)); return 1", arguments: ["t": Double(f) / 60], in: nil, in: .page) { _ in
        let c = WKSnapshotConfiguration(); c.snapshotWidth = NSNumber(value: W); c.afterScreenUpdates = true
        w.takeSnapshot(with: c) { i, e in
            guard let i else { print(e!); exit(1) }
            try! NSBitmapImageRep(data: i.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[2] + String(format: "/%05d.png", f))); next()
        }
    }
}
final class D: NSObject, WKNavigationDelegate { func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
    w.evaluateJavaScript("show(9);JSON.stringify([...document.querySelectorAll('.cd h2 span i, tr, .act, .dr span')].map(e=>{const r=e.getBoundingClientRect();return [e.innerText.slice(0,9),r.x+r.width/2|0,r.y+r.height/2|0]}))") { r, _ in print(r ?? ""); next() } } }
let d = D(); w.navigationDelegate = d; w.loadFileURL(URL(fileURLWithPath: a[1]), allowingReadAccessTo: URL(fileURLWithPath: a[1]).deletingLastPathComponent()); app.run()
