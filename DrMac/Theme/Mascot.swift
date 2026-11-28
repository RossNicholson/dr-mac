import SwiftUI

/// Dr. Mac's mascot: a chunky old-school computer with a face on its screen,
/// a doctor's head mirror and a stethoscope round its neck, in the same
/// rubber-hose cartoon style as the other apps (thick ink outlines, pastel
/// fills, big eyes, white glove). Drawn on a pastel disc so it reads in dark mode.
struct Mascot: View {
    enum Mood { case happy, working, proud, worried, sleepy }

    var mood: Mood = .happy
    var size: CGFloat = 72
    var disc: Color? = AppColors.mint

    private static let ink = Color(hex: 0x232428)
    private static let case_ = Color(hex: 0xF4EBD9)
    private static let caseShade = Color(hex: 0xE3D5B8)
    private static let screen = Color(hex: 0xC2E6D6)        // mint
    private static let screenWorried = Color(hex: 0xF6C9BA)  // peach
    private static let screenSleepy = Color(hex: 0xC9CCE8)   // periwinkle
    private static let metal = Color(hex: 0xDCE3EA)
    private static let metalShade = Color(hex: 0xB9C4CF)
    private static let tube = Color(hex: 0x5B6B8C)
    private static let band = Color(hex: 0x8FA3C8)
    private static let led = Color(hex: 0x7FD3A8)
    private static let blush = Color(hex: 0xF6B8A6)
    private static let sweat = Color(hex: 0x8FCBEB)

    var body: some View {
        Canvas { context, canvasSize in
            let scale = min(canvasSize.width, canvasSize.height) / 100
            context.scaleBy(x: scale, y: scale)
            draw(in: &context)
        }
        .frame(width: size, height: size)
        .background { if let disc { Circle().fill(disc) } }
        .accessibilityHidden(true)
    }

    private func draw(in context: inout GraphicsContext) {
        let ink = Self.ink
        let outline = StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round)

        // Stethoscope tubing behind the computer, draped over its shoulders
        var leftTube = Path()
        leftTube.move(to: CGPoint(x: 33, y: 27))
        leftTube.addCurve(to: CGPoint(x: 15, y: 66), control1: CGPoint(x: 16, y: 30), control2: CGPoint(x: 11, y: 50))
        context.stroke(leftTube, with: .color(ink), style: StrokeStyle(lineWidth: 5.6, lineCap: .round))
        context.stroke(leftTube, with: .color(Self.tube), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
        var rightTube = Path()
        rightTube.move(to: CGPoint(x: 67, y: 27))
        rightTube.addCurve(to: CGPoint(x: 80, y: 52), control1: CGPoint(x: 80, y: 29), control2: CGPoint(x: 84, y: 42))
        context.stroke(rightTube, with: .color(ink), style: StrokeStyle(lineWidth: 5.6, lineCap: .round))
        context.stroke(rightTube, with: .color(Self.tube), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))

        // Stand
        var stand = Path()
        stand.move(to: CGPoint(x: 38, y: 82))
        stand.addLine(to: CGPoint(x: 62, y: 82))
        stand.addLine(to: CGPoint(x: 67, y: 90))
        stand.addQuadCurve(to: CGPoint(x: 64, y: 92), control: CGPoint(x: 67, y: 92))
        stand.addLine(to: CGPoint(x: 36, y: 92))
        stand.addQuadCurve(to: CGPoint(x: 33, y: 90), control: CGPoint(x: 33, y: 92))
        stand.closeSubpath()
        context.fill(stand, with: .color(Self.caseShade))
        context.stroke(stand, with: .color(ink), style: outline)

        // The case
        let body = Path(roundedRect: CGRect(x: 21, y: 25, width: 58, height: 60), cornerRadius: 10, style: .continuous)
        context.fill(body, with: .color(Self.case_))
        context.drawLayer { layer in
            layer.clip(to: body)
            layer.fill(Path(CGRect(x: 70, y: 20, width: 12, height: 70)), with: .color(Self.caseShade))
        }
        context.stroke(body, with: .color(ink), style: outline)

        // Screen (its glow follows the mood)
        let screenColor: Color = switch mood {
        case .worried: Self.screenWorried
        case .sleepy: Self.screenSleepy
        default: Self.screen
        }
        let screen = Path(roundedRect: CGRect(x: 28, y: 33, width: 44, height: 34), cornerRadius: 7, style: .continuous)
        context.fill(screen, with: .color(screenColor))
        context.stroke(screen, with: .color(ink), lineWidth: 2.3)
        // Glare
        var glare = Path()
        glare.move(to: CGPoint(x: 32, y: 41))
        glare.addQuadCurve(to: CGPoint(x: 37, y: 36.5), control: CGPoint(x: 32.5, y: 37))
        context.stroke(glare, with: .color(.white.opacity(0.85)), style: StrokeStyle(lineWidth: 2, lineCap: .round))

