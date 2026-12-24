import AppKit
import SwiftUI
import QuartzCore

@MainActor
enum IconFrames {
    final class Cycle {
        let images: [CGImage]
        let duration: TimeInterval
        init(images: [CGImage], duration: TimeInterval) {
            self.images = images
            self.duration = duration
        }
    }

    // Reuse the menu and hover frames without retaining the entire gallery.
    private static let cache: NSCache<NSString, Cycle> = {
        let cache = NSCache<NSString, Cycle>()
        cache.totalCostLimit = 6 * 1024 * 1024
        return cache
    }()

    static func cycle(_ face: Face, _ lamp: Lamp) -> Cycle {
        let key = "\(face.rawValue)-\(lamp)" as NSString
        if let saved = cache.object(forKey: key) { return saved }
        // Four identical blades repeat every quarter turn, with 72 steps per 90°.
        let degrees: Double = face == .rotor ? 90 : 360
        let count = switch face {
        case .satellite: lamp == .clear ? 16 : 72
        case .rotor: 72
        case .rocket: 96
        case .cogs: 120
        default: 48
        }
        let images = (0..<count).compactMap { index -> CGImage? in
            let angle = Double(index) / Double(count) * degrees * .pi / 180
            let image = Beacon.paint(face, lamp, turn: angle)
            return (image.representations.first as? NSBitmapImageRep)?.cgImage
        }
        let speed = face.degreesPerSecond(lamp)
        let duration = speed > 0 ? degrees / speed : Double(count) / face.frameRate(lamp)
        let cycle = Cycle(images: images, duration: duration)
        let bytes = images.reduce(0) { $0 + $1.bytesPerRow * $1.height }
        cache.setObject(cycle, forKey: key, cost: bytes)
        return cycle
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
        let sampled: Bool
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

    func show(_ face: Face, _ lamp: Lamp, moving: Bool, sampled: Bool = true) {
        let next = Playback(face: face, lamp: lamp, moving: moving, sampled: sampled)
        guard current != next || artwork.superlayer == nil else { return }
        let previous = current
        let old = previous?.face == face ? artwork.animation(forKey: "playback") : nil
        showStill(Beacon.paint(face, lamp, sampled: sampled))
        current = next
        guard moving else { return }
        let finishing = face == .satellite && lamp == .clear
        if face == .satellite && !sampled { return }
        // The final pose is already on the layer. Only trace it on a real state transition.
        if finishing {
            guard let previous, previous.face == face, previous.sampled, previous.moving,
                  previous.lamp != .clear else { return }
        }
        let cycle = IconFrames.cycle(face, lamp)
        guard !cycle.images.isEmpty else { return }
        let motion = CAKeyframeAnimation(keyPath: "contents")
        motion.values = cycle.images
        motion.calculationMode = .discrete
        motion.duration = cycle.duration
        if !finishing { motion.repeatCount = .infinity }
        let fps = Float(face.frameRate(lamp))
        motion.preferredFrameRateRange = CAFrameRateRange(minimum: min(12, fps), maximum: fps, preferred: fps)
        let now = artwork.convertTime(CACurrentMediaTime(), from: nil)
        motion.beginTime = now
        if !finishing, let old, old.repeatCount.isInfinite, old.duration > 0 {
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
    var sampled = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Player: NSViewRepresentable {
        let face: Face
        let lamp: Lamp
        let sampled: Bool
        func makeNSView(context: Context) -> BadgeView { BadgeView() }
        func updateNSView(_ view: BadgeView, context: Context) {
            view.show(face, lamp, moving: true, sampled: sampled)
        }
    }

    var body: some View {
        Group {
            if playing && !reduceMotion {
                Player(face: face, lamp: lamp, sampled: sampled)
            } else {
                Image(nsImage: Beacon.paint(face, lamp, sampled: sampled))
                    .resizable().interpolation(.high).aspectRatio(contentMode: .fit)
            }
        }
        .frame(width: height * Beacon.width(face) / 18, height: height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
