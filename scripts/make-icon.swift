// Renders Resources/AppIcon.icns: swift scripts/make-icon.swift
import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let iconset = FileManager.default.temporaryDirectory.appending(path: "AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func render(_ size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(size)
    // macOS icon grid: 824/1024 body, 185/1024 corner radius.
    let body = NSRect(x: s * 100 / 1024, y: s * 100 / 1024, width: s * 824 / 1024, height: s * 824 / 1024)
    let shape = NSBezierPath(roundedRect: body, xRadius: s * 185 / 1024, yRadius: s * 185 / 1024)
    NSGradient(colors: [NSColor(srgbRed: 0.98, green: 0.45, blue: 0.24, alpha: 1),
                        NSColor(srgbRed: 0.55, green: 0.16, blue: 0.62, alpha: 1),
                        NSColor(srgbRed: 0.10, green: 0.12, blue: 0.35, alpha: 1)])!
        .draw(in: shape, angle: -70)
    // A wave of "motion" across the screen.
    NSColor.white.withAlphaComponent(0.18).setFill()
    let wave = NSBezierPath()
    wave.move(to: NSPoint(x: body.minX, y: body.minY + body.height * 0.30))
    wave.curve(to: NSPoint(x: body.maxX, y: body.minY + body.height * 0.42),
               controlPoint1: NSPoint(x: body.minX + body.width * 0.35, y: body.minY + body.height * 0.55),
               controlPoint2: NSPoint(x: body.minX + body.width * 0.65, y: body.minY + body.height * 0.12))
    wave.line(to: NSPoint(x: body.maxX, y: body.minY))
    wave.line(to: NSPoint(x: body.minX, y: body.minY))
    wave.close()
    NSGraphicsContext.current?.saveGraphicsState()
    shape.addClip()
    wave.fill()
    NSGraphicsContext.current?.restoreGraphicsState()
    let config = NSImage.SymbolConfiguration(pointSize: s * 0.34, weight: .semibold)
        .applying(.init(paletteColors: [.white]))
    if let symbol = NSImage(systemSymbolName: "play.fill", accessibilityDescription: nil)?.withSymbolConfiguration(config) {
        let r = NSRect(x: body.midX - symbol.size.width / 2 + s * 0.02, y: body.midY - symbol.size.height / 2 + s * 0.04,
                       width: symbol.size.width, height: symbol.size.height)
        symbol.draw(in: r)
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    try render(base).write(to: iconset.appending(path: "icon_\(base)x\(base).png"))
    try render(base * 2).write(to: iconset.appending(path: "icon_\(base)x\(base)@2x.png"))
}
let output = root.appending(path: "Resources/AppIcon.icns")
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset.path, "-o", output.path]
try task.run()
task.waitUntilExit()
print(task.terminationStatus == 0 ? "Wrote \(output.path)" : "iconutil failed")
