#!/usr/bin/env swift
// Renders a placeholder Yappy icon at every macOS-required size into
// AppIcon.iconset/. Run from project root, then iconutil packs it to .icns.
//
// Replace this script with a fancier render or substitute your own PNGs at the
// matching filenames in AppIcon.iconset/ to swap the icon — the rest of the
// build is icon-agnostic.

import AppKit
import Foundation

let outDir = URL(fileURLWithPath: "AppIcon.iconset", isDirectory: true)
try? FileManager.default.removeItem(at: outDir)
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

// (filename, pixel size)
let sizes: [(String, CGFloat)] = [
    ("icon_16x16.png",        16),
    ("icon_16x16@2x.png",     32),
    ("icon_32x32.png",        32),
    ("icon_32x32@2x.png",     64),
    ("icon_128x128.png",     128),
    ("icon_128x128@2x.png",  256),
    ("icon_256x256.png",     256),
    ("icon_256x256@2x.png",  512),
    ("icon_512x512.png",     512),
    ("icon_512x512@2x.png", 1024)
]

func makeIcon(side: CGFloat) -> Data? {
    let img = NSImage(size: NSSize(width: side, height: side))
    img.lockFocus()

    // Rounded square background — record-button red with vertical gradient.
    let rect = NSRect(x: 0, y: 0, width: side, height: side)
    let radius = side * 0.22
    let bg = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    let gradient = NSGradient(colors: [
        NSColor(red: 0.96, green: 0.36, blue: 0.42, alpha: 1.0),
        NSColor(red: 0.78, green: 0.18, blue: 0.24, alpha: 1.0)
    ])!
    gradient.draw(in: bg, angle: -90)

    // Subtle inner highlight ring.
    let ringInset = side * 0.06
    let ring = NSBezierPath(
        roundedRect: rect.insetBy(dx: ringInset, dy: ringInset),
        xRadius: radius - ringInset,
        yRadius: radius - ringInset
    )
    NSColor(white: 1.0, alpha: 0.10).setStroke()
    ring.lineWidth = max(1, side * 0.012)
    ring.stroke()

    // Microphone glyph in white, centered.
    let pointSize = side * 0.55
    let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold, scale: .large)
    if let raw = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: nil),
       let symbol = raw.withSymbolConfiguration(config) {
        let symSize = symbol.size
        let symRect = NSRect(
            x: (side - symSize.width) / 2.0,
            y: (side - symSize.height) / 2.0,
            width: symSize.width,
            height: symSize.height
        )
        // Draw the symbol, then mask it to white using sourceAtop.
        symbol.draw(in: symRect)
        NSColor.white.set()
        let bp = NSBezierPath(rect: symRect)
        bp.fill(.sourceAtop)
    }

    img.unlockFocus()

    guard let tiff = img.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff) else { return nil }
    return rep.representation(using: .png, properties: [:])
}

extension NSBezierPath {
    func fill(_ op: NSCompositingOperation) {
        NSGraphicsContext.current?.compositingOperation = op
        self.fill()
        NSGraphicsContext.current?.compositingOperation = .sourceOver
    }
}

for (name, side) in sizes {
    guard let data = makeIcon(side: side) else {
        FileHandle.standardError.write(Data("FAILED: \(name)\n".utf8))
        continue
    }
    let url = outDir.appendingPathComponent(name)
    try data.write(to: url)
    print("wrote \(name) (\(Int(side))x\(Int(side)), \(data.count) bytes)")
}

print("Done. Pack with:  iconutil -c icns AppIcon.iconset -o Resources/AppIcon.icns")
