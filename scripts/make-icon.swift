import AppKit

let size = NSSize(width: 1024, height: 1024)
let image = NSImage(size: size)
image.lockFocus()
let background = NSBezierPath(roundedRect: NSRect(x: 32, y: 32, width: 960, height: 960), xRadius: 220, yRadius: 220)
NSGradient(starting: NSColor(srgbRed: 0.40, green: 0.37, blue: 0.92, alpha: 1), ending: NSColor(srgbRed: 0.23, green: 0.26, blue: 0.73, alpha: 1))!.draw(in: background, angle: -45)
let rotation = NSAffineTransform(); rotation.translateX(by: 512, yBy: 512)
rotation.rotate(byDegrees: 42); rotation.translateX(by: -512, yBy: -512); rotation.concat()
let capsule = NSBezierPath(roundedRect: NSRect(x: 224, y: 354, width: 576, height: 316), xRadius: 158, yRadius: 158)
NSColor.white.setFill(); capsule.fill()
NSGraphicsContext.saveGraphicsState(); capsule.addClip()
NSColor(srgbRed: 0.72, green: 0.75, blue: 1, alpha: 1).setFill()
NSBezierPath(rect: NSRect(x: 512, y: 340, width: 310, height: 350)).fill()
NSGraphicsContext.restoreGraphicsState()
NSColor.white.withAlphaComponent(0.9).setStroke(); capsule.lineWidth = 16; capsule.stroke()
image.unlockFocus()
let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
