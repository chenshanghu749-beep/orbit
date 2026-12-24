import AppKit

@main
@MainActor
struct MenuChecks {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func main() throws {
        _ = NSApplication.shared
        let loading = Workload()
        let ready = Workload(sampled: true)
        let working = Workload(running: 8, sampled: true)
        let waiting = Workload(running: 2, blocked: 3, sampled: true)
        let states = [loading, ready, working, waiting]
        precondition(states.map(\.englishText) == ["Load", "Idle", "Run", "Wait"])

        let codex = Budget(source: "Codex", tier: nil, limits: [
            Allowance(minutes: 300, percent: 82, renews: now.addingTimeInterval(2 * 3600)),
            Allowance(minutes: 10080, percent: 75, renews: now.addingTimeInterval(3 * 86400))
        ], credits: 4, activity: nil)
        let ag = Budget(source: "Antigravity", tier: "Gemini", limits: [
            Allowance(minutes: 300, percent: 100, renews: now.addingTimeInterval(59)),
            Allowance(minutes: 10080, percent: 9, renews: nil)
        ], credits: 0, activity: nil)
        let snapshot = Budget(source: "Codex", tier: nil, limits: [
            Allowance(minutes: 300, percent: 100, renews: nil),
            Allowance(minutes: 10080, percent: 0, renews: nil)
        ], credits: nil, activity: nil, sessionStamp: Date())
        let hourly = Budget(source: "Codex", tier: nil, limits: [
            Allowance(minutes: 300, percent: 1, renews: nil)
        ], credits: 0, activity: nil)
        let weekly = Budget(source: "Antigravity", tier: "Gemini", limits: [
            Allowance(minutes: 10080, percent: 100, renews: now.addingTimeInterval(86399))
        ], credits: 0, activity: nil)
        let weeklySnapshot = Budget(source: "Codex", tier: nil, limits: weekly.limits,
                                    credits: nil, activity: nil, sessionStamp: Date())
        let empty = Budget(source: "Codex", tier: nil, limits: [], credits: nil, activity: nil)
        checkResetTime(work: working, codex: codex, weekly: weekly)
        checkWidths(states: states, budgets: [nil, empty, codex, ag, snapshot, hourly, weekly, weeklySnapshot])
        for show in [false, true] {
            try checkSlides(work: working, from: codex, to: weekly, showResetTime: show)
        }
        let player = BadgeView(frame: CGRect(x: 0, y: 0, width: 24, height: 18))
        player.show(.rocket, .working, moving: true)
        let sprite = player.layer!.sublayers!.first!
        let initial = sprite.animation(forKey: "playback")!
        player.show(.rocket, .working, moving: true)
        precondition(sprite.animation(forKey: "playback")!.beginTime == initial.beginTime)
        player.show(.rocket, .pending, moving: true)
        precondition(sprite.animation(forKey: "playback")!.duration > initial.duration)
        player.show(.rocket, .clear, moving: false)
        precondition(sprite.animation(forKey: "playback") == nil && sprite.contents != nil)

        player.show(.satellite, .clear, moving: true, sampled: false)
        precondition(sprite.animation(forKey: "playback") == nil)
        player.show(.satellite, .clear, moving: true)
        precondition(sprite.animation(forKey: "playback") == nil, "Initial sampling must not animate completion")
        for state in [Lamp.working, .pending] {
            player.show(.satellite, state, moving: true)
            precondition(sprite.animation(forKey: "playback")!.repeatCount.isInfinite)
            player.show(.satellite, .clear, moving: true)
            let finish = sprite.animation(forKey: "playback")!
            precondition(finish.repeatCount == 0 && finish.duration == 16.0 / 30)
            player.show(.satellite, .clear, moving: true)
            precondition(sprite.animation(forKey: "playback")!.beginTime == finish.beginTime)
        }
        player.show(.satellite, .working, moving: true)
        precondition(sprite.animation(forKey: "playback")!.repeatCount.isInfinite)
        player.show(.satellite, .clear, moving: false)
        precondition(sprite.animation(forKey: "playback") == nil)
        player.show(.rocket, .working, moving: true)
        player.show(.satellite, .clear, moving: true)
        precondition(sprite.animation(forKey: "playback") == nil, "Changing icons must not signal completion")

