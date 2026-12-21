import SwiftUI

/// Exact vector ports of the 4 custom SVG navigation icons from `liquid-nav` (viewBox 0 0 24 24),
/// rendered crisp at 23x23pt with smooth outline <-> filled morphing.
struct AuroraTabIcon: View {
    let tab: AppTab
    let isActive: Bool
    let tint: Color

    var body: some View {
        ZStack {
            iconCanvas(filled: false)
                .opacity(isActive ? 0 : 1)
                .scaleEffect(isActive ? 0.92 : 1.0)

            iconCanvas(filled: true)
                .opacity(isActive ? 1 : 0)
                .scaleEffect(isActive ? 1.0 : 0.92)
        }
        .frame(width: 23, height: 23)
        .animation(.easeOut(duration: 0.16), value: isActive)
    }

    @ViewBuilder
    private func iconCanvas(filled: Bool) -> some View {
        Canvas { context, size in
            let sx = size.width / 24.0
            let sy = size.height / 24.0
            let scale = min(sx, sy)

            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: x * sx, y: y * sy)
            }

            switch tab {
            case .beranda:
                drawHome(in: &context, pt: pt, scale: scale, filled: filled)
            case .cari:
                drawSearch(in: &context, pt: pt, scale: scale, filled: filled)
            case .pustaka:
                drawLibraryNotes(in: &context, pt: pt, sx: sx, sy: sy, scale: scale, filled: filled)
            case .kamu:
                drawPerson(in: &context, pt: pt, sx: sx, sy: sy, filled: filled)
            }
        }
    }

    // MARK: - Beranda (Pitched chevron roof + house with doorway)

    private func drawHome(
        in context: inout GraphicsContext,
        pt: (CGFloat, CGFloat) -> CGPoint,
        scale: CGFloat,
        filled: Bool
    ) {
        if filled {
            var roof = Path()
            roof.move(to: pt(2.8, 10.85))
            roof.addLine(to: pt(11.22, 3.78))
            roof.addCurve(to: pt(12.78, 3.78), control1: pt(11.67, 3.4), control2: pt(12.33, 3.4))
            roof.addLine(to: pt(21.2, 10.85))
            context.stroke(
                roof,
                with: .color(tint),
                style: StrokeStyle(lineWidth: 2.15 * scale, lineCap: .round, lineJoin: .round)
            )

            var body = Path()
            body.move(to: pt(5.4, 11.15))
            body.addLine(to: pt(12.0, 5.65))
            body.addLine(to: pt(18.6, 11.15))
            body.addLine(to: pt(18.6, 19.1))
            body.addCurve(to: pt(17.0, 20.7), control1: pt(18.6, 19.98), control2: pt(17.88, 20.7))
            body.addLine(to: pt(14.1, 20.7))
            body.addLine(to: pt(14.1, 15.45))
            body.addCurve(to: pt(12.65, 14.0), control1: pt(14.1, 14.65), control2: pt(13.45, 14.0))
            body.addLine(to: pt(11.35, 14.0))
            body.addCurve(to: pt(9.9, 15.45), control1: pt(10.55, 14.0), control2: pt(9.9, 14.65))
            body.addLine(to: pt(9.9, 20.7))
            body.addLine(to: pt(7.0, 20.7))
            body.addCurve(to: pt(5.4, 19.1), control1: pt(6.12, 20.7), control2: pt(5.4, 19.98))
            body.closeSubpath()
            context.fill(body, with: .color(tint))
        } else {
            var roof = Path()
            roof.move(to: pt(3.2, 10.7))
            roof.addLine(to: pt(11.32, 3.88))
            roof.addCurve(to: pt(12.68, 3.88), control1: pt(11.71, 3.55), control2: pt(12.29, 3.55))
            roof.addLine(to: pt(20.8, 10.7))
            context.stroke(
                roof,
                with: .color(tint),
                style: StrokeStyle(lineWidth: 1.9 * scale, lineCap: .round, lineJoin: .round)
            )

            var walls = Path()
            walls.move(to: pt(5.6, 10.4))
            walls.addLine(to: pt(5.6, 18.85))
            walls.addCurve(to: pt(7.05, 20.3), control1: pt(5.6, 19.65), control2: pt(6.25, 20.3))
            walls.addLine(to: pt(9.8, 20.3))
            walls.addLine(to: pt(9.8, 15.3))
            walls.addCurve(to: pt(11.3, 13.8), control1: pt(9.8, 14.47), control2: pt(10.47, 13.8))
            walls.addLine(to: pt(12.7, 13.8))
            walls.addCurve(to: pt(14.2, 15.3), control1: pt(13.53, 13.8), control2: pt(14.2, 14.47))
            walls.addLine(to: pt(14.2, 20.3))
            walls.addLine(to: pt(16.95, 20.3))
            walls.addCurve(to: pt(18.4, 18.85), control1: pt(17.75, 20.3), control2: pt(18.4, 19.65))
            walls.addLine(to: pt(18.4, 10.4))
            context.stroke(
                walls,
                with: .color(tint),
                style: StrokeStyle(lineWidth: 1.85 * scale, lineCap: .round, lineJoin: .round)
            )
        }
    }

    // MARK: - Cari (Magnifying Glass)

    private func drawSearch(
        in context: inout GraphicsContext,
        pt: (CGFloat, CGFloat) -> CGPoint,
        scale: CGFloat,
        filled: Bool
    ) {
        let r: CGFloat = filled ? 6.5 : 6.6
        let center = pt(10.6, 10.6)
        let circleRect = CGRect(
            x: center.x - r * scale,
            y: center.y - r * scale,
            width: r * 2 * scale,
            height: r * 2 * scale
        )
        context.stroke(
            Path(ellipseIn: circleRect),
            with: .color(tint),
            style: StrokeStyle(lineWidth: (filled ? 2.55 : 1.95) * scale)
        )

        var handle = Path()
        handle.move(to: filled ? pt(15.6, 15.6) : pt(15.65, 15.65))
        handle.addLine(to: filled ? pt(20.4, 20.4) : pt(20.3, 20.3))
        context.stroke(
            handle,
            with: .color(tint),
            style: StrokeStyle(lineWidth: (filled ? 2.75 : 2.15) * scale, lineCap: .round)
        )
    }

    // MARK: - Pustaka (Beamed Double Eighth-Note ♫)

    private func drawLibraryNotes(
        in context: inout GraphicsContext,
        pt: (CGFloat, CGFloat) -> CGPoint,
        sx: CGFloat,
        sy: CGFloat,
        scale: CGFloat,
        filled: Bool
    ) {
        var stems = Path()
        if filled {
            stems.move(to: pt(9.5, 17.6))
            stems.addLine(to: pt(9.5, 5.7))
            stems.addLine(to: pt(19.1, 3.7))
            stems.addLine(to: pt(19.1, 15.4))
        } else {
            stems.move(to: pt(9.5, 17.8))
            stems.addLine(to: pt(9.5, 6.2))
            stems.addLine(to: pt(19.0, 4.2))
            stems.addLine(to: pt(19.0, 15.6))
        }
        context.stroke(
            stems,
            with: .color(tint),
            style: StrokeStyle(lineWidth: (filled ? 2.05 : 1.8) * scale, lineCap: .round, lineJoin: .round)
        )

        var lowerBeam = Path()
        if filled {
            lowerBeam.move(to: pt(9.5, 8.9))
            lowerBeam.addLine(to: pt(19.1, 6.9))
        } else {
            lowerBeam.move(to: pt(9.5, 9.4))
            lowerBeam.addLine(to: pt(19.0, 7.4))
        }
        context.stroke(
            lowerBeam,
            with: .color(tint),
            style: StrokeStyle(lineWidth: (filled ? 2.4 : 1.8) * scale, lineCap: .round)
        )

        let rx: CGFloat = (filled ? 2.8 : 2.5) * sx
        let ry: CGFloat = (filled ? 2.15 : 1.9) * sy
        let angle = Angle.degrees(-14)

        for center in [pt(7.1, 18.1), pt(16.6, 15.9)] {
            var headContext = context
            headContext.translateBy(x: center.x, y: center.y)
            headContext.rotate(by: angle)
            let ellipse = Path(ellipseIn: CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2))
            if filled {
                headContext.fill(ellipse, with: .color(tint))
            } else {
                headContext.stroke(ellipse, with: .color(tint), style: StrokeStyle(lineWidth: 1.8 * scale))
            }
        }
    }

    // MARK: - Kamu (Person Silhouette: Crisp Outline <-> Filled Morph)

    private func drawPerson(
        in context: inout GraphicsContext,
        pt: (CGFloat, CGFloat) -> CGPoint,
        sx: CGFloat,
        sy: CGFloat,
        filled: Bool
    ) {
        let scale = min(sx, sy)
        let headR: CGFloat = (filled ? 4.05 : 3.65) * scale
        let headCenter = pt(12.0, 7.6)
        let headPath = Path(ellipseIn: CGRect(
            x: headCenter.x - headR,
            y: headCenter.y - headR,
            width: headR * 2,
            height: headR * 2
        ))

        if filled {
            context.fill(headPath, with: .color(tint))

            var shoulders = Path()
            shoulders.move(to: pt(4.2, 19.25))
            shoulders.addCurve(to: pt(12.0, 13.65), control1: pt(4.2, 15.9), control2: pt(7.55, 13.65))
            shoulders.addCurve(to: pt(19.8, 19.25), control1: pt(16.45, 13.65), control2: pt(19.8, 15.9))
            shoulders.addCurve(to: pt(18.35, 20.6), control1: pt(19.8, 20.05), control2: pt(19.15, 20.6))
            shoulders.addLine(to: pt(5.65, 20.6))
            shoulders.addCurve(to: pt(4.2, 19.25), control1: pt(4.85, 20.6), control2: pt(4.2, 20.05))
            shoulders.closeSubpath()
            context.fill(shoulders, with: .color(tint))
        } else {
            context.stroke(
                headPath,
                with: .color(tint),
                style: StrokeStyle(lineWidth: 1.85 * scale)
            )

            var shoulders = Path()
            shoulders.move(to: pt(4.6, 19.15))
            shoulders.addCurve(to: pt(12.0, 13.95), control1: pt(4.6, 16.0), control2: pt(7.8, 13.95))
            shoulders.addCurve(to: pt(19.4, 19.15), control1: pt(16.2, 13.95), control2: pt(19.4, 16.0))
            shoulders.addCurve(to: pt(18.1, 20.3), control1: pt(19.4, 19.82), control2: pt(18.84, 20.3))
            shoulders.addLine(to: pt(5.9, 20.3))
            shoulders.addCurve(to: pt(4.6, 19.15), control1: pt(5.16, 20.3), control2: pt(4.6, 19.82))
            shoulders.closeSubpath()
            context.stroke(
                shoulders,
                with: .color(tint),
                style: StrokeStyle(lineWidth: 1.85 * scale, lineCap: .round, lineJoin: .round)
            )
        }
    }
}
