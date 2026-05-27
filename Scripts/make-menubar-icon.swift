#!/usr/bin/env swift
// Build a "logo cut out of a filled disk" template menu-bar icon.
//
//   1. Render the source PNG onto a 64x64 transparent canvas.
//   2. Classify pixels into a "logo mask" (the colored foreground).
//   3. Build a circular disk mask covering most of the canvas.
//   4. Output: solid black + alpha where the disk is set AND the logo mask is
//      not. Everything else is fully transparent.
//
// macOS template image rendering then tints the black to white on the dark
// menu bar — so visually you see a white disk with the Y + sound waves
// punched through to the menu bar background.

import AppKit
import Foundation

let src = NSString(string: "~/Desktop/bloomreach_minimal_icon_094af54f19094783aeb94f3dfb05bd18.png").expandingTildeInPath
let dstPath = "Resources/MenuBarIcon.png"

guard let srcImage = NSImage(contentsOfFile: src) else {
    FileHandle.standardError.write(Data("ERROR: cannot load \(src)\n".utf8))
    exit(1)
}

let side = 64
guard let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: side, pixelsHigh: side,
    bitsPerSample: 8, samplesPerPixel: 4,
    hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0, bitsPerPixel: 0
) else { exit(1) }

// Render source filling the canvas. The source's own white margin acts as
// natural padding so the logo doesn't crowd the circle's edge.
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
NSColor.clear.setFill()
NSRect(x: 0, y: 0, width: side, height: side).fill()
srcImage.draw(in: NSRect(x: 0, y: 0, width: side, height: side),
              from: NSRect(origin: .zero, size: srcImage.size),
              operation: .sourceOver,
              fraction: 1.0)
NSGraphicsContext.restoreGraphicsState()

guard let data = bitmap.bitmapData else { exit(1) }
let bytesPerRow = bitmap.bytesPerRow
let bpp = bitmap.bitsPerPixel / 8

// Pass 1: foreground mask — the colored logo strokes.
var logoMask = [Bool](repeating: false, count: side * side)
for y in 0..<side {
    for x in 0..<side {
        let p = data + y * bytesPerRow + x * bpp
        let r = Int(p[0]), g = Int(p[1]), b = Int(p[2])
        let alpha = Int(p[3])
        let lum = (r * 299 + g * 587 + b * 114) / 1_000
        if alpha > 30 && lum < 235 {
            logoMask[y * side + x] = true
        }
    }
}

// Pass 2: dilate the logo mask once so the punched-out negative space is
// chunky enough to read at 19pt.
func dilate(_ m: [Bool]) -> [Bool] {
    var out = m
    for y in 0..<side {
        for x in 0..<side {
            if m[y * side + x] { continue }
            outer: for dy in -1...1 {
                for dx in -1...1 {
                    let nx = x + dx, ny = y + dy
                    if nx < 0 || nx >= side || ny < 0 || ny >= side { continue }
                    if m[ny * side + nx] {
                        out[y * side + x] = true
                        break outer
                    }
                }
            }
        }
    }
    return out
}
logoMask = dilate(logoMask)

// Pass 3: disk mask. The disk covers the canvas with a 1.5px margin so the
// circle has a visible edge and isn't clipped by the bitmap bounds.
let cx = Double(side) / 2.0 - 0.5
let cy = Double(side) / 2.0 - 0.5
let radius = Double(side) / 2.0 - 1.5
var diskMask = [Bool](repeating: false, count: side * side)
for y in 0..<side {
    for x in 0..<side {
        let dx = Double(x) - cx
        let dy = Double(y) - cy
        if dx * dx + dy * dy <= radius * radius {
            diskMask[y * side + x] = true
        }
    }
}

// Pass 4: write final pixels.
//   in disk AND NOT in logo  → solid black (= white on the menu bar)
//   everywhere else          → transparent
for y in 0..<side {
    for x in 0..<side {
        let p = data + y * bytesPerRow + x * bpp
        let inDisk = diskMask[y * side + x]
        let inLogo = logoMask[y * side + x]
        if inDisk && !inLogo {
            p[0] = 0; p[1] = 0; p[2] = 0; p[3] = 255
        } else {
            p[0] = 0; p[1] = 0; p[2] = 0; p[3] = 0
        }
    }
}

guard let png = bitmap.representation(using: .png, properties: [:]) else { exit(1) }
try png.write(to: URL(fileURLWithPath: dstPath))
print("wrote \(dstPath) (\(side)x\(side), \(png.count) bytes, disk-cutout style)")