        let samples: [(Face, ReadingMode, Workload, Budget?)] = [
            (.satellite, .both, working, codex),
            (.satellite, .both, waiting, weekly),
            (.satellite, .both, ready, ag),
            (.rotor, .both, working, codex),
            (.rotor, .both, waiting, weekly),
            (.rotor, .both, ready, ag),
            (.rotor, .both, loading, nil),
            (.lights, .both, ready, snapshot),
            (.idea, .both, waiting, weeklySnapshot),
            (.cogs, .carousel, working, codex),
            (.cogs, .carousel, waiting, weekly),
            (.cogs, .carousel, ready, hourly),
            (.equalizer, .activity, ready, nil),
            (.bounce, .activity, waiting, nil),
            (.bunny, .both, ready, codex),
            (.terminal, .carousel, working, ag),
            (.rocket, .both, ready, hourly),
            (.rocket, .both, waiting, hourly),
            (.rocket, .both, working, ag)
        ]
        try preview(samples.map { face, mode, work, budget in
            let icon = Beacon.paint(face, work.lamp)
            let image = CompactItem.image(badgeWidth: icon.size.width, mode: mode, work: work, budget: budget)
            return (icon, image)
        }, named: "MenuBar")
        print("PASS  reset countdown, stable menu widths, fixed columns, sliding quota, reduced motion and light/dark previews")
    }

    private static func checkResetTime(work: Workload, codex: Budget, weekly: Budget) {
        let cases: [(TimeInterval?, String)] = [
            (nil, "—"), (-1, "—"), (0, "—"), (1, "1m"), (59, "1m"), (60, "1m"),
            (119, "1m"), (120, "2m"), (2700, "45m"), (3599, "59m"), (3600, "1h"),
            (86399, "23h"), (86400, "1d"), (172799, "1d"), (172800, "2d"), (30 * 86400, "30d")
        ]
        for (seconds, expected) in cases {
            let window = Allowance(minutes: 10080, percent: 42, renews: seconds.map(now.addingTimeInterval))
            precondition(window.menuResetText(at: now) == expected, "Reset countdown should be \(expected)")
        }
        precondition(codex.shortText == "Codex  5h 82%  7d 75%  ↻ 4")
        precondition(codex.shortText(resetTimesAt: now) == "Codex  2h 82%  3d 75%  ↻ 4")
        let underHour = now.addingTimeInterval(3601)
        precondition(codex.shortText(resetTimesAt: underHour) == "Codex  59m 82%  2d 75%  ↻ 4")

        // Compare against ordinary period labels with the expected text. Every pixel,
        // including both percentages and the space around them, must match.
        func check(_ budget: Budget, at time: Date, minutes: [Int]) {
            let limits = zip(budget.limits, minutes).map { Allowance(minutes: $1, percent: $0.percent, renews: nil) }
            let reference = Budget(source: budget.source, tier: budget.tier, limits: limits,
                                   credits: budget.credits, activity: nil)
            for face in Face.allCases {
                let width = Beacon.width(face)
                for mode in ReadingMode.allCases {
                    let expected = CompactItem.image(badgeWidth: width, mode: mode, work: work, budget: reference)
                    let actual = CompactItem.image(badgeWidth: width, mode: mode, work: work, budget: budget,
                                                   showResetTime: true, now: time)
                    precondition(actual.size == expected.size, "Reset time changed the layout")
                    let a = actual.representations[0] as! NSBitmapImageRep
                    let b = expected.representations[0] as! NSBitmapImageRep
                    for y in 0..<a.pixelsHigh {
                        precondition(memcmp(a.bitmapData! + y * a.bytesPerRow, b.bitmapData! + y * b.bytesPerRow,
                                            a.pixelsWide * 4) == 0, "Expected reset time in the period column")
                    }
                }
            }
        }
        check(weekly, at: now, minutes: [23 * 60])
        check(weekly, at: now.addingTimeInterval(86399 - 2700), minutes: [45])
        check(codex, at: now, minutes: [2 * 60, 3 * 1440])
        // One second later both countdowns cross a boundary independently.
        check(codex, at: now.addingTimeInterval(1), minutes: [60, 2 * 1440])
        check(codex, at: underHour, minutes: [59, 2 * 1440])
    }

