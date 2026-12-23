// Draws the PerfLimiter app icon (1024 px PNG). Usage: swift make-icon.swift out.png
import AppKit
let size = 1024.0
let img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()
let rect = NSRect(x: 100, y: 100, width: 824, height: 824)
let path = NSBezierPath(roundedRect: rect, xRadius: 185, yRadius: 185)
NSGradient(colors: [NSColor(red: 0.09, green: 0.50, blue: 0.53, alpha: 1), NSColor(red: 0.04, green: 0.24, blue: 0.26, alpha: 1)])!
    .draw(in: path, angle: -45)
// gauge arc
let c = NSPoint(x: 512, y: 470)
let track = NSBezierPath(); track.appendArc(withCenter: c, radius: 270, startAngle: 200, endAngle: -20, clockwise: true)
track.lineWidth = 64; track.lineCapStyle = .round
NSColor.white.withAlphaComponent(0.25).setStroke(); track.stroke()
let fill = NSBezierPath(); fill.appendArc(withCenter: c, radius: 270, startAngle: 200, endAngle: 95, clockwise: true)
fill.lineWidth = 64; fill.lineCapStyle = .round
NSColor(red: 0.91, green: 0.56, blue: 0.33, alpha: 1).setStroke(); fill.stroke()
// needle
let needle = NSBezierPath(); needle.move(to: c)
let a = 125.0 * Double.pi / 180
needle.line(to: NSPoint(x: c.x + 220 * cos(a), y: c.y + 220 * sin(a)))
needle.lineWidth = 34; needle.lineCapStyle = .round
NSColor.white.setStroke(); needle.stroke()
NSColor.white.setFill(); NSBezierPath(ovalIn: NSRect(x: c.x - 48, y: c.y - 48, width: 96, height: 96)).fill()
img.unlockFocus()
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
