// Renders OCR test pictures (terminal, source code, prose) at 2x, like a Retina capture.
import AppKit
func render(_ lines: [String], font: NSFont, fg: NSColor, bg: NSColor, to path: String) {
    let s: CGFloat = 2, lh = font.pointSize * 1.45
    let w = 820.0, h = Double(lines.count) * Double(lh) + 40
    let ctx = CGContext(data: nil, width: Int(w * s), height: Int(h * s), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: s, y: s)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    bg.setFill(); NSRect(x: 0, y: 0, width: w, height: h).fill()
    for (i, l) in lines.enumerated() {
        (l as NSString).draw(at: NSPoint(x: 20, y: h - 20 - Double(lh) * Double(i + 1)), withAttributes: [.font: font, .foregroundColor: fg])
    }
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}
let dir = CommandLine.arguments[1]
render(["$ ls -la ~/Projects/snip-tool", "drwxr-xr-x  12 alex  staff   384 Nov  8 18:43 .", "-rw-r--r--   1 alex  staff  1024 Nov  8 18:41 config.json",
        "$ grep -rn \"TODO:\" src/ | wc -l", "      42", "$ export PATH=/usr/local/bin:$PATH && echo $HOME"],
       font: .monospacedSystemFont(ofSize: 14, weight: .regular), fg: NSColor(white: 0.9, alpha: 1), bg: NSColor(white: 0.1, alpha: 1), to: dir + "/terminal.png")
render(["func parse(_ input: String) -> [Int] {", "    guard !input.isEmpty else { return [] }", "    return input.split(separator: \",\").compactMap { Int($0) }", "}", "", "let url = URL(fileURLWithPath: \"/tmp/data_v2.csv\")"],
       font: .monospacedSystemFont(ofSize: 14, weight: .regular), fg: NSColor(white: 0.1, alpha: 1), bg: .white, to: dir + "/code.png")
render(["The quick brown fox jumps over the lazy dog.", "Prices rose 3.5% in Q3 (see report #42); totals: $1,299.99!", "Email: jane.doe@example.com, phone +1 (555) 010-2030."],
       font: .systemFont(ofSize: 15), fg: NSColor(white: 0.1, alpha: 1), bg: NSColor(white: 0.98, alpha: 1), to: dir + "/prose.png")
print("ok")
