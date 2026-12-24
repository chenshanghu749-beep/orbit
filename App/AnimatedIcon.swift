import AppKit
import SwiftUI
import QuartzCore

@MainActor
enum IconFrames {
    struct Cycle {
        let images: [CGImage]
        let duration: TimeInterval
    }

    static func cycle(_ face: Face, _ lamp: Lamp) -> Cycle {
        // Four identical blades repeat every quarter turn, with 72 steps per 90°.
        let degrees: Double = face == .rotor ? 90 : 360
        let count = switch face {
        case .rotor, .satellite: 72
        case .cogs: 120
        default: 48
        }
        let images = (0..<count).compactMap { index -> CGImage? in
            let angle = Double(index) / Double(count) * degrees * .pi / 180
            let image = Beacon.paint(face, lamp, turn: angle)
            return (image.representations.first as? NSBitmapImageRep)?.cgImage
        }
        return Cycle(images: images, duration: degrees / face.degreesPerSecond(lamp))
    }
}

/// Let Core Animation advance the icon without asking AppKit to recapture
/// the entire status item (including its text) on every attached screen.
final class BadgeView: NSView {
    private let artwork = CALayer()
    private var size = NSSize.zero
    private struct Playback: Equatable {
        let face: Face
        let lamp: Lamp
        let moving: Bool
    }
    private var current: Playback?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        positionArtwork()
    }

    private func positionArtwork() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let button = superview as? NSStatusBarButton {
            let rect = button.cell?.imageRect(forBounds: button.bounds) ?? bounds
            artwork.frame = CGRect(x: rect.minX, y: (bounds.height - size.height) / 2,
                                   width: size.width, height: size.height)
        } else {
            artwork.frame = bounds
        }
        CATransaction.commit()
    }

    func showStill(_ image: NSImage) {
        current = nil
        size = image.size
        if artwork.superlayer == nil {
            wantsLayer = true
            artwork.contentsScale = 2
            artwork.contentsGravity = .resizeAspect
            layer?.addSublayer(artwork)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        artwork.removeAnimation(forKey: "playback")
        artwork.contents = (image.representations.first as? NSBitmapImageRep)?.cgImage
        positionArtwork()
        CATransaction.commit()
    }

    func show(_ face: Face, _ lamp: Lamp, moving: Bool) {
        let next = Playback(face: face, lamp: lamp, moving: moving)
        guard current != next || artwork.superlayer == nil else { return }
        let old = current?.face == face ? artwork.animation(forKey: "playback") : nil
        showStill(Beacon.paint(face, lamp))
        current = next
        guard moving else { return }
        let cycle = IconFrames.cycle(face, lamp)
        guard !cycle.images.isEmpty else { return }
        let motion = CAKeyframeAnimation(keyPath: "contents")
        motion.values = cycle.images
        motion.calculationMode = .discrete
        motion.duration = cycle.duration
        motion.repeatCount = .infinity
        let fps = Float(face.frameRate(lamp))
        motion.preferredFrameRateRange = CAFrameRateRange(minimum: min(12, fps), maximum: fps, preferred: fps)
        let now = artwork.convertTime(CACurrentMediaTime(), from: nil)
        motion.beginTime = now
        if let old, old.duration > 0 {
            let phase = ((now - old.beginTime) / old.duration).truncatingRemainder(dividingBy: 1)
            motion.beginTime -= phase * motion.duration
        }
        artwork.add(motion, forKey: "playback")
    }
}

struct AnimatedIcon: View {
    let face: Face
    let lamp: Lamp
    let playing: Bool
    var height: CGFloat = 18
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Player: NSViewRepresentable {
        let face: Face
        let lamp: Lamp
        func makeNSView(context: Context) -> BadgeView { BadgeView() }
        func updateNSView(_ view: BadgeView, context: Context) {
            view.show(face, lamp, moving: true)
        }
    }

    var body: some View {
        Group {
            if playing && !reduceMotion {
                Player(face: face, lamp: lamp)
            } else {
                Image(nsImage: Beacon.paint(face, lamp))
                    .resizable().interpolation(.high).aspectRatio(contentMode: .fit)
            }
        }
        .frame(width: height * Beacon.width(face) / 18, height: height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