        // Disk slot and power light
        var slot = Path()
        slot.move(to: CGPoint(x: 52, y: 76))
        slot.addLine(to: CGPoint(x: 68, y: 76))
        context.stroke(slot, with: .color(ink), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
        let light = Path(ellipseIn: CGRect(x: 29, y: 73.5, width: 5, height: 5))
        context.fill(light, with: .color(mood == .worried ? Self.blush : Self.led))
        context.stroke(light, with: .color(ink), lineWidth: 1.5)

        drawFace(in: &context)

        // Head mirror on a headband
        var headband = Path()
        headband.move(to: CGPoint(x: 23, y: 32))
        headband.addQuadCurve(to: CGPoint(x: 77, y: 32), control: CGPoint(x: 50, y: 18))
        context.stroke(headband, with: .color(ink), style: StrokeStyle(lineWidth: 6.4, lineCap: .round))
        context.stroke(headband, with: .color(Self.band), style: StrokeStyle(lineWidth: 3.2, lineCap: .round))
        let mirror = Path(ellipseIn: CGRect(x: 39, y: 6, width: 22, height: 22))
        context.fill(mirror, with: .color(Self.metal))
        context.stroke(mirror, with: .color(ink), lineWidth: 2.4)
        let inner = Path(ellipseIn: CGRect(x: 43.5, y: 10.5, width: 13, height: 13))
        context.fill(inner, with: .color(.white))
        context.stroke(inner, with: .color(Self.metalShade), lineWidth: 1.6)
        context.fill(Path(ellipseIn: CGRect(x: 48, y: 15, width: 4, height: 4)), with: .color(ink))
        var shine = Path()
        shine.move(to: CGPoint(x: 45.5, y: 15))
        shine.addQuadCurve(to: CGPoint(x: 48.5, y: 12), control: CGPoint(x: 45.5, y: 12))
        context.stroke(shine, with: .color(Self.metalShade), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))

