import CoreGraphics
import SwiftUI

/// Brew mode's glyph: a dripper drawn like the PULL drop, with a filled
/// drop beneath it (design/README.md "Modes"). 64×72, the drop's box.
/// Shared with the Live Activity widget.
@MainActor
enum BrewDripper {
    static let viewBox = CGRect(x: 0, y: 0, width: 64, height: 72)

    /// `M10 12 H54 L40 40 H24 Z`.
    static let outline: CGPath = {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 10, y: 12))
        path.addLine(to: CGPoint(x: 54, y: 12))
        path.addLine(to: CGPoint(x: 40, y: 40))
        path.addLine(to: CGPoint(x: 24, y: 40))
        path.closeSubpath()
        return path.copy()!
    }()

    /// `M32 47 C32 47 25.5 55.5 25.5 60 a6.5 6.5 0 0 0 13 0 C38.5 55.5 32 47 32 47 Z`.
    static let drop: CGPath = {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 32, y: 47))
        path.addCurve(to: CGPoint(x: 25.5, y: 60),
                      control1: CGPoint(x: 32, y: 47), control2: CGPoint(x: 25.5, y: 55.5))
        path.addArc(center: CGPoint(x: 32, y: 60), radius: 6.5, startAngle: .pi, endAngle: 0, clockwise: true)
        path.addCurve(to: CGPoint(x: 32, y: 47),
                      control1: CGPoint(x: 38.5, y: 55.5), control2: CGPoint(x: 32, y: 47))
        path.closeSubpath()
        return path.copy()!
    }()
}

/// The dripper at any size: the outline stroked in `outline`, the drop
/// filled in `drop` (Straw while a brew runs, else the outline's colour).
struct BrewGlyph: View {
    var outline: Color
    var drop: Color
    var height: CGFloat = 17
    /// The drop's stroke weight relative to the 64×72 box (the tab asset's 4.4).
    var weight: CGFloat = 4.4

    var body: some View {
        let scale = height / BrewDripper.viewBox.height
        let transform = CGAffineTransform(scaleX: scale, y: scale)
        ZStack(alignment: .topLeading) {
            Path(BrewDripper.outline).applying(transform)
                .stroke(outline, style: StrokeStyle(lineWidth: max(1, weight * scale), lineCap: .round, lineJoin: .round))
            Path(BrewDripper.drop).applying(transform).fill(drop)
        }
        .frame(width: BrewDripper.viewBox.width * scale, height: height)
        .accessibilityHidden(true)
    }
}
