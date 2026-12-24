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
            precondition(speeds[0] > speeds[1] && speeds[1] > speeds[2] && speeds[2] > 0)
            precondition(rates[0] > rates[1] && rates[1] > rates[2] && rates[2] > 0)
            if face == .rotor { precondition(speeds == [740, 310, 80] && rates == [30, 28, 24]) }
            if face == .cogs { precondition(speeds == [300, 140, 30] && rates == [30, 24, 12]) }
            let width = Beacon.paint(face, .clear).size.width
            let period: CGFloat = face == .rotor ? .pi / 2 : 2 * .pi
            let steps = switch face {
            case .satellite, .rotor: 72
            case .cogs: 120
            default: 48
            }
            for lamp in lamps {
                let cycle = IconFrames.cycle(face, lamp)
                precondition(cycle.images.count == steps)
                precondition(abs(cycle.duration * face.degreesPerSecond(lamp) - period * 180 / .pi) < 1e-6)
                precondition(cycle.images.allSatisfy { $0.width == Int(width) * 2 && $0.height == 36 })
                var frames = Set<Data>()
                for n in 0..<72 {
                    let turn = CGFloat(n) * .pi / 36
                    let icon = Beacon.paint(face, lamp, turn: turn)
                    precondition(icon.size == NSSize(width: width, height: 18))
                    let pixels = icon.representations[0] as! NSBitmapImageRep
                    precondition(pixels.pixelsHigh == 36 && pixels.pixelsWide == 2 * Int(width))
                    checkEdges(pixels, face: face, phase: n)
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
        print("PASS  ten icons, three speeds, 2,160 animation frames and light/dark previews")
    }

    private static func checkSatellite(_ pixels: NSBitmapImageRep, lamp: Lamp, phase: CGFloat) {
        // In the 2× bitmap, a clockwise orbit starts just above 2 o'clock.
        let angle = CGFloat.pi / 5 - phase
        let dx = 11.8 * cos(angle), dy = 11.8 * sin(angle)
        let bead = pixels.colorAt(x: Int(18 + dx), y: Int(18 - dy))!.usingColorSpace(.sRGB)!
        let ring = pixels.colorAt(x: Int(18 - dx), y: Int(18 + dy))!.usingColorSpace(.sRGB)!
        precondition(pixels.colorAt(x: 18, y: 18)!.alphaComponent == 0)
        precondition(ring.alphaComponent > 0.95 && ring.blueComponent > ring.redComponent)
        precondition(bead.alphaComponent > 0.95)
        switch lamp {
        case .working: precondition(bead.redComponent > 0.7 && bead.greenComponent < 0.6)
        case .pending: precondition(bead.redComponent > 0.7 && bead.greenComponent > 0.6)
        case .clear: precondition(bead.greenComponent > bead.redComponent)
        }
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
