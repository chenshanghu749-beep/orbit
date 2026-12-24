import AppKit
import SwiftUI

extension Lamp {
    var tint: NSColor {
        switch self {
        case .clear: return .systemGreen
        case .working: return .systemRed
        case .pending: return .systemYellow
        }
    }
    var readable: Color {
        switch self {
        case .clear: return Color(red: 0.09, green: 0.68, blue: 0.44)
        case .working: return .red
        case .pending: return .orange
        }
    }
}

extension Face {
    // The original rotating designs use different frame rates at each speed.
    private func motion(_ lamp: Lamp) -> (degrees: Double, fps: Double) {
        switch (self, lamp) {
        case (.satellite, .working): return (300, 30)
        case (.satellite, .pending): return (120, 24)
        case (.satellite, .clear):   return (60, 12)
        case (.rotor, .working): return (740, 30)
        case (.rotor, .pending): return (310, 28)
        case (.rotor, .clear):   return (80, 24)
        case (.cogs, .working):  return (300, 30)
        case (.cogs, .pending):  return (140, 24)
        case (.cogs, .clear):    return (30, 12)
        case (.rocket, .working): return (320, 24)
        case (.rocket, .pending): return (172, 18)
        case (.rocket, .clear):   return (88, 12)
        case (.halo, .working), (.orbit, .working): return (216, 24)
        case (.halo, .pending), (.orbit, .pending): return (120, 18)
        case (.halo, .clear), (.orbit, .clear):     return (60, 12)
        case (_, .working): return (236, 20)
        case (_, .pending): return (148, 16)
        case (_, .clear):   return (84, 12)
        }
    }

    func degreesPerSecond(_ lamp: Lamp) -> Double { motion(lamp).degrees }
    func frameRate(_ lamp: Lamp) -> Double { motion(lamp).fps }
}

/// Draw menu artwork at 2x in a bottom-left coordinate system.
enum MenuImage {
    static func draw(width: CGFloat, template: Bool = false, _ render: (CGContext) -> Void) -> NSImage {
        let extent = NSSize(width: ceil(width), height: 18)
        let pixels = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(extent.width) * 2, pixelsHigh: 36,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        pixels.size = extent
        let context = NSGraphicsContext(bitmapImageRep: pixels)!
        let g = context.cgContext
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        defer { NSGraphicsContext.restoreGraphicsState() }
        g.setAllowsAntialiasing(true)
        g.setShouldAntialias(true)
        g.setLineCap(.round)
        g.setLineJoin(.round)
        render(g)
        let image = NSImage(size: extent)
        image.addRepresentation(pixels)
        image.isTemplate = template
        return image
    }
}

/// The badge is also used in SwiftUI and a static PNG sent to WidgetKit.
enum Beacon {
    static func width(_ face: Face) -> CGFloat {
        switch face {
        case .lights: 41
        case .rotor, .cogs: 29
        case .orbit, .terminal, .wave, .idea: 22
        case .satellite, .halo: 18
        case .rocket: 24
        }
    }

    static func paint(_ face: Face, _ lamp: Lamp, turn: CGFloat? = nil) -> NSImage {
        return MenuImage.draw(width: width(face)) { draw(face, lamp, turn: turn, in: $0) }
    }

