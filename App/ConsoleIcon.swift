import SwiftUI

/// A console with its controller, and a light that says how it is. Drawn in a square of 24 by 24.
struct ConsoleIcon: View {
    let light: Color
    /// What is behind it, for the gaps between the parts.
    let ground: Color
    var size: CGFloat = 24

    private struct Part: Shape {
        let draw: @Sendable (inout Path) -> Void
        func path(in rect: CGRect) -> Path {
            var path = Path()
            draw(&path)
            return path.applying(CGAffineTransform(scaleX: rect.width / 24, y: rect.height / 24))
        }
    }
    private nonisolated static func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    private var console: some View {
        Part { path in
            path.move(to: Self.at(5.5, 20.5)); path.addLine(to: Self.at(13.5, 20.5))
            path.move(to: Self.at(6.5, 18)); path.addLine(to: Self.at(6.5, 5.2))
            path.addArc(center: Self.at(8.7, 5.2), radius: 2.2, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
            path.addLine(to: Self.at(10.8, 3))
            path.addArc(center: Self.at(10.8, 5.2), radius: 2.2, startAngle: .degrees(270), endAngle: .degrees(0), clockwise: false)
            path.addLine(to: Self.at(13, 18)); path.closeSubpath()
            path.move(to: Self.at(9.75, 6)); path.addLine(to: Self.at(9.75, 11.5))
        }.stroke(style: StrokeStyle(lineWidth: 1.5 * size / 24, lineCap: .round, lineJoin: .round))
    }
    private var controller: Part {
        Part { path in
            path.move(to: Self.at(13.3, 14.5)); path.addLine(to: Self.at(19.7, 14.5))
            path.addCurve(to: Self.at(21.95, 16.35), control1: Self.at(20.79, 14.5), control2: Self.at(21.74, 15.28))
            path.addLine(to: Self.at(22.5, 19.25))
            path.addCurve(to: Self.at(20, 20.45), control1: Self.at(22.71, 20.66), control2: Self.at(20.97, 21.5))
            path.addLine(to: Self.at(18.7, 19)); path.addLine(to: Self.at(14.3, 19)); path.addLine(to: Self.at(13, 20.45))
            path.addCurve(to: Self.at(10.5, 19.25), control1: Self.at(12.03, 21.5), control2: Self.at(10.29, 20.66))
            path.addLine(to: Self.at(11.05, 16.35))
            path.addCurve(to: Self.at(13.3, 14.5), control1: Self.at(11.26, 15.28), control2: Self.at(12.21, 14.5))
            path.closeSubpath()
        }
    }
    private func dot(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) -> Part {
        Part { $0.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)) }
    }

    var body: some View {
        ZStack {
            console
            controller.stroke(ground, lineWidth: 4 * size / 24)
            controller.fill(ground)
            controller.stroke(style: StrokeStyle(lineWidth: 1.5 * size / 24, lineCap: .round, lineJoin: .round))
            dot(14, 16.7, 0.9)
            dot(19, 16.7, 0.9)
            dot(18.7, 5.3, 3.6).fill(light)
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}
