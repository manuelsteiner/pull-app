import CoreGraphics
#if os(iOS) || os(watchOS)
import SwiftUI
#endif

@MainActor
enum PullMark {
    static let viewBox = CGRect(x: 0, y: 0, width: 64, height: 72)

    static let outline: CGPath = {
        let outline = CGMutablePath()
        outline.move(to: CGPoint(x: 32, y: 6))
        outline.addCurve(to: CGPoint(x: 14, y: 44),
                         control1: CGPoint(x: 32, y: 6), control2: CGPoint(x: 14, y: 30))
        outline.addArc(center: CGPoint(x: 32, y: 44), radius: 18,
                       startAngle: .pi, endAngle: 0, clockwise: true)
        outline.addCurve(to: CGPoint(x: 32, y: 6),
                         control1: CGPoint(x: 50, y: 30), control2: CGPoint(x: 32, y: 6))
        outline.closeSubpath()
        return outline.copy()!
    }()

    static let inner: CGPath = {
        let inner = CGMutablePath()
        inner.addArc(center: CGPoint(x: 32, y: 46), radius: 8,
                     startAngle: .pi, endAngle: .pi / 2, clockwise: true)
        return inner.copy()!
    }()
}

#if os(iOS) || os(watchOS)
struct PullPromptMark: View {
    let outline: Color
    var height: CGFloat = 17

    var body: some View {
        let bounds = PullMark.outline.boundingBoxOfPath
        let scale = height / bounds.height
        let transform = CGAffineTransform(scaleX: scale, y: scale)
            .translatedBy(x: -bounds.minX, y: -bounds.minY)
        ZStack(alignment: .topLeading) {
            let stroke = StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round)
            Path(PullMark.outline).applying(transform).stroke(outline, style: stroke)
            Path(PullMark.inner).applying(transform).stroke(Palette.crema, style: stroke)
        }
        .frame(width: bounds.width * scale, height: bounds.height * scale)
        .accessibilityHidden(true)
    }
}
#endif
