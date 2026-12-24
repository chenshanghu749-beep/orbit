import SwiftUI

@main
enum BeaconChecks {
    static let lamps: [Lamp] = [.working, .pending, .clear]

    @MainActor static func main() throws {
        precondition(Face.allCases.count == 10)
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
            } else {
                precondition(speeds[0] > speeds[1] && speeds[1] > speeds[2] && speeds[2] > 0)
                precondition(rates[0] > rates[1] && rates[1] > rates[2] && rates[2] > 0)
            }
            if face == .rotor { precondition(speeds == [740, 310, 80] && rates == [30, 28, 24]) }
            if face == .cogs { precondition(speeds == [300, 140, 30] && rates == [30, 24, 12]) }
            if face == .rocket { precondition(speeds == [360, 162, 67.5] && rates == [48, 30, 18]) }
            let width = Beacon.paint(face, .clear).size.width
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
                    precondition(cycle.images.count == steps)
                    precondition(abs(cycle.duration * face.degreesPerSecond(lamp) - period * 180 / .pi) < 1e-6)
                }
                precondition(cycle.images.allSatisfy { $0.width == Int(width) * 2 && $0.height == 36 })
                var frames = Set<Data>()
                for n in 0..<72 {
                    let turn = CGFloat(n) * .pi / 36
                    let icon = Beacon.paint(face, lamp, turn: turn)
                    precondition(icon.size == NSSize(width: width, height: 18))
                    let pixels = icon.representations[0] as! NSBitmapImageRep
                    precondition(pixels.pixelsHigh == 36 && pixels.pixelsWide == 2 * Int(width))
                    checkEdges(pixels, face: face, phase: n)
                    if face == .rocket { checkRocket(pixels, lamp: lamp, phase: n) }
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
        print("PASS  ten icons, three states, 2,160 animation frames and light/dark previews")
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
                                    .frame(width: 52, height: 18)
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
