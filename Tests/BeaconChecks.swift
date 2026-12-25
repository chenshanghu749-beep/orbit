import SwiftUI

@main
enum BeaconChecks {
    static let lamps: [Lamp] = [.working, .pending, .clear]

    @MainActor static func main() async throws {
        _ = NSApplication.shared
        try await checkMenuSnapshots()
        precondition(Face.allCases.count == 11)
        for face in Face.allCases {
            let snapshots = lamps.compactMap { Beacon.png(face, $0) }
            precondition(Set(snapshots).count == 3, "Identical poses for \(face)")
            let speeds = lamps.map(face.degreesPerSecond)
            let rates = lamps.map(face.frameRate)
            if face == .satellite {
                precondition(speeds == [300, 120, 0] && rates == [30, 24, 30])
                let loading = Beacon.paint(.satellite, .clear, sampled: false).representations[0] as! NSBitmapImageRep
                precondition(loading.colorAt(x: 18, y: 18)!.alphaComponent == 0)
                precondition(Beacon.png(.satellite, .clear, sampled: false) != snapshots[2])
            } else if face == .kitten {
                // Sitting should be calmer than walking, even though a tool is pending.
                let seconds = lamps.map { IconFrames.cycle(.kitten, $0).duration }
                precondition(seconds[0] < seconds[2] && seconds[2] < seconds[1])
                precondition(rates == [30, 20, 24])
            } else {
                precondition(speeds[0] > speeds[1] && speeds[1] > speeds[2] && speeds[2] > 0)
                precondition(rates[0] > rates[1] && rates[1] > rates[2] && rates[2] > 0)
            }
            if face == .rotor { precondition(speeds == [740, 310, 80] && rates == [30, 28, 24]) }
            if face == .cogs { precondition(speeds == [300, 140, 30] && rates == [30, 24, 12]) }
            if face == .rocket { precondition(speeds == [360, 162, 67.5] && rates == [48, 30, 18]) }
            let width = Beacon.paint(face, .clear).size.width
            let height: CGFloat = face == .kitten ? 22 : 18
            let period: CGFloat = face == .rotor ? .pi / 2 : 2 * .pi
            let steps = switch face {
            case .satellite, .rotor: 72
            case .rocket: 96
            case .cogs: 120
            default: 48
            }
            for lamp in lamps {
                let cycle = IconFrames.cycle(face, lamp)
                if face == .satellite && lamp == .clear {
                    precondition(cycle.images.count == 16 && cycle.duration == 16.0 / 30)
                } else {
                    let expected = face == .kitten ? (lamp == .pending ? 24 : 8) : steps
                    precondition(cycle.images.count == expected)
                    precondition(abs(cycle.duration * face.degreesPerSecond(lamp) - period * 180 / .pi) < 1e-6)
                }
                precondition(cycle.images.allSatisfy { $0.width == Int(width) * 2 && $0.height == Int(height) * 2 })
                var frames = Set<Data>()
                for n in 0..<72 {
                    let turn = CGFloat(n) * .pi / 36
                    let icon = Beacon.paint(face, lamp, turn: turn)
                    precondition(icon.size == NSSize(width: width, height: height))
                    let pixels = icon.representations[0] as! NSBitmapImageRep
                    precondition(pixels.pixelsHigh == 2 * Int(height) && pixels.pixelsWide == 2 * Int(width))
                    checkEdges(pixels, face: face, phase: n)
                    if face == .rocket { checkRocket(pixels, lamp: lamp, phase: n) }
                    if face == .kitten { checkKitten(pixels, lamp: lamp, phase: n) }
                    if [.rocket, .equalizer, .bounce, .bunny].contains(face) {
                        checkMonochrome(pixels)
                    }
                    if face == .satellite {
                        checkSatellite(pixels, lamp: lamp, phase: turn)
                    }
                    if face == .lights {
                        for (index, lens) in lamps.enumerated() {
                            let color = pixels.colorAt(x: 17 + 24 * index, y: 18)!
                            let brightness = max(color.redComponent, color.greenComponent, color.blueComponent)
                            precondition(lens == lamp ? brightness > 0.6 : brightness < 0.3,
                                         "Unexpected traffic light brightness")
                        }
                    }
                    let bytes = Data(bytes: pixels.bitmapData!, count: pixels.bytesPerRow * pixels.pixelsHigh)
                    frames.insert(bytes)
                }
                precondition(frames.count >= 6, "No motion for \(face) \(lamp)")
            }
        }
        try preview()
        print("PASS  11 icons, three states, 2,376 animation frames, multi-display snapshots and light/dark previews")
    }

