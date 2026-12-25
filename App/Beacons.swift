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
    // One full cycle is a turn, a heartbeat or a complete gesture.
    private func motion(_ lamp: Lamp) -> (degrees: Double, fps: Double) {
        switch (self, lamp) {
        case (.satellite, .working): return (300, 30)
        case (.satellite, .pending): return (120, 24)
        case (.satellite, .clear):   return (0, 30) // A single checkmark replaces continuous motion.
        case (.rotor, .working): return (740, 30)
        case (.rotor, .pending): return (310, 28)
        case (.rotor, .clear):   return (80, 24)
        case (.cogs, .working):  return (300, 30)
        case (.cogs, .pending):  return (140, 24)
        case (.cogs, .clear):    return (30, 12)
        case (.rocket, .working): return (360, 48)
        case (.rocket, .pending): return (162, 30)
        case (.rocket, .clear):   return (67.5, 18)
        case (.kitten, .working): return (750, 30)  // 0.48 s per bound
        case (.kitten, .pending): return (150, 20)  // 2.4 s to raise and lower a paw
        case (.kitten, .clear):   return (288, 24)  // 1.25 s per walking cycle
        case (.bunny, .working): return (720, 30)  // Two hops per second.
        case (.equalizer, .working), (.bounce, .working): return (540, 30)
        case (.equalizer, .pending), (.bounce, .pending), (.bunny, .pending): return (288, 24)
        case (.equalizer, .clear), (.bounce, .clear), (.bunny, .clear):       return (126, 12)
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
    static func draw(width: CGFloat, height: CGFloat = 18, template: Bool = false, _ render: (CGContext) -> Void) -> NSImage {
        let extent = NSSize(width: ceil(width), height: ceil(height))
        let pixels = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(extent.width) * 2, pixelsHigh: Int(extent.height) * 2,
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
        case .terminal, .idea: 22
        case .satellite: 18
        case .rocket, .equalizer, .bounce, .bunny: 24
        case .kitten: Kitten.size.width
        }
    }

    static func height(_ face: Face) -> CGFloat {
        face == .kitten ? Kitten.size.height : 18
    }

    static func paint(_ face: Face, _ lamp: Lamp, turn: CGFloat? = nil, sampled: Bool = true) -> NSImage {
        MenuImage.draw(width: width(face), height: height(face)) { g in
            if face == .satellite && !sampled {
                drawSatellite(in: g, lamp: .clear, phase: 0)
            } else {
                draw(face, lamp, turn: turn, in: g)
            }
        }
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
            if lamp == .clear {
                drawCheck(in: g, progress: turn.map { min(1, $0 / (2 * .pi)) } ?? 1)
            } else {
                drawSatellite(in: g, lamp: lamp, phase: phase)
            }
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
        case .rocket:
            drawRocket(in: g, lamp: lamp, phase: phase)
        case .equalizer:
            drawEqualizer(in: g, phase: phase, amount: amount)
        case .bounce:
            drawBounce(in: g, phase: phase, amount: amount)
        case .bunny:
            drawBunny(in: g, lamp: lamp, phase: phase)
        case .kitten:
            Kitten.draw(in: g, lamp: lamp, phase: phase)
        }
    }

    // The app already ships the master artwork as Orbit.icns. The standalone
    // Swift checks run from the project root and use its PNG source instead.
    private static let satelliteTexture: CGImage? = {
        let url = Bundle.main.bundleURL.pathExtension == "app"
            ? Bundle.main.url(forResource: "Orbit", withExtension: "icns")
            : URL(fileURLWithPath: "Project/Orbit.png")
        guard let url, let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 256,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }()

    private static func drawSatellite(in g: CGContext, lamp: Lamp, phase: CGFloat) {
        let center = CGPoint(x: 9, y: 9)
        let radius: CGFloat = 6.45
        let angle = .pi / 5 - phase
        // In the 1254px master, the ring is centered at (620, 628) with a
        // 333px radius. Rotate its actual glass and copper reflections with the gap.
        let sourceAngle: CGFloat = 0.665
        let scale = radius / 333
        let bounds = CGRect(x: -620 * scale, y: -626 * scale, width: 1254 * scale, height: 1254 * scale)
        let ring = CGMutablePath()
        ring.addArc(center: .zero, radius: radius, startAngle: sourceAngle + 0.52,
                    endAngle: sourceAngle - 0.52, clockwise: false)
        g.saveGState()
        g.translateBy(x: center.x, y: center.y)
        g.rotate(by: angle - sourceAngle)
        let rim = NSColor(srgbRed: 0.09, green: 0.25, blue: 0.62, alpha: 0.86)
        g.setStrokeColor(rim.cgColor)
        g.interpolationQuality = .high
        func glass(_ path: CGPath, rotation: CGFloat = 0) {
            g.saveGState()
            g.addPath(path)
            g.setLineWidth(2.06)
            g.replacePathWithStrokedPath()
            g.clip()
            if let image = satelliteTexture {
                g.rotate(by: rotation)
                g.draw(image, in: bounds)
            } else {
                g.setFillColor(NSColor.systemBlue.cgColor)
                g.fill(bounds)
            }
            g.restoreGState()
        }
        if lamp == .clear {
            // While loading, close the gap with glass from the opposite side.
            let circle = CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius)
            g.setLineWidth(2.62)
            g.strokeEllipse(in: circle)
            glass(CGPath(ellipseIn: circle, transform: nil), rotation: .pi)
        } else {
            g.setLineWidth(2.62)
            g.addPath(ring)
            g.strokePath()
        }
        glass(ring)
        g.restoreGState()

        guard lamp != .clear else { return }
        let bead = CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
        let tint = lamp == .working
            ? NSColor(srgbRed: 1.00, green: 0.26, blue: 0.06, alpha: 1)
            : NSColor(srgbRed: 1.00, green: 0.76, blue: 0.00, alpha: 1)
        let colors = [tint.highlight(withLevel: 0.88)!, tint, tint.shadow(withLevel: 0.27)!, tint]
        let lens = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                              colors: colors.map(\.cgColor) as CFArray, locations: [0, 0.46, 0.8, 1])!
        g.setFillColor(tint.shadow(withLevel: 0.4)!.cgColor)
        g.fillEllipse(in: CGRect(x: bead.x - 1.95, y: bead.y - 1.95, width: 3.9, height: 3.9))
        g.drawRadialGradient(lens, startCenter: CGPoint(x: bead.x - 0.56, y: bead.y + 0.86),
                             startRadius: 0, endCenter: bead, endRadius: 1.77, options: [])
    }

    private static func drawCheck(in g: CGContext, progress: CGFloat) {
        // Fill the orbit from its rim, then trace the two legs at a steady pen speed.
        let fill = min(1, progress / 0.42)
        let outer = CGRect(x: 1.25, y: 1.25, width: 15.5, height: 15.5)
        let hole = 4.65 * pow(1 - fill, 2)
        g.saveGState()
        g.addEllipse(in: outer)
        if hole > 0 { g.addEllipse(in: outer.insetBy(dx: 7.75 - hole, dy: 7.75 - hole)) }
        g.clip(using: .evenOdd)
        let color = CGGradient(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colorComponents: [
            0.27, 0.91, 0.65, 1, 0.02, 0.72, 0.45, 1, 0.00, 0.53, 0.36, 1
        ], locations: nil, count: 3)!
        g.drawLinearGradient(color, start: CGPoint(x: 6, y: 17), end: CGPoint(x: 12, y: 1),
                             options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        g.restoreGState()
        g.setStrokeColor(NSColor(srgbRed: 0, green: 0.36, blue: 0.29, alpha: 0.86).cgColor)
        g.setLineWidth(0.65)
        g.strokeEllipse(in: outer)
        let pen = min(1, max(0, (progress - 0.24) / 0.64))
        guard pen > 0 else { return }
        let a = CGPoint(x: 4.9, y: 9.05), b = CGPoint(x: 7.8, y: 6.1), c = CGPoint(x: 13.25, y: 12)
        func line(_ start: CGPoint, _ end: CGPoint, _ fraction: CGFloat) {
            g.addLine(to: CGPoint(x: start.x + (end.x - start.x) * fraction,
                                  y: start.y + (end.y - start.y) * fraction))
        }
        g.setLineWidth(2.1)
        g.setStrokeColor(NSColor.white.cgColor)
        g.move(to: a)
        line(a, b, min(1, 3 * pen))
        if pen > 1 / 3 { line(b, c, (3 * pen - 1) / 2) }
        g.strokePath()
    }

    // The white keyline keeps monochrome strokes visible on dark menu bars.
    private static func outlined(_ path: CGPath, in g: CGContext, width: CGFloat) {
        for (weight, color) in [(width + 1.2, NSColor.white), (width, NSColor.black)] {
            g.setStrokeColor(color.cgColor)
            g.setLineWidth(weight)
            g.addPath(path)
            g.strokePath()
        }
    }

    private static func silhouette(_ path: CGPath, in g: CGContext) {
        g.setStrokeColor(NSColor.white.cgColor)
        g.setLineWidth(1.4)
        g.addPath(path)
        g.strokePath()
        g.setFillColor(NSColor.black.cgColor)
        g.addPath(path)
        g.fillPath()
    }

    private static func drawRocket(in g: CGContext, lamp: Lamp, phase: CGFloat) {
        // Local x is the fixed nose-to-tail axis. Project radial features onto y
        // and use their z depth to decide which ones pass in front of the hull.
        g.translateBy(x: 12, y: 9)
        g.rotate(by: .pi / 4)

        let jets = CGMutablePath()
        let count = lamp == .working ? 3 : (lamp == .pending ? 2 : 1)
        for i in 0..<count {
            let offset = CGFloat(i) - CGFloat(count - 1) / 2
            let y = 1.8 * offset
            let length: CGFloat = count == 1 ? 1.5 : 3.45 - abs(y)
            let flicker = 0.36 * sin(phase * 5 + CGFloat(i) * 2)
            jets.move(to: CGPoint(x: -6.45, y: y))
            jets.addLine(to: CGPoint(x: -6.45 - length - flicker, y: y))
        }
        outlined(jets, in: g, width: 1.05)

        func metal(_ path: CGPath, radius: CGFloat) {
            let silver = CGGradient(colorSpace: CGColorSpaceCreateDeviceGray(), colorComponents: [
                0.30, 1, 0.73, 1, 1, 1, 0.82, 1, 0.42, 1
            ], locations: [0, 0.23, 0.64, 0.84, 1], count: 5)!
            g.saveGState()
            g.addPath(path)
            g.clip()
            g.drawLinearGradient(silver, start: CGPoint(x: 0, y: -radius), end: CGPoint(x: 0, y: radius),
                                 options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            g.restoreGState()
        }

        let nozzle = CGMutablePath()
        nozzle.addLines(between: [CGPoint(x: -3, y: 1.65), CGPoint(x: -5.4, y: 1.98),
                                  CGPoint(x: -5.4, y: -1.98), CGPoint(x: -3, y: -1.65)])
        nozzle.closeSubpath()
        silhouette(nozzle, in: g)
        g.setStrokeColor(NSColor.white.cgColor)
        g.setLineWidth(0.55)
        g.move(to: CGPoint(x: -4.15, y: -1.97))
        g.addLine(to: CGPoint(x: -4.15, y: 1.97))
        g.strokePath()

        let fins = (0..<3).map { phase + CGFloat($0) * 2 * .pi / 3 }
        func fin(_ angle: CGFloat, rim: Bool = false) {
            let side = sin(angle)
            let thickness = 0.35 + 0.57 * abs(cos(angle))
            let blade = CGMutablePath()
            blade.move(to: CGPoint(x: -0.85, y: 2.50 * side))
            blade.addQuadCurve(to: CGPoint(x: -4.25, y: 5.25 * side),
                               control: CGPoint(x: -1.75, y: 5.25 * side))
            blade.addLine(to: CGPoint(x: -3.05, y: 1.98 * side))
            blade.closeSubpath()
            let color = rim ? NSColor.white : .black
            g.setLineWidth(thickness + (rim ? 1.2 : 0))
            g.setStrokeColor(color.cgColor)
            g.setFillColor(color.cgColor)
            g.addPath(blade)
            g.drawPath(using: .fillStroke)
        }
        for angle in fins { fin(angle, rim: true) }

        let hull = CGMutablePath()
        hull.move(to: CGPoint(x: -3.55, y: 2.1))
        hull.addCurve(to: CGPoint(x: 9.6, y: 0), control1: CGPoint(x: 1, y: 3.76),
                      control2: CGPoint(x: 6.9, y: 2.42))
        hull.addCurve(to: CGPoint(x: -3.55, y: -2.1), control1: CGPoint(x: 6.9, y: -2.42),
                      control2: CGPoint(x: 1, y: -3.76))
        hull.closeSubpath()
        g.addPath(hull)
        g.setLineWidth(2.25)
        g.setStrokeColor(NSColor.white.cgColor)
        g.strokePath()
        for angle in fins where cos(angle) <= 0 { fin(angle) }
        metal(hull, radius: 2.83)
        g.saveGState()
        g.addPath(hull)
        g.clip()
        g.setFillColor(NSColor.black.cgColor)
        g.fill(CGRect(x: -3.2, y: -4, width: 1.15, height: 8))
        g.move(to: CGPoint(x: 5.35, y: 3))
        g.addQuadCurve(to: CGPoint(x: 5.35, y: -3), control: CGPoint(x: 6.1, y: 0))
        g.addLine(to: CGPoint(x: 10, y: 0))
        g.fillPath()

        // Project the three windows on the visible half of the cylinder.
        // The larger forward window is a visual reference for a full revolution.
        for (index, angle) in fins.enumerated() where cos(angle) > 0.01 {
            let radius: CGFloat = index == 0 ? 1.63 : 1.32
            g.saveGState()
            g.translateBy(x: 2.05, y: 2.65 * sin(angle))
            g.scaleBy(x: 1, y: cos(angle))
            g.setFillColor(NSColor.white.cgColor)
            let lens = CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2)
            g.fillEllipse(in: lens.insetBy(dx: -0.47, dy: -0.47))
            g.setFillColor(NSColor.black.cgColor)
            g.fillEllipse(in: lens)
            g.setFillColor(NSColor.white.cgColor)
            g.fillEllipse(in: CGRect(x: -0.72, y: 0.12, width: 0.9, height: 0.9))
            g.restoreGState()
        }
        g.restoreGState()
        g.setLineWidth(1.05)
        g.setStrokeColor(NSColor.black.cgColor)
        g.addPath(hull)
        g.strokePath()
        for angle in fins where cos(angle) > 0 { fin(angle) }
    }

    private static func drawEqualizer(in g: CGContext, phase: CGFloat, amount: CGFloat) {
        let bars = CGMutablePath()
        for i in 0..<5 {
            let offset = CGFloat(i - 2)
            let swell = 0.5 + 0.5 * cos(phase - offset * 1.8)
            let half = 1.9 + (4.85 - 0.6 * abs(offset)) * swell * amount
            bars.move(to: CGPoint(x: 12 + 4.5 * offset, y: 9 - half + 1))
            bars.addLine(to: CGPoint(x: 12 + 4.5 * offset, y: 9 + half - 1))
        }
        outlined(bars, in: g, width: 2.55)
    }

    private static func drawBounce(in g: CGContext, phase: CGFloat, amount: CGFloat) {
        for i in 0..<3 {
            let x = 5 + 7 * CGFloat(i)
            let t = (phase / (2 * .pi) + 0.5 - CGFloat(i) * 0.18 + 1)
                .truncatingRemainder(dividingBy: 1)
            let height = 4 * t * (1 - t) * amount
            let squash = max(0, 1 - height * 6)
            let rx = 2.6 + 0.55 * squash
            let ry = 2.6 - 0.65 * squash
            let y = 2.45 + 8.8 * height
            let shadow = 2.5 - 1.25 * height
            g.setFillColor(NSColor.gray.cgColor)
            g.fillEllipse(in: CGRect(x: x - shadow, y: 1.25, width: shadow * 2, height: 1))
            silhouette(CGPath(ellipseIn: CGRect(x: x - rx, y: y, width: rx * 2, height: ry * 2),
                              transform: nil), in: g)
        }
    }

    private static func drawBunny(in g: CGContext, lamp: Lamp, phase: CGFloat) {
        let running = lamp == .working, asleep = lamp == .clear
        let beat = (1 + cos(phase)) / 2
        let lift = beat * (running ? 2.5 : 1.5)
        let back: CGFloat = running ? 3 + lift : 2
        let brow: CGFloat = running ? 7.5 + lift : (asleep ? 7 : 9) + lift
        let face: CGFloat = running ? 14 : (asleep ? 13 : 12)
        func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
            func snap(_ v: CGFloat) -> CGFloat { (v * 2).rounded() / 2 }
            return CGRect(x: snap(x), y: snap(y), width: snap(w), height: snap(h))
        }

        var fur = [box(3, back + 2, 3, 2), box(3.5, back + 1.5, 1.5, 3),
                   box(6, back + 1, 9, 3), box(7, back, 8, 5),
                   box(8, back + 4, 4, 1 + (running ? 0 : lift)),
                   box(face, brow - 5, 6, 5), box(face - 1, brow - 4, 8, 3),
                   box(face + 1, brow, 4, 1)]
        let lag = sin(phase)
        switch lamp {
        case .working:
            fur += [box(7 - beat * 4, back - 1, 5, 1.5), box(14 + beat * 3, back - 1, 4, 1.5)]
            fur += [box(face - 2, brow, 3, 2), box(face - 4, brow + 1, 3, 2), box(face - 3, brow, 1, 1),
                    box(face - 6, brow + 1.5, 3, 2.5 - lag),
                    box(face + 2, brow, 2, 4), box(face + 1, brow + 3, 2, 2),
                    box(face, brow + 3, 2, 2 + lag)]
        case .pending:
            fur.append(box(14, 2 + lift, 3, 2))
            for side: CGFloat in [-1, 1] {
                let x = face + 2 + side * 2
                fur += [box(x, brow, 2, 3), box(x + side + lag, brow + 2, 2, 3)]
            }
        case .clear:
            fur.append(box(14, 2, 3, 2))
            fur += [box(face - 1, brow + 2, 4, 2), box(face + 1, brow, 3, 3),
                    box(face - 3, brow + 3, 3, 1.5 + lag),
                    box(face - 4, brow, 6, 2), box(face - 6, brow + 1, 3, 2 - lag)]
        }
        let z = [box(18, 11 + lift, 4, 1), box(19, 12 + lift, 1, 1),
                 box(20, 13 + lift, 1, 1), box(18, 14 + lift, 4, 1)]
        // A half-point white rim keeps the silhouette legible on dark menu bars.
        for (pad, color) in [(1.5, NSColor.white), (1, .black), (0, .white)] {
            g.setFillColor(color.cgColor)
            if asleep && pad > 0 { g.fill(z.map { $0.insetBy(dx: 1 - pad, dy: 1 - pad) }) }
            g.fill(fur.map { $0.insetBy(dx: -pad, dy: -pad) })
        }
        g.setFillColor(NSColor.black.cgColor)
        g.fill(box(face + 6, brow - 3, 1, 1))
        g.fill(asleep ? box(face + 2, brow - 3, 2, 1) : box(face + 3, brow - 2, 1.5, 2))
        g.fill(box(10, back, 1, 2))
        g.fill(box(8, back + 2, 2, 1))
        g.fill(box(5, back + 2, 1, 2))
        if lamp == .pending {
            g.fill(box(14, back + lift, 1, 2))
            g.fill(box(15, back + lift + 2, 2, 1))
        } else {
            if asleep { g.fill(box(face - 3, brow + 2, 4, 1)) }
            g.fill(box(face - 4, brow - 1, 3, 1))
        }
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

    static func png(_ face: Face, _ lamp: Lamp, sampled: Bool = true) -> Data? {
        let raster = paint(face, lamp, sampled: sampled).representations.first as? NSBitmapImageRep
        return raster?.representation(using: .png, properties: [:])
    }
}