    private static func button() -> NSStatusBarButton {
        let button = NSStatusBarButton(frame: .zero)
        button.isBordered = false
        button.contentTintColor = nil
        button.title = ""
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleNone
        button.alignment = .left
        return button
    }

    private static func checkWidths(states: [Workload], budgets: [Budget?]) {
        let control = button()
        for face in Face.allCases {
            let badgeWidth = Beacon.paint(face, .clear).size.width
            var widths: [ReadingMode: CGFloat] = [:]
            for showResetTime in [false, true] {
                for state in states {
                    for budget in budgets {
                        var images: [ReadingMode: NSBitmapImageRep] = [:]
                        for mode in ReadingMode.allCases {
                            let image = CompactItem.image(badgeWidth: badgeWidth, mode: mode, work: state, budget: budget,
                                                          showResetTime: showResetTime, now: now)
                            control.image = image
                            let width = image.size.width
                            precondition(image.isTemplate && image.size.height == 18)
                            precondition(control.intrinsicContentSize.width == width)
                            if let previous = widths[mode] { precondition(previous == width, "Menu width changed") }
                            widths[mode] = width
                            let raster = image.representations[0] as! NSBitmapImageRep
                            precondition((0..<raster.pixelsHigh).allSatisfy {
                                raster.colorAt(x: raster.pixelsWide - 1, y: $0)!.alphaComponent == 0
                            }, "Clipped trailing glyph")
                            images[mode] = raster
                        }
                        checkColumns(images, badgePixels: Int(badgeWidth) * 2, windows: budget?.limits.count ?? 0)
                    }
                }
            }
            let status = widths[.activity]!, quota = widths[.carousel]!, both = widths[.both]!
            precondition(status < quota && quota < both)
            precondition(status - badgeWidth < 37 && quota - badgeWidth < 82 && both - badgeWidth < 115)
            print("\(face.rawValue)  status \(Int(status))pt, quota \(Int(quota))pt, both \(Int(both))pt")
        }
    }

    /// Compare actual rendered columns, including the blank space to the right of short strings.
    private static func checkColumns(_ images: [ReadingMode: NSBitmapImageRep], badgePixels: Int, windows: Int) {
        let hasBudget = windows > 0
        let status = images[.activity]!, quota = images[.carousel]!, both = images[.both]!
        let start = both.pixelsWide - (quota.pixelsWide - badgePixels)
        precondition(images.values.allSatisfy { $0.bitsPerPixel == 32 })
        var hasSeparator = false
        for y in 0..<both.pixelsHigh {
            let left = status.bitmapData!.advanced(by: y * status.bytesPerRow)
            let right = quota.bitmapData!.advanced(by: y * quota.bytesPerRow)
            let full = both.bitmapData!.advanced(by: y * both.bytesPerRow)
            precondition(memcmp(left, full, status.pixelsWide * 4) == 0, "Status moved")
            if hasBudget {
                precondition(memcmp(right + badgePixels * 4, full + start * 4,
                                    (quota.pixelsWide - badgePixels) * 4) == 0, "Quota moved")
            } else {
                precondition(memcmp(left, right, status.pixelsWide * 4) == 0, "Missing status fallback")
            }
            if both.colorAt(x: start + 10, y: y)!.alphaComponent > 0 { hasSeparator = true }
        }
        precondition(hasSeparator == hasBudget)
        guard hasBudget else { return }

        precondition(quota.colorAt(x: badgePixels + 10, y: 18)!.alphaComponent > 0)
        // Sample the text at 2x, skipping the 10pt separator, 13pt logo and 3pt gap.
        func hasText(at row: Int) -> Bool {
            ((badgePixels + 52)..<quota.pixelsWide).contains {
                quota.colorAt(x: $0, y: row)!.alphaComponent > 0
            }
        }
        precondition(hasText(at: 5) == (windows == 2) && hasText(at: 30) == (windows == 2))
        precondition(hasText(at: 18) == (windows == 1))
    }

