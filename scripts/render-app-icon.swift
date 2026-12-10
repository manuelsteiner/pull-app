import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// From the repository root, compile this file together with Native/PullMark.swift
// using xcrun swiftc, then run the resulting executable.
@main
struct RenderAppIcon {
    @MainActor
    static func main() {
        // The default icon carries its own black background.
        // The dark rendition uses the system's dark backing behind the same mark.
        render("Pull-Default.png", background: 0x000000)
        render("Pull-Dark.png", background: nil)
        render("Pull.png", background: 0x000000)
    }

    @MainActor
    private static func render(_ filename: String, background: Int?) {
        let side = 1024
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let alpha: CGImageAlphaInfo = background == nil ? .premultipliedLast : .noneSkipLast
        let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: alpha.rawValue
        )!
        if let background {
            context.setFillColor(color(background))
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }

        let outline = PullMark.outline
        let bounds = outline.boundingBoxOfPath
        context.translateBy(x: CGFloat(side) / 2, y: CGFloat(side) / 2)
        context.scaleBy(x: 11, y: -11)
        context.translateBy(x: -bounds.midX, y: -bounds.midY)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setLineWidth(4.5)
        context.setStrokeColor(color(0xF2EEE7))
        context.addPath(outline)
        context.strokePath()

        context.setLineWidth(3.2)
        context.setStrokeColor(color(0xC9A97A))
        context.addPath(PullMark.inner)
        context.strokePath()

        let url = URL(fileURLWithPath: "Native/Assets.xcassets/AppIcon.appiconset").appendingPathComponent(filename)
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(destination), "Could not write \(filename)")
    }

    private static func color(_ hex: Int) -> CGColor {
        CGColor(
            srgbRed: CGFloat((hex >> 16) & 255) / 255,
            green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255,
            alpha: 1
        )
    }
}