    private static func checkKitten(_ pixels: NSBitmapImageRep, lamp: Lamp, phase: Int) {
        precondition(pixels.pixelsWide == 48 && pixels.pixelsHigh == 44)
        func hasFur(_ xs: Range<Int>, _ ys: Range<Int>) -> Bool {
            ys.contains { y in xs.contains { x in pixels.colorAt(x: x, y: y)!.alphaComponent == 1 } }
        }
        switch lamp {
        case .working:
            guard phase == 0 else { return }
            // Sample the centers of the original 33 × 28 cells at 125% scale.
            func center(_ cell: Int) -> Int { Int((Double(cell) + 0.5) * 1.25) }
            precondition(hasFur(3..<4, 4..<39) && hasFur(43..<44, 4..<39))
            precondition(hasFur(3..<44, 4..<5) && hasFur(3..<44, 38..<39))
            let counts = [3, 5, 6, 6, 4, 4, 4, 10, 16, 20, 25, 25, 26, 25,
                          26, 26, 27, 26, 26, 25, 24, 22, 20, 15, 11, 8, 6, 2]
            for (y, expected) in counts.enumerated() {
                let cells = (0..<33).filter { pixels.colorAt(x: 3 + center($0), y: 4 + center(y))!.alphaComponent != 0 }
                precondition(cells.count == expected,
                             "Tabby silhouette changed at row \(y)")
            }
            // Tail, whisker, paw, eyes, nose, white blaze and alternating forehead stripes.
            let samples = [(31, 0, 0x4A3420), (0, 16, 0x4A3420), (13, 27, 0x4A3420),
                           (3, 16, 0x5F4E42), (7, 17, 0x5F4E42), (4, 18, 0xD09BA8),
                           (5, 14, 0xFEFCF7), (6, 14, 0xBF885A), (7, 14, 0xF6C390)]
            for (x, y, rgb) in samples {
                var rgba = [Int](repeating: 0, count: 4)
                pixels.getPixel(&rgba, atX: 3 + center(x), y: 4 + center(y))
                let expected = [rgb >> 16, rgb >> 8 & 255, rgb & 255]
                precondition(rgba[3] == 255 && zip(rgba, expected).allSatisfy { abs($0 - $1) <= 8 },
                             "Tabby reference color changed at (\(x), \(y))")
            }
            for y in 39...41 {
                precondition(pixels.colorAt(x: 18, y: y)!.alphaComponent > 0, "Missing ground shadow")
            }
        case .pending:
            precondition(hasFur(8..<32, 37..<39), "Sitting kitten must stay grounded")
            let rows = (1..<27).filter { hasFur(32..<46, $0..<($0 + 1)) }
            precondition(rows.count >= 7 && zip(rows, rows.dropFirst()).contains { $1 - $0 > 1 },
                         "Question mark must have a separate dot")
        case .clear:
            precondition(hasFur(32..<46, 2..<13), "Walking kitten must keep its tail up")
            precondition(hasFur(6..<38, 37..<39), "Walking kitten has no planted foot")
        }
    }

