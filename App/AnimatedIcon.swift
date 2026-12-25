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
        case .kitten: Kitten.frameCount(lamp)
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

/// AppKit copies a status button's model layer to the other menu bars.
/// Let each visible bar play the same animation above its copy of the text.
final class BadgeView: NSView {
    private let artwork = CALayer()
    private var size = NSSize.zero
    private struct Playback: Equatable {
        let face: Face
        let lamp: Lamp
        let moving: Bool
        let sampled: Bool
        let snapshots: Bool
        let lowPower: Bool
    }
    private var current: Playback?
    private var repeating: (start: TimeInterval, duration: TimeInterval)?
    private var ticker: Task<Void, Never>?
    private var copies: [ObjectIdentifier: CALayer] = [:]
    private(set) var menuTemplate: NSImage?

    func setMenuTemplate(_ image: NSImage) {
        guard image !== menuTemplate else { return }
        menuTemplate = image
        (superview as? NSStatusBarButton)?.image = image
    }

    func stopSnapshots() {
        ticker?.cancel()
        ticker = nil
        for layer in copies.values { layer.removeFromSuperlayer() }
        copies.removeAll()
    }

    // Orbit owns one status item. Match its other status windows in this
    // application only. A bar can have a nil screen during a Space change.
    func syncDisplays() {
        guard let current, current.snapshots, let repeating,
              let button = superview as? NSStatusBarButton,
              let primary = button.window, let root = primary.contentView else { return }
        let hosts = NSApp.windows.compactMap { window -> CALayer? in
            guard window !== primary, primary.level == .statusBar, window.level == primary.level,
                  type(of: window) == type(of: primary), window.isVisible,
                  let view = window.contentView,
                  type(of: view) == type(of: root), view.bounds.width == root.bounds.width else { return nil }
            return view.layer
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let x = convert(artwork.frame, to: root).minX
        var attached = [ObjectIdentifier: CALayer]()
        for host in hosts {
            let id = ObjectIdentifier(host)
            let copy = copies.removeValue(forKey: id) ?? CALayer()
            if copy.superlayer !== host {
                guard let animation = artwork.animation(forKey: "playback")?.copy() as? CAKeyframeAnimation else {
                    continue
                }
                copy.contentsScale = artwork.contentsScale
                copy.contentsGravity = artwork.contentsGravity
                copy.zPosition = 1
                host.addSublayer(copy)
                animation.beginTime = copy.convertTime(repeating.start, from: nil)
                copy.add(animation, forKey: "playback")
            }
            let frame = CGRect(x: x, y: (host.bounds.height - size.height) / 2, width: size.width, height: size.height)
            if copy.frame != frame { copy.frame = frame }
            attached[id] = copy
        }
        for layer in copies.values { layer.removeFromSuperlayer() }
        copies = attached
        if copies.isEmpty {
            if ticker == nil {
                let cycle = IconFrames.cycle(current.face, current.lamp)
                startSnapshots(cycle, start: repeating.start, duration: repeating.duration)
            }
        } else if ticker != nil || artwork.contents != nil {
            ticker?.cancel()
            ticker = nil
            // Keep the model snapshot clear so a second still pose never
            // shows through transparent parts of the animated sprite.
            artwork.contents = nil
            button.needsDisplay = true
        }
    }

    private func mirror(_ frame: CGImage) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        artwork.contents = frame
        CATransaction.commit()
        superview?.needsDisplay = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        positionArtwork()
        syncDisplays()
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
        stopSnapshots()
        repeating = nil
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

    func show(_ face: Face, _ lamp: Lamp, moving: Bool, sampled: Bool = true, snapshots: Bool = false,
              lowPower: Bool = false) {
        let next = Playback(face: face, lamp: lamp, moving: moving, sampled: sampled, snapshots: snapshots,
                            lowPower: lowPower)
        guard current != next || artwork.superlayer == nil else {
            if snapshots { syncDisplays() }
            return
        }
        let previous = current
        let old = previous?.face == face ? repeating : nil
        let still = Beacon.paint(face, lamp, sampled: sampled)
        showStill(still)
        current = next
        if snapshots || previous?.snapshots == true { superview?.needsDisplay = true }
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
        // Stretch the timeline instead of throwing away intermediate poses.
        // The satellite's brief completion cue stays at its original speed.
        let gentle = lowPower && !finishing
        let duration = gentle ? cycle.duration * 1.25 : cycle.duration
        let now = CACurrentMediaTime()
        var start = now
        if !finishing {
            if let old {
                let phase = ((now - old.start) / old.duration).truncatingRemainder(dividingBy: 1)
                start -= phase * duration
            }
            repeating = (start, duration)
        }
        let motion = CAKeyframeAnimation(keyPath: "contents")
        motion.values = cycle.images
        motion.calculationMode = .discrete
        motion.duration = duration
        if !finishing { motion.repeatCount = .infinity }
        let fps = Float(gentle ? min(30, face.frameRate(lamp)) : face.frameRate(lamp))
        motion.preferredFrameRateRange = CAFrameRateRange(minimum: min(12, fps), maximum: fps, preferred: fps)
        motion.beginTime = artwork.convertTime(start, from: nil)
        artwork.add(motion, forKey: "playback")

        guard snapshots else { return }
        if finishing {
            let final = (still.representations.first as? NSBitmapImageRep)?.cgImage
            startSnapshots(cycle, start: start, duration: duration, final: final)
        } else {
            syncDisplays()
        }
    }

    // Some AppKit configurations don't expose a separate layer-backed
    // status window. Fall back to updating their model snapshots only.
    private func startSnapshots(_ cycle: IconFrames.Cycle, start: TimeInterval,
                                duration: TimeInterval, final: CGImage? = nil) {
        let fps = current.map { min(30, $0.face.frameRate($0.lamp)) } ?? 30
        let interval = max(duration / Double(cycle.images.count), 1 / fps)
        ticker = Task { [weak self] in
            var last = -1
            while !Task.isCancelled {
                guard let self else { return }
                let elapsed = CACurrentMediaTime() - start
                let turns = elapsed / duration
                if let final, turns >= 1 {
                    mirror(final)
                    return
                }
                let index = Int(turns * Double(cycle.images.count) + 1e-7) % cycle.images.count
                if index != last {
                    mirror(cycle.images[index])
                    last = index
                }
                // Skip missed deadlines instead of accumulating drawing time.
                let deadline = start + (floor(elapsed / interval) + 1) * interval
                let delay = max(0, deadline - CACurrentMediaTime())
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            }
        }
    }
}

struct AnimatedIcon: View {
    let face: Face
    let lamp: Lamp
    let playing: Bool
    var height: CGFloat = 18
    var sampled = true
    var lowPower = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Player: NSViewRepresentable {
        let face: Face
        let lamp: Lamp
        let sampled: Bool
        let lowPower: Bool
        func makeNSView(context: Context) -> BadgeView { BadgeView() }
        func updateNSView(_ view: BadgeView, context: Context) {
            view.show(face, lamp, moving: true, sampled: sampled, lowPower: lowPower)
        }
    }

    var body: some View {
        Group {
            if playing && !reduceMotion {
                Player(face: face, lamp: lamp, sampled: sampled, lowPower: lowPower)
            } else {
                Image(nsImage: Beacon.paint(face, lamp, sampled: sampled))
                    .resizable().interpolation(.high).aspectRatio(contentMode: .fit)
            }
        }
        .frame(width: height * Beacon.width(face) / 18, height: height * Beacon.height(face) / 18)
        .frame(height: height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
