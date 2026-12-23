// Run from the repository root: swift tools/ios-app-icon.swift
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let context = CGContext(data: nil, width: size, height: size,
                        bitsPerComponent: 8, bytesPerRow: size * 4,
                        space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
func color(_ hex: UInt32) -> CGColor {
    CGColor(colorSpace: space, components: [
        CGFloat((hex >> 16) & 255) / 255,
        CGFloat((hex >> 8) & 255) / 255,
        CGFloat(hex & 255) / 255,
        1
    ])!
}
func radians(_ degrees: CGFloat) -> CGFloat { degrees * .pi / 180 }

let centre = CGPoint(x: 512, y: 512)
let radius: CGFloat = 304
// Tide’s base, inhale, and warm contrast colours mirror the split dial.
let base = color(0x123D43)
context.setFillColor(base)
context.fill(CGRect(x: 0, y: 0, width: size, height: size))
context.setLineWidth(82)
context.setLineCap(.butt)

func arc(_ from: CGFloat, _ to: CGFloat, _ tint: UInt32) {
    context.beginPath()
    context.addArc(center: centre, radius: radius, startAngle: radians(from),
                   endAngle: radians(to), clockwise: false)
    context.setStrokeColor(color(tint))
    context.strokePath()
}

// Two breaks remain legible after downsampling to Home Screen size.
arc(93, 267, 0xD0E7D6)
arc(-87, 87, 0xFFDF92)

// The pacer dot sits on the arc. Its knockout keeps it distinct at small sizes.
let angle = radians(119)
let dot = CGPoint(x: centre.x + radius * cos(angle), y: centre.y + radius * sin(angle))
func disk(_ diameter: CGFloat, _ fill: CGColor) {
    context.setFillColor(fill)
    context.fillEllipse(in: CGRect(x: dot.x - diameter / 2, y: dot.y - diameter / 2,
                                   width: diameter, height: diameter))
}
disk(146, base)
disk(108, color(0xFFFFFF))

let url = URL(fileURLWithPath: "App/Assets.xcassets/AppIcon.appiconset/AppIcon.png")
guard let image = context.makeImage(),
      let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
else { fatalError("Could not create the iOS AppIcon asset") }
CGImageDestinationAddImage(destination, image, nil)
guard CGImageDestinationFinalize(destination) else { fatalError("Could not write the iOS AppIcon asset") }