    @MainActor private static func checkMenuSnapshots() async throws {
        // A second menu bar can receive button snapshots without the presentation
        // layer of the live status item. Exercise the actual image it receives.
        let button = NSStatusBarButton(frame: NSRect(x: 0, y: 0, width: 64, height: 24))
        let window = NSWindow(contentRect: button.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleNone
        button.alignment = .left
        button.isBordered = false
        window.contentView = button
        let badge = BadgeView(frame: button.bounds)
        button.addSubview(badge)
        func strip(_ x: CGFloat) -> NSImage {
            MenuImage.draw(width: 60, template: true) { context in
                context.setFillColor(NSColor.black.cgColor)
                context.fill(CGRect(x: x, y: 5, width: 8, height: 6))
            }
        }
        func pixels(dark: Bool = false) -> NSBitmapImageRep {
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.displayIfNeeded()
            button.layoutSubtreeIfNeeded()
            let bitmap = button.bitmapImageRepForCachingDisplay(in: button.bounds)!
            button.cacheDisplay(in: button.bounds, to: bitmap)
            return bitmap
        }
        func ink(_ bitmap: NSBitmapImageRep, at x: Int) -> NSColor {
            let image = button.cell!.imageRect(forBounds: button.bounds)
            let scale = CGFloat(bitmap.pixelsWide) / button.bounds.width
            return bitmap.colorAt(x: Int((image.minX + CGFloat(x)) * scale), y: bitmap.pixelsHigh / 2)!
                .usingColorSpace(.sRGB)!
        }
        badge.show(.kitten, .working, moving: true, snapshots: true)
        badge.setMenuTemplate(strip(36))
        let initial = button.image!
        let layer = badge.layer!.sublayers!.first!
        let first = pixels()
        precondition(layer.frame.size == CGSize(width: 24, height: 22))
        precondition(layer.frame.midY == button.bounds.midY && button.bounds.contains(layer.frame))
        try await Task.sleep(for: .milliseconds(220))
        let second = pixels()
        precondition(button.image === initial && initial.isTemplate, "Pose change replaced the menu lettering")
        precondition(layer.animation(forKey: "playback") != nil)
        precondition(first.tiffRepresentation != second.tiffRepresentation, "Frozen badge in secondary menu snapshot")
        let dark = pixels(dark: true)
        precondition(ink(second, at: 38).redComponent < 0.3 && ink(dark, at: 38).redComponent > 0.7)
        badge.setMenuTemplate(strip(48))
        try await Task.sleep(for: .milliseconds(190))
        let afterSlide = pixels()
        precondition(ink(afterSlide, at: 38).alphaComponent == 0)
        precondition(ink(afterSlide, at: 52).alphaComponent > 0.5, "Stale quota overwrote slide")

        badge.show(.rotor, .working, moving: true, snapshots: true, lowPower: true)
        try await Task.sleep(for: .milliseconds(40))
        let slow = pixels().tiffRepresentation
        try await Task.sleep(for: .milliseconds(80))
        precondition(pixels().tiffRepresentation != slow, "Low-power snapshot stopped moving")

        badge.show(.satellite, .working, moving: true, snapshots: true)
        badge.show(.satellite, .clear, moving: true, snapshots: true)
        try await Task.sleep(for: .milliseconds(660))
        let finished = pixels().tiffRepresentation
        try await Task.sleep(for: .milliseconds(100))
        precondition(pixels().tiffRepresentation == finished, "Checkmark kept redrawing after completion")
        badge.show(.rocket, .working, moving: false, snapshots: true)
        let reduced = pixels().tiffRepresentation
        try await Task.sleep(for: .milliseconds(220))
        precondition(layer.animation(forKey: "playback") == nil)
        precondition(pixels().tiffRepresentation == reduced && reduced != finished)
        badge.show(.rocket, .pending, moving: false, snapshots: true)
        precondition(pixels().tiffRepresentation != reduced, "Reduce Motion missed a new state")
        badge.show(.rocket, .working, moving: true)
        precondition(button.image === badge.menuTemplate)
    }

    private static func checkRocket(_ pixels: NSBitmapImageRep, lamp: Lamp, phase: Int) {
        // Sample along a fixed 45° axis in every frame. Only features around the
        // axis (portholes and fins) roll, while the nose and jets stay aligned.
        func point(_ along: CGFloat, _ across: CGFloat) -> NSColor {
            let x = 24 + sqrt(2.0) * (along - across)
            let y = 18 - sqrt(2.0) * (along + across)
            return pixels.colorAt(x: Int(x), y: Int(y))!
        }
        for side: CGFloat in [-1, 1] {
            precondition(point(1, side * 4.5).alphaComponent < 0.1, "Rocket body exceeds its slim profile")
        }
        let nose = point(7.9, 0)
        precondition(nose.alphaComponent > 0.95 && nose.redComponent < 0.15, "Rocket turned away")
        let offsets: [CGFloat] = switch lamp {
        case .working: [-1.8, 0, 1.8]
        case .pending: [-0.9, 0.9]
        case .clear: [0]
        }
        for offset in offsets {
            let plume = point(-7.1, offset)
            precondition(plume.alphaComponent > 0.8 && plume.redComponent < 0.5, "Missing exhaust")
        }
        let gap = point(-7.1, lamp == .working ? 0.9 : (lamp == .pending ? 0 : 1.8))
        precondition(gap.alphaComponent < 0.5 || gap.redComponent > 0.5, "Merged exhaust")
        if phase == 0 { precondition(point(2, 0).redComponent < 0.35) }
        if phase == 12 { precondition(point(2, 0).redComponent > 0.65, "Window did not roll away") }
    }

    private static func checkMonochrome(_ pixels: NSBitmapImageRep) {
        precondition(!pixels.bitmapFormat.contains(.alphaFirst) && pixels.bitsPerPixel == 32)
        for y in 0..<pixels.pixelsHigh {
            let row = pixels.bitmapData! + y * pixels.bytesPerRow
            for i in stride(from: 0, to: pixels.pixelsWide * 4, by: 4) {
                precondition(row[i] == row[i+1] && row[i+1] == row[i+2], "Unexpected color in a monochrome icon")
            }
        }
    }

    private static func checkSatellite(_ pixels: NSBitmapImageRep, lamp: Lamp, phase: CGFloat) {
        if lamp == .clear {
            let green = pixels.colorAt(x: 18, y: 6)!
            precondition(green.greenComponent > green.redComponent)
            if phase >= 2 * .pi * 0.9 {
                // Both strokes of the white checkmark must be visible on the final pose.
                for (x, y) in [(10, 18), (15, 23), (26, 12)] {
                    let mark = pixels.colorAt(x: x, y: y)!
                    precondition(mark.redComponent > 0.9 && mark.alphaComponent > 0.95)
                }
            }
            return
        }
        // In the 2× bitmap, a clockwise orbit starts just above 2 o'clock.
        let angle = CGFloat.pi / 5 - phase
        if phase == 0 {
            let light = pixels.colorAt(x: 8, y: 8)!.usingColorSpace(.sRGB)!
            let dark = pixels.colorAt(x: 27, y: 27)!.usingColorSpace(.sRGB)!
            precondition(light.redComponent > dark.redComponent + 0.35, "Missing app icon reflections")
        }
        let dx = 12.9 * cos(angle), dy = 12.9 * sin(angle)
        let bead = pixels.colorAt(x: Int(18 + dx), y: Int(18 - dy))!.usingColorSpace(.sRGB)!
        let ring = pixels.colorAt(x: Int(18 - dx), y: Int(18 + dy))!.usingColorSpace(.sRGB)!
        precondition(pixels.colorAt(x: 18, y: 18)!.alphaComponent == 0)
        precondition(ring.alphaComponent > 0.95 && ring.blueComponent > ring.redComponent)
        precondition(bead.alphaComponent > 0.95)
        precondition(bead.redComponent > 0.7)
        precondition(lamp == .working ? bead.greenComponent < 0.6 : bead.greenComponent > 0.6)
    }

    private static func checkEdges(_ pixels: NSBitmapImageRep, face: Face, phase: Int) {
        let lastX = pixels.pixelsWide - 1
        let lastY = pixels.pixelsHigh - 1
        for y in 0...lastY {
            for x in [0, lastX] {
                precondition(pixels.colorAt(x: x, y: y)!.alphaComponent == 0,
                             "\(face) horizontal edge, phase \(phase)")
            }
        }
        // The original pinwheel pole and gear rim intentionally meet the 18 pt boundary.
        guard face != .rotor && face != .cogs else { return }
        for x in 0...lastX {
            for y in [0, lastY] {
                precondition(pixels.colorAt(x: x, y: y)!.alphaComponent == 0,
                             "\(face) vertical edge, phase \(phase)")
            }
        }
    }

    @MainActor private static func preview() throws {
        let canvas = HStack(spacing: 0) {
            ForEach([false, true], id: \.self) { dark in
                Grid(horizontalSpacing: 18, verticalSpacing: 18) {
                    GridRow {
                        Text("图标")
                        Text("执行中")
                        Text("等待工具")
                        Text("已就绪")
                    }
                    .foregroundStyle(.secondary)
                    ForEach(Face.allCases, id: \.self) { face in
                        GridRow {
                            Text(face.rawValue)
                            ForEach(lamps.indices, id: \.self) { i in
                                Image(nsImage: Beacon.paint(face, lamps[i]))
                                    .frame(width: 52, height: 22)
                            }
                        }
                    }
                }
                .font(.system(size: 12, weight: .medium))
                .padding(24)
                .environment(\.colorScheme, dark ? .dark : .light)
                .background(dark ? Color(white: 0.13) : .white)
            }
        }
        let renderer = ImageRenderer(content: canvas)
        renderer.scale = 2
        let data = NSBitmapImageRep(cgImage: renderer.cgImage!).representation(using: .png, properties: [:])!
        let directory = URL(fileURLWithPath: "out", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: directory.appending(path: "Beacons.png"))
    }
}