    private static func checkSlides(work: Workload, from: Budget, to: Budget, showResetTime: Bool) throws {
        var samples: [(NSImage, NSImage)] = []
        for face in Face.allCases {
            let icon = Beacon.paint(face, work.lamp)
            let width = icon.size.width
            let status = CompactItem.image(badgeWidth: width, mode: .activity, work: work, budget: nil)
            for mode in [ReadingMode.carousel, .both] {
                let old = CompactItem.image(badgeWidth: width, mode: mode, work: work, budget: from,
                                            showResetTime: showResetTime, now: now)
                let new = CompactItem.image(badgeWidth: width, mode: mode, work: work, budget: to,
                                            showResetTime: showResetTime, now: now)
                precondition(CompactItem.Slide(from: old, to: new, reduceMotion: true) == nil)
                precondition(CompactItem.Slide(from: status, to: new, reduceMotion: false) == nil)
                let slide = CompactItem.Slide(from: old, to: new, reduceMotion: false)!
                let top = old.representations[0] as! NSBitmapImageRep
                let bottom = new.representations[0] as! NSBitmapImageRep
                let fixedPixels = Int((mode == .both ? status.size.width - 1 : width) + 10) * 2
                let rollingPixels = top.pixelsWide - fixedPixels
                for offset in 0...top.pixelsHigh {
                    let frame = slide.frame(at: CGFloat(offset) / CGFloat(top.pixelsHigh))
                    precondition(frame.isTemplate && frame.size == old.size)
                    let raster = frame.representations[0] as! NSBitmapImageRep
                    for row in 0..<top.pixelsHigh {
                        let actual = raster.bitmapData! + row * raster.bytesPerRow
                        let original = top.bitmapData! + row * top.bytesPerRow
                        precondition(memcmp(actual, original, fixedPixels * 4) == 0, "Static column moved")
                        let source = row + offset < top.pixelsHigh ? top : bottom
                        let expected = source.bitmapData! + ((row + offset) % top.pixelsHigh) * source.bytesPerRow
                        precondition(memcmp(actual + fixedPixels * 4, expected + fixedPixels * 4,
                                            rollingPixels * 4) == 0, "Incorrect vertical displacement")
                    }
                    if face == .terminal && offset.isMultiple(of: top.pixelsHigh / 4) {
                        samples.append((icon, frame))
                    }
                }
            }
        }
        try preview(samples, named: showResetTime ? "MenuSlideReset" : "MenuSlide")
    }

    private static func preview(_ checks: [(NSImage, NSImage)], named name: String) throws {
        let rect = NSRect(x: 0, y: 0, width: 408, height: 30 * checks.count + 12)
        let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        let root = NSView(frame: rect)
        window.contentView = root
        for dark in [false, true] {
            let group = NSView(frame: NSRect(x: dark ? 204 : 0, y: 0, width: 204, height: rect.height))
            group.wantsLayer = true
            group.layer?.backgroundColor = NSColor(white: dark ? 0.09 : 0.94, alpha: 1).cgColor
            group.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            root.addSubview(group)
            for (index, test) in checks.enumerated() {
                let (icon, image) = test
                let control = button()
                control.frame = NSRect(x: 6, y: Int(rect.height) - 33 - index * 30,
                                       width: Int(image.size.width) + 10, height: 24)
                control.image = image
                let badge = BadgeView(frame: control.bounds)
                control.addSubview(badge)
                badge.showStill(icon)
                group.addSubview(control)
                precondition(control.hitTest(NSPoint(x: control.frame.minX + 1, y: control.frame.midY)) == control)
            }
        }
        window.displayIfNeeded()
        root.layoutSubtreeIfNeeded()
        let bitmap = root.bitmapImageRepForCachingDisplay(in: root.bounds)!
        root.cacheDisplay(in: root.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "out/\(name).png"))
    }
}