        // Chestpiece hanging on the left
        var stem = Path()
        stem.move(to: CGPoint(x: 15, y: 66))
        stem.addLine(to: CGPoint(x: 15, y: 70))
        context.stroke(stem, with: .color(ink), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        let bell = Path(ellipseIn: CGRect(x: 7, y: 69, width: 16, height: 16))
        context.fill(bell, with: .color(Self.metal))
        context.stroke(bell, with: .color(ink), lineWidth: 2.4)
        let diaphragm = Path(ellipseIn: CGRect(x: 10.5, y: 72.5, width: 9, height: 9))
        context.fill(diaphragm, with: .color(Self.metalShade))
        context.stroke(diaphragm, with: .color(ink), lineWidth: 1.4)

        if mood == .worried || mood == .working {
            var drop = Path()
            drop.move(to: CGPoint(x: 74, y: 36))
            drop.addQuadCurve(to: CGPoint(x: 74, y: 46), control: CGPoint(x: 68, y: 44))
            drop.addQuadCurve(to: CGPoint(x: 74, y: 36), control: CGPoint(x: 80, y: 44))
            context.fill(drop, with: .color(Self.sweat))
            context.stroke(drop, with: .color(ink), lineWidth: 1.8)
        }

        if mood == .proud {
            for (cx, cy, r) in [(88.0, 22.0, 6.0), (90.0, 72.0, 4.5), (12.0, 22.0, 4.5)] {
                var star = Path()
                star.move(to: CGPoint(x: cx, y: cy - r))
                star.addQuadCurve(to: CGPoint(x: cx + r, y: cy), control: CGPoint(x: cx, y: cy))
                star.addQuadCurve(to: CGPoint(x: cx, y: cy + r), control: CGPoint(x: cx, y: cy))
                star.addQuadCurve(to: CGPoint(x: cx - r, y: cy), control: CGPoint(x: cx, y: cy))
                star.addQuadCurve(to: CGPoint(x: cx, y: cy - r), control: CGPoint(x: cx, y: cy))
                context.fill(star, with: .color(.white))
                context.stroke(star, with: .color(ink), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
            }
        }

        // Waving rubber-hose arm with a white glove (not while working)
        guard mood != .working else { return }
        var arm = Path()
        arm.move(to: CGPoint(x: 79, y: 62))
        arm.addCurve(to: CGPoint(x: 88, y: 46), control1: CGPoint(x: 88, y: 64), control2: CGPoint(x: 91, y: 54))
        context.stroke(arm, with: .color(ink), style: StrokeStyle(lineWidth: 3.6, lineCap: .round))
        let glove = Path(ellipseIn: CGRect(x: 81.5, y: 35, width: 13, height: 12.5))
        context.fill(glove, with: .color(.white))
        context.stroke(glove, with: .color(ink), lineWidth: 2.2)
        let thumb = Path(ellipseIn: CGRect(x: 78, y: 39, width: 6, height: 5.5))
        context.fill(thumb, with: .color(.white))
        context.stroke(thumb, with: .color(ink), lineWidth: 2)
        for dx in [86.5, 89.5] {
            var crease = Path()
            crease.move(to: CGPoint(x: dx, y: 37.5))
            crease.addLine(to: CGPoint(x: dx, y: 41))
            context.stroke(crease, with: .color(ink), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
        }
    }

    private func drawFace(in context: inout GraphicsContext) {
        let ink = Self.ink
        // Cheeks
        for x in [32.0, 60.0] {
            context.fill(Path(ellipseIn: CGRect(x: x, y: 55, width: 8, height: 4)), with: .color(Self.blush))
        }
        for x in [37.0, 52.0] {
            let eyeRect = CGRect(x: x, y: 40, width: 11, height: 13.5)
            switch mood {
            case .happy, .worried:
                let eye = Path(ellipseIn: eyeRect)
                context.fill(eye, with: .color(.white))
                context.stroke(eye, with: .color(ink), lineWidth: 2.1)
                let dy: CGFloat = mood == .worried ? -1 : 0
                context.fill(Path(ellipseIn: CGRect(x: x + 3.5, y: 44 + dy, width: 6.5, height: 8)), with: .color(ink))
                context.fill(Path(ellipseIn: CGRect(x: x + 4.8, y: 45 + dy, width: 2.4, height: 2.4)), with: .color(.white))
            case .working:
                // Concentrating: eyes to one side, reading the files
                let eye = Path(ellipseIn: eyeRect)
                context.fill(eye, with: .color(.white))
                context.stroke(eye, with: .color(ink), lineWidth: 2.1)
                context.fill(Path(ellipseIn: CGRect(x: x + 4.5, y: 46, width: 6, height: 6.5)), with: .color(ink))
                var lid = Path()
                lid.move(to: CGPoint(x: x, y: 44.5))
                lid.addLine(to: CGPoint(x: x + 11, y: 44.5))
                context.stroke(lid, with: .color(ink), style: StrokeStyle(lineWidth: 2.3, lineCap: .round))
            case .proud:
                var arc = Path()
                arc.move(to: CGPoint(x: x + 1, y: 49))
                arc.addQuadCurve(to: CGPoint(x: x + 10, y: 49), control: CGPoint(x: x + 5.5, y: 41))
                context.stroke(arc, with: .color(ink), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            case .sleepy:
                var lid = Path()
                lid.move(to: CGPoint(x: x + 1, y: 48))
                lid.addQuadCurve(to: CGPoint(x: x + 10, y: 48), control: CGPoint(x: x + 5.5, y: 52))
                context.stroke(lid, with: .color(ink), style: StrokeStyle(lineWidth: 2.3, lineCap: .round))
            }
            // Brows: worried ones tilt up in the middle
            if mood == .worried {
                var brow = Path()
                let inner = x < 45 ? CGPoint(x: x + 9, y: 36.5) : CGPoint(x: x + 2, y: 36.5)
                let outer = x < 45 ? CGPoint(x: x + 1.5, y: 38.5) : CGPoint(x: x + 9.5, y: 38.5)
                brow.move(to: outer)
                brow.addLine(to: inner)
                context.stroke(brow, with: .color(ink), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
            }
        }

        var mouth = Path()
        switch mood {
        case .worried:
            let o = Path(ellipseIn: CGRect(x: 47, y: 57, width: 6, height: 6))
            context.fill(o, with: .color(ink))
        case .working, .sleepy:
            mouth.move(to: CGPoint(x: 46, y: 60))
            mouth.addQuadCurve(to: CGPoint(x: 54, y: 60), control: CGPoint(x: 50, y: 61.5))
            context.stroke(mouth, with: .color(ink), style: StrokeStyle(lineWidth: 2.1, lineCap: .round))
        case .proud:
            mouth.move(to: CGPoint(x: 44, y: 57.5))
            mouth.addQuadCurve(to: CGPoint(x: 56, y: 57.5), control: CGPoint(x: 50, y: 66))
            mouth.closeSubpath()
            context.fill(mouth, with: .color(ink))
            context.stroke(mouth, with: .color(ink), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
        case .happy:
            mouth.move(to: CGPoint(x: 45, y: 58.5))
            mouth.addQuadCurve(to: CGPoint(x: 55, y: 58.5), control: CGPoint(x: 50, y: 64))
            context.stroke(mouth, with: .color(ink), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
        }
    }
}

/// The app icon: the mascot on a mint squircle (rendered by `make icon`)
struct AppIconView: View {
    var body: some View {
        GeometryReader { geo in
            let side = geo.size.width
            let tile = side * 824 / 1024
            ZStack {
                RoundedRectangle(cornerRadius: tile * 0.225, style: .continuous)
                    .fill(LinearGradient(colors: [Color(hex: 0xD9F1E6), AppColors.mint],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(width: tile, height: tile)
                    .shadow(color: .black.opacity(0.22), radius: side * 0.012, y: side * 0.01)
                Mascot(mood: .happy, size: tile * 0.96, disc: nil)
            }
            .frame(width: side, height: side)
        }
    }
}