    private static func draw(_ face: Face, _ lamp: Lamp, turn: CGFloat?, in g: CGContext) {
        let ink = NSColor(calibratedWhite: 0.065, alpha: 1)
        let pigment = lamp.tint
        let phase = turn ?? 0
        let swing = sin(phase)
        let amount: CGFloat = lamp == .working ? 1 : (lamp == .pending ? 0.78 : 0.55)
        func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: NSColor) {
            g.setFillColor(color.cgColor)
            g.fillEllipse(in: CGRect(x: x-r, y: y-r, width: r*2, height: r*2))
        }
        func strip(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ c: NSColor) {
            g.setFillColor(c.cgColor)
            g.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h),
                             cornerWidth: r, cornerHeight: r, transform: nil))
            g.fillPath()
        }
        // In static previews choose three poses from the original animation.
        // During playback, quantize the real angle to the original frame grid.
        func rotation(step: CGFloat) -> CGFloat {
            if let turn { return floor(turn * 180 / .pi / step + 1e-9) * step }
            let offset: CGFloat = lamp == .clear ? 0 : (lamp == .pending ? 1 : 2)
            return offset * (face == .rotor ? 30 : 12)
        }
        switch face {
        case .satellite:
            drawSatellite(in: g, lamp: lamp, phase: phase)
        case .lights:
            strip(0.5, 1, 40, 16, 8, .black)
            for (i, mark) in [Lamp.working, .pending, .clear].enumerated() {
                let x = 8.5 + CGFloat(i) * 12
                guard mark == lamp else {
                    circle(x, 9, 4.8, mark.tint.withAlphaComponent(0.19))
                    continue
                }
                // Only the lit lens moves. Inactive colors never pulse.
                let radius = 4.85 + swing * 0.45 * amount
                circle(x, 9, radius + 0.4, .white)
                circle(x, 9, radius, pigment)
                g.setLineWidth(1.1)
                g.setStrokeColor(NSColor.white.withAlphaComponent(0.85).cgColor)
                let angle = .pi * 0.8 - phase
                g.addArc(center: CGPoint(x: x, y: 9), radius: radius - 1.25,
                         startAngle: angle - 0.58, endAngle: angle + 0.58, clockwise: false)
                g.strokePath()
            }
        case .idea:
            strip(8.5, 0.75, 5, 2, 1, .systemGray)
            strip(7.5, 3.25, 7, 1.5, 0.75, .systemGray)
            circle(11, 10.8, 6.45, ink)
            circle(11, 10.8, 5.5, pigment)
            let filament = 8.1 + 0.9 * swing * amount
            g.setLineWidth(1.15)
            g.setStrokeColor(ink.cgColor)
            g.addLines(between: [CGPoint(x: 8, y: filament + 3.2), CGPoint(x: 11, y: filament),
                                 CGPoint(x: 14, y: filament + 3.2)])
            g.move(to: CGPoint(x: 11, y: filament))
            g.addLine(to: CGPoint(x: 11, y: 5))
            g.strokePath()
            g.setStrokeColor(pigment.cgColor)
            g.setLineWidth(1.45)
            for side: CGFloat in [-1, 1] {
                let reach = 8.9 + 0.75 * swing
                g.move(to: CGPoint(x: 11 + 7.6 * side, y: 11.5))
                g.addLine(to: CGPoint(x: 11 + reach * side, y: 11.5 + 1.7 * amount))
                if lamp == .working {
                    g.move(to: CGPoint(x: 11 + 7.4 * side, y: 8))
                    g.addLine(to: CGPoint(x: 11 + reach * side, y: 6.8))
                }
            }
            g.strokePath()
            circle(9 + 1.6 * swing, 14, 0.95, .white)
        case .rotor:
            let center = NSPoint(x: 14.5, y: 9.0)
            drawPinwheelPole(center: center)
            drawPinwheelRotor(center: center, rotation: rotation(step: 90.0 / 72))
        case .cogs:
            let rotation = rotation(step: 360.0 / 120)
            drawGear(
                center: NSPoint(x: 10.3, y: 7.7),
                outerRadius: 7.0,
                rootRadius: 5.35,
                holeRadius: 2.15,
                teeth: 10,
                rotation: rotation
            )
            drawGear(
                center: NSPoint(x: 21.2, y: 13.0),
                outerRadius: 4.45,
                rootRadius: 3.25,
                holeRadius: 1.35,
                teeth: 8,
                rotation: -rotation * 1.25 + 11.25
            )
        case .halo:
            let donut = CGRect(x: 2.6, y: 2.6, width: 12.8, height: 12.8)
            g.setStrokeColor(pigment.cgColor)
            g.setLineWidth(3.2)
            g.strokeEllipse(in: donut)
            let angle = .pi / 2 - phase
            let x = 9 + 6.4 * cos(angle), y = 9 + 6.4 * sin(angle)
            circle(x, y, 1.9, .white)
            circle(x, y, 1.25, ink)
            switch lamp {
            case .working:
                g.addLines(between: [CGPoint(x: 7.25, y: 6.15), CGPoint(x: 12, y: 9),
                                     CGPoint(x: 7.25, y: 11.85)])
                g.setFillColor(pigment.cgColor)
                g.fillPath()
            case .pending:
                strip(6.5, 6.5, 1.8, 5, 0.8, pigment)
                strip(9.7, 6.5, 1.8, 5, 0.8, pigment)
            case .clear:
                circle(9, 9, 2.1, pigment)
            }
        case .orbit:
            g.translateBy(x: 11, y: 9)
            g.rotate(by: .pi / 6)
            let orbit = CGRect(x: -9.1, y: -5.25, width: 18.2, height: 10.5)
            g.setStrokeColor(NSColor.white.cgColor)
            g.setLineWidth(2.6)
            g.strokeEllipse(in: orbit)
            g.setStrokeColor(ink.cgColor)
            g.setLineWidth(1.3)
            g.strokeEllipse(in: orbit)
            circle(0, 0, 3.7, .white)
            circle(0, 0, 3.15, ink)
            circle(0, 0, 2.5, pigment)
            let angle: CGFloat = lamp == .pending ? .pi * 0.72 + 0.85 * swing
                : (lamp == .working ? -phase : .pi - phase)
            let x = 9.1 * cos(angle), y = 5.25 * sin(angle)
            circle(x, y, 2, .white)
            circle(x, y, 1.4, ink)
        case .terminal:
            strip(0.5, 0.5, 21, 17, 4.5, .white)
            strip(1.25, 1.25, 19.5, 15.5, 3.75, ink)
            g.setStrokeColor(NSColor.white.cgColor)
            g.setLineWidth(1.7)
            let x = 5.25 + 0.9 * swing * amount
            g.addLines(between: [CGPoint(x: x, y: 12.25), CGPoint(x: x+3.5, y: 9), CGPoint(x: x, y: 5.75)])
            g.strokePath()
            switch lamp {
            case .working: strip(11.5, 5.25, 5.25, 6.5 + 1.9 * swing, 0.8, pigment)
            case .pending:
                strip(11.5, 5.25 + swing, 1.75, 7.5, 0.7, pigment)
                strip(15, 5.25 - swing, 1.75, 7.5, 0.7, pigment)
            case .clear: strip(11 + 1.2 * swing, 5, 6.25, 2, 1, pigment)
            }
        case .wave:
            let pulse = CGMutablePath()
            pulse.move(to: CGPoint(x: 2, y: 9))
            pulse.addLine(to: CGPoint(x: 5, y: 9))
            switch lamp {
            case .working:
                pulse.addLine(to: CGPoint(x: 7.5, y: 14.5 + 1.4 * swing))
                pulse.addLine(to: CGPoint(x: 10.5, y: 3.75 - 1.6 * swing))
                pulse.addLine(to: CGPoint(x: 13.5, y: 12.5 + 1.4 * cos(phase)))
                pulse.addLine(to: CGPoint(x: 15.5, y: 9))
            case .pending:
                pulse.addLine(to: CGPoint(x: 7.5, y: 13 + 1.5 * swing))
                pulse.addLine(to: CGPoint(x: 10, y: 5 + 1.5 * swing))
                pulse.addLine(to: CGPoint(x: 12.5, y: 9))
            case .clear:
                let amplitude = 7 + 3.25 * swing
                pulse.addCurve(to: CGPoint(x: 14, y: 9),
                               control1: CGPoint(x: 8, y: 9 + amplitude),
                               control2: CGPoint(x: 11, y: 9 - amplitude))
            }
            pulse.addLine(to: CGPoint(x: 18, y: 9))
            for (width, color) in [(3.0, NSColor.white), (1.7, ink)] {
                g.setLineWidth(width)
                g.setStrokeColor(color.cgColor)
                g.addPath(pulse)
                g.strokePath()
            }
            circle(18, 9, 3.4, .white)
            circle(18, 9, 2.7, ink)
            circle(18, 9, 2.1, pigment)
        case .rocket:
            drawRocket(in: g, lamp: lamp, phase: phase)
        }
    }

    private static func drawSatellite(in g: CGContext, lamp: Lamp, phase: CGFloat) {
        // The opening travels with the satellite. Reflections stay fixed to the
        // upper left, even as the gap crosses the bright side of the ring.
        let center = CGPoint(x: 9, y: 9)
        let radius: CGFloat = 5.9
        let angle = .pi / 5 - phase
        let ring = CGMutablePath()
        ring.addArc(center: center, radius: radius, startAngle: angle + 0.77,
                    endAngle: angle - 0.77, clockwise: false)
        let rim = NSColor(srgbRed: 0.08, green: 0.18, blue: 0.43, alpha: 0.90)
        g.setStrokeColor(rim.cgColor)
        g.setLineWidth(3.55)
        g.addPath(ring)
        g.strokePath()

        let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let glass = CGGradient(colorSpace: rgb, colorComponents: [
            0.82, 0.95, 1.00, 1,
            0.38, 0.70, 1.00, 1,
            0.09, 0.33, 1.00, 1
        ], locations: nil, count: 3)!
        g.saveGState()
        g.setLineWidth(2.55)
        g.addPath(ring)
        g.replacePathWithStrokedPath()
        g.clip()
        g.drawLinearGradient(glass, start: CGPoint(x: 4, y: 15), end: CGPoint(x: 14, y: 3),
                             options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        g.restoreGState()

        let bead = CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
        let tint: NSColor = switch lamp {
        case .working: NSColor(srgbRed: 1.00, green: 0.26, blue: 0.06, alpha: 1)
        case .pending: NSColor(srgbRed: 1.00, green: 0.76, blue: 0.00, alpha: 1)
        case .clear: NSColor(srgbRed: 0.05, green: 0.84, blue: 0.43, alpha: 1)
        }
        let colors = [tint.highlight(withLevel: 0.75)!, tint, tint.shadow(withLevel: 0.24)!]
        let lens = CGGradient(colorsSpace: rgb, colors: colors.map(\.cgColor) as CFArray,
                              locations: [0, 0.48, 1])!
        g.setFillColor(rim.cgColor)
        g.fillEllipse(in: CGRect(x: bead.x - 2.5, y: bead.y - 2.5, width: 5, height: 5))
        g.drawRadialGradient(lens, startCenter: CGPoint(x: bead.x - 0.65, y: bead.y + 0.75),
                             startRadius: 0, endCenter: bead, endRadius: 2.05, options: [])
    }

    private static func drawRocket(in g: CGContext, lamp: Lamp, phase: CGFloat) {
        let pigment = lamp.tint
        let thrust: CGFloat = lamp == .working ? 1 : (lamp == .pending ? 0.62 : 0.32)
        let drift = sin(phase)
        if lamp != .clear {
            let slip = 0.38 * cos(phase * 2)
            g.setLineWidth(1.15)
            g.setStrokeColor(pigment.cgColor)
            g.move(to: CGPoint(x: 1.6 + slip, y: 7 + 0.7 * slip))
            g.addLine(to: CGPoint(x: 3.6 + slip, y: 8.4 + 0.7 * slip))
            if lamp == .working {
                g.move(to: CGPoint(x: 3.5 - slip, y: 12.5 - 0.7 * slip))
                g.addLine(to: CGPoint(x: 7 - slip, y: 14.95 - 0.7 * slip))
            }
            g.strokePath()
        }
        g.translateBy(x: 12 + 0.55 * drift, y: 9.5 + 0.4 * drift)
        g.rotate(by: .pi / 5.25)

        // Use the rocket's axis as local x. A narrow white edge protects
        // the silhouette over a dark menu bar and on the desktop widget.
        func paint(_ path: CGPath, _ fill: NSColor) {
            g.setLineWidth(2.2)
            g.setStrokeColor(NSColor.white.cgColor)
            g.addPath(path)
            g.strokePath()
            g.setLineWidth(1.05)
            g.setStrokeColor(NSColor.black.cgColor)
            g.setFillColor(fill.cgColor)
            g.addPath(path)
            g.drawPath(using: .fillStroke)
        }
        let flame = CGMutablePath()
        let length = 7 + thrust * (3.5 + 1.1 * sin(phase * 2))
        let spread = 1.45 + thrust * 0.9
        flame.move(to: CGPoint(x: -4.3, y: spread))
        flame.addQuadCurve(to: CGPoint(x: -length, y: 0),
                           control: CGPoint(x: -6, y: 1.45 * spread))
        flame.addQuadCurve(to: CGPoint(x: -4.3, y: -spread),
                           control: CGPoint(x: -6, y: -1.45 * spread))
        flame.closeSubpath()
        paint(flame, pigment)

        let fins = CGMutablePath()
        for side: CGFloat in [-1, 1] {
            fins.move(to: CGPoint(x: -4.6, y: 1.5 * side))
            fins.addLine(to: CGPoint(x: -5.25, y: 5.15 * side))
            fins.addQuadCurve(to: CGPoint(x: 1.7, y: 2.6 * side),
                              control: CGPoint(x: -0.9, y: 5.95 * side))
            fins.closeSubpath()
        }
        paint(fins, pigment)

        let body = CGMutablePath()
        body.move(to: CGPoint(x: -4.5, y: 2.25))
        body.addCurve(to: CGPoint(x: 10.55, y: 0), control1: CGPoint(x: 1, y: 4.7),
                      control2: CGPoint(x: 6.8, y: 3.75))
        body.addCurve(to: CGPoint(x: -4.5, y: -2.25), control1: CGPoint(x: 6.8, y: -3.75),
                      control2: CGPoint(x: 1, y: -4.7))
        body.closeSubpath()
        paint(body, .white)
        g.saveGState()
        g.addPath(body)
        g.clip()
        g.setFillColor(pigment.cgColor)
        g.fill(CGRect(x: 5.3, y: -4, width: 6, height: 8))
        g.restoreGState()
        g.addPath(body)
        g.strokePath()

        g.setFillColor(NSColor.black.cgColor)
        g.fillEllipse(in: CGRect(x: -0.55, y: -2.15, width: 4.3, height: 4.3))
        g.setFillColor(NSColor.white.cgColor)
        g.fillEllipse(in: CGRect(x: 0.65, y: -0.1, width: 1.4, height: 1.4))
    }

    private static func drawPinwheelPole(center: NSPoint) {
        let pole = NSBezierPath()
        pole.move(to: NSPoint(x: center.x, y: center.y - 1.8))
        pole.line(to: NSPoint(x: center.x, y: 0.5))
        NSColor.black.withAlphaComponent(0.78).setStroke()
        pole.lineWidth = 1.6
        pole.lineCapStyle = .round
        pole.stroke()
    }

    private static func drawPinwheelRotor(center: NSPoint, rotation: CGFloat) {
        for bladeIndex in 0..<4 {
            NSGraphicsContext.saveGraphicsState()
            let transform = NSAffineTransform()
            transform.translateX(by: center.x, yBy: center.y)
            transform.rotate(byDegrees: rotation + CGFloat(bladeIndex) * 90)
            transform.concat()

            let blade = NSBezierPath()
            blade.move(to: NSPoint(x: -0.7, y: 1.4))
            blade.curve(
                to: NSPoint(x: -0.8, y: 8.1),
                controlPoint1: NSPoint(x: -0.4, y: 3.9),
                controlPoint2: NSPoint(x: -1.6, y: 6.9)
            )
            blade.curve(
                to: NSPoint(x: 0.4, y: 8.9),
                controlPoint1: NSPoint(x: -0.6, y: 8.6),
                controlPoint2: NSPoint(x: 0.0, y: 9.0)
            )
            blade.curve(
                to: NSPoint(x: 1.8, y: 8.3),
                controlPoint1: NSPoint(x: 0.9, y: 8.9),
                controlPoint2: NSPoint(x: 1.5, y: 8.7)
            )
            blade.curve(
                to: NSPoint(x: 5.8, y: 5.1),
                controlPoint1: NSPoint(x: 3.0, y: 7.8),
                controlPoint2: NSPoint(x: 5.0, y: 6.2)
            )
            blade.curve(
                to: NSPoint(x: 6.1, y: 4.2),
                controlPoint1: NSPoint(x: 6.1, y: 4.8),
                controlPoint2: NSPoint(x: 6.2, y: 4.4)
            )
            blade.curve(
                to: NSPoint(x: 5.3, y: 3.6),
                controlPoint1: NSPoint(x: 6.0, y: 3.9),
                controlPoint2: NSPoint(x: 5.7, y: 3.6)
            )
            blade.curve(
                to: NSPoint(x: 0.8, y: 1.2),
                controlPoint1: NSPoint(x: 4.0, y: 3.3),
                controlPoint2: NSPoint(x: 2.0, y: 1.8)
            )
            blade.close()
            NSColor.white.setFill()
            blade.fill()
            NSColor.black.withAlphaComponent(0.92).setStroke()
            blade.lineWidth = 1
            blade.lineJoinStyle = .round
            blade.stroke()
            NSGraphicsContext.restoreGraphicsState()
        }

        let hub = NSBezierPath(ovalIn: NSRect(
            x: center.x - 2.1,
            y: center.y - 2.1,
            width: 4.2,
            height: 4.2
        ))
        NSColor.white.setFill()
        hub.fill()
        NSColor.black.withAlphaComponent(0.92).setStroke()
        hub.lineWidth = 1.2
        hub.stroke()
    }
    private static func drawGear(
        center: NSPoint,
        outerRadius: CGFloat,
        rootRadius: CGFloat,
        holeRadius: CGFloat,
        teeth: Int,
        rotation: CGFloat
    ) {
        let path = NSBezierPath()
        let pointsPerTooth = 4
        let pointCount = teeth * pointsPerTooth
        for index in 0..<pointCount {
            let position = index % pointsPerTooth
            let radius: CGFloat = position == 1 || position == 2 ? outerRadius : rootRadius
            let angle = rotation * .pi / 180
                + CGFloat(index) / CGFloat(pointCount) * .pi * 2
                - .pi / 2
            let point = NSPoint(
                x: center.x + cos(angle) * radius,
                y: center.y + sin(angle) * radius
            )
            if index == 0 { path.move(to: point) }
            else { path.line(to: point) }
        }
        path.close()
        // A light outside edge keeps the teeth visible on a dark menu bar,
        // including when WidgetKit reuses a PNG across appearance changes.
        NSColor.white.setStroke()
        path.lineWidth = 1.1
        path.lineJoinStyle = .round
        path.stroke()
        NSColor.black.withAlphaComponent(0.94).setFill()
        path.fill()

        let hole = NSBezierPath(ovalIn: NSRect(
            x: center.x - holeRadius,
            y: center.y - holeRadius,
            width: holeRadius * 2,
            height: holeRadius * 2
        ))
        NSColor.white.setFill()
        hole.fill()
        NSColor.black.withAlphaComponent(0.88).setStroke()
        hole.lineWidth = 0.8
        hole.stroke()
    }

    static func png(_ face: Face, _ lamp: Lamp) -> Data? {
        let raster = paint(face, lamp).representations.first as? NSBitmapImageRep
        return raster?.representation(using: .png, properties: [:])
    }
}
