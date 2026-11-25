import AppKit
import Foundation

let destination = CommandLine.arguments[1]
let size = 1024
let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: size,
    pixelsHigh: size,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
)!
let context = NSGraphicsContext(bitmapImageRep: bitmap)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = context
context.imageInterpolation = .high

let bounds = NSRect(x: 0, y: 0, width: size, height: size)
NSColor(calibratedRed: 0.055, green: 0.065, blue: 0.12, alpha: 1).setFill()
bounds.fill()

let tileBounds = bounds.insetBy(dx: 52, dy: 52)
let tile = NSBezierPath(roundedRect: tileBounds, xRadius: 218, yRadius: 218)
NSGradient(colors: [
    NSColor(calibratedRed: 0.36, green: 0.44, blue: 1.0, alpha: 1),
    NSColor(calibratedRed: 0.37, green: 0.23, blue: 0.83, alpha: 1)
])!.draw(in: tile, angle: 135)

let mark = NSBezierPath()
mark.lineWidth = 76
mark.lineCapStyle = .round
mark.lineJoinStyle = .round
mark.move(to: NSPoint(x: 250, y: 665))
mark.line(to: NSPoint(x: 365, y: 390))
mark.line(to: NSPoint(x: 510, y: 650))
mark.line(to: NSPoint(x: 655, y: 390))
mark.line(to: NSPoint(x: 775, y: 665))
NSColor.white.withAlphaComponent(0.98).setStroke()
mark.stroke()

context.flushGraphics()
NSGraphicsContext.restoreGraphicsState()

let data = bitmap.representation(using: .png, properties: [:])!
try data.write(to: URL(fileURLWithPath: destination))
