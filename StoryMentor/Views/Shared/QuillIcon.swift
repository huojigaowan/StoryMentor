import SwiftUI

/// A feather pen drawn as a vector so it stays crisp at sidebar and toolbar sizes.
struct QuillIcon: View {
    var body: some View {
        QuillShape()
            .stroke(style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            .aspectRatio(1, contentMode: .fit)
            .accessibilityHidden(true)
    }
}

private nonisolated struct QuillShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 7, y: 17))
        path.addCurve(to: CGPoint(x: 21, y: 3),
                      control1: CGPoint(x: 4, y: 10), control2: CGPoint(x: 13, y: 2))
        path.addCurve(to: CGPoint(x: 7, y: 17),
                      control1: CGPoint(x: 22, y: 11), control2: CGPoint(x: 15, y: 20))
        path.move(to: CGPoint(x: 3, y: 21))
        path.addLine(to: CGPoint(x: 17, y: 7))
        path.move(to: CGPoint(x: 10, y: 14))
        path.addLine(to: CGPoint(x: 15, y: 14))
        path.move(to: CGPoint(x: 13, y: 11))
        path.addLine(to: CGPoint(x: 13, y: 7))
        return path.applying(CGAffineTransform(scaleX: rect.width / 24, y: rect.height / 24)
            .concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY)))
    }
}
