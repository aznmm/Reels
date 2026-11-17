// Puts screenshots side by side, each scaled to a given height: swift scripts/sheet.swift out.png 600 a.png b.png ...
import AppKit
let a = CommandLine.arguments
let out = a[1], h = CGFloat(Double(a[2])!)
let imgs = a.dropFirst(3).compactMap { NSImage(contentsOfFile: $0) }
let ws = imgs.map { h * $0.size.width / $0.size.height }
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(ws.reduce(0, +)) + 8 * imgs.count, pixelsHigh: Int(h), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSColor.gray.setFill(); NSRect(x: 0, y: 0, width: rep.pixelsWide, height: rep.pixelsHigh).fill()
var x: CGFloat = 0
for (i, img) in imgs.enumerated() { img.draw(in: NSRect(x: x, y: 0, width: ws[i], height: h)); x += ws[i] + 8 }
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
