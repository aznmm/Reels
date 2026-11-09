// Usage: swift scripts/contact-sheet.swift out.png a.png b.png c.png d.png  → 2x2 grid, 1920x1080, labelled
import AppKit
let args = CommandLine.arguments.dropFirst()
let out = args.first!, files = Array(args.dropFirst())
let W = 1920.0, H = 1080.0, cols = 2.0, rows = ceil(Double(files.count) / cols)
let cw = W / cols, ch = H / 2
let img = NSImage(size: NSSize(width: W, height: ch * rows))
img.lockFocus()
NSColor.black.setFill(); NSRect(x: 0, y: 0, width: W, height: ch * rows).fill()
for (i, f) in files.enumerated() {
    guard let src = NSImage(contentsOfFile: f) else { continue }
    let x = Double(i % 2) * cw, y = ch * rows - Double(i / 2 + 1) * ch
    src.draw(in: NSRect(x: x + 4, y: y + 4, width: cw - 8, height: ch - 8))
    let name = (f as NSString).lastPathComponent
    (name as NSString).draw(at: NSPoint(x: x + 12, y: y + 12), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 22), .foregroundColor: NSColor.yellow, .backgroundColor: NSColor.black])
}
img.unlockFocus()
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .jpeg, properties: [.compressionFactor: 0.7])!.write(to: URL(fileURLWithPath: out))
