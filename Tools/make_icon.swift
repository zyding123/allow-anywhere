#!/usr/bin/env swift
// Draws the 1024x1024 app icon used to build AppIcon.icns.
// Usage: swift Tools/make_icon.swift <output.png>

import AppKit

let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"
let size: CGFloat = 1024

guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: Int(size),
    pixelsHigh: Int(size),
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
) else { fatalError("Unable to allocate bitmap") }
rep.size = NSSize(width: size, height: size)

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
guard let ctx = NSGraphicsContext.current?.cgContext else {
    fatalError("No graphics context")
}
ctx.clear(CGRect(x: 0, y: 0, width: size, height: size))
ctx.setShouldAntialias(true)

// macOS icon grid: content squircle is 824x824 inside a 1024 canvas.
let inset: CGFloat = 100
let rect = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let shape = NSBezierPath(roundedRect: rect, xRadius: 185, yRadius: 185)

// Drop shadow
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.30)
shadow.shadowBlurRadius = 38
shadow.shadowOffset = NSSize(width: 0, height: -16)
NSGraphicsContext.saveGraphicsState()
shadow.set()
NSColor.black.setFill()
shape.fill()
NSGraphicsContext.restoreGraphicsState()

// Gradient fill: teal -> blue
let top = NSColor(srgbRed: 0.20, green: 0.84, blue: 0.69, alpha: 1)
let bottom = NSColor(srgbRed: 0.05, green: 0.42, blue: 0.95, alpha: 1)
if let gradient = NSGradient(colors: [top, bottom]) {
    gradient.draw(in: shape, angle: -90)
}

// Soft top highlight
NSGraphicsContext.saveGraphicsState()
shape.addClip()
let highlight = NSBezierPath(ovalIn: NSRect(x: -180, y: 400, width: 1384, height: 920))
NSColor.white.withAlphaComponent(0.15).setFill()
highlight.fill()
NSGraphicsContext.restoreGraphicsState()

// Subtle border
NSColor.white.withAlphaComponent(0.22).setStroke()
shape.lineWidth = 6
shape.stroke()

// MARK: Shield with checkmark (drawn as vector so it stays crisp at every size)

let cx: CGFloat = size / 2
let shieldWidth: CGFloat = 430
let shieldHeight: CGFloat = 560
let topY: CGFloat = 806
let halfW = shieldWidth / 2

let shield = NSBezierPath()
shield.move(to: NSPoint(x: cx, y: topY))
shield.curve(to: NSPoint(x: cx + halfW, y: topY - 58),
             controlPoint1: NSPoint(x: cx + shieldWidth * 0.17, y: topY - 16),
             controlPoint2: NSPoint(x: cx + shieldWidth * 0.34, y: topY - 42))
shield.line(to: NSPoint(x: cx + halfW, y: topY - shieldHeight * 0.50))
shield.curve(to: NSPoint(x: cx, y: topY - shieldHeight),
             controlPoint1: NSPoint(x: cx + halfW, y: topY - shieldHeight * 0.79),
             controlPoint2: NSPoint(x: cx + shieldWidth * 0.21, y: topY - shieldHeight * 0.96))
shield.curve(to: NSPoint(x: cx - halfW, y: topY - shieldHeight * 0.50),
             controlPoint1: NSPoint(x: cx - shieldWidth * 0.21, y: topY - shieldHeight * 0.96),
             controlPoint2: NSPoint(x: cx - halfW, y: topY - shieldHeight * 0.79))
shield.line(to: NSPoint(x: cx - halfW, y: topY - 58))
shield.curve(to: NSPoint(x: cx, y: topY),
             controlPoint1: NSPoint(x: cx - shieldWidth * 0.34, y: topY - 42),
             controlPoint2: NSPoint(x: cx - shieldWidth * 0.17, y: topY - 16))
shield.close()

// Glassy white fill
NSGraphicsContext.saveGraphicsState()
let symShadow = NSShadow()
symShadow.shadowColor = NSColor.black.withAlphaComponent(0.20)
symShadow.shadowBlurRadius = 22
symShadow.shadowOffset = NSSize(width: 0, height: -10)
symShadow.set()
NSColor.white.withAlphaComponent(0.22).setFill()
shield.fill()
NSGraphicsContext.restoreGraphicsState()

// White outline
NSColor.white.setStroke()
shield.lineWidth = 30
shield.lineJoinStyle = .round
shield.stroke()

// Checkmark
let check = NSBezierPath()
check.move(to: NSPoint(x: cx - 96, y: topY - shieldHeight * 0.50))
check.line(to: NSPoint(x: cx - 26, y: topY - shieldHeight * 0.64))
check.line(to: NSPoint(x: cx + 104, y: topY - shieldHeight * 0.38))
check.lineWidth = 46
check.lineCapStyle = .round
check.lineJoinStyle = .round
NSGraphicsContext.saveGraphicsState()
let checkShadow = NSShadow()
checkShadow.shadowColor = NSColor.black.withAlphaComponent(0.18)
checkShadow.shadowBlurRadius = 12
checkShadow.shadowOffset = NSSize(width: 0, height: -6)
checkShadow.set()
NSColor.white.setStroke()
check.stroke()
NSGraphicsContext.restoreGraphicsState()

NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else {
    fatalError("Unable to encode PNG")
}
try png.write(to: URL(fileURLWithPath: outPath))
print("wrote \(outPath)")
