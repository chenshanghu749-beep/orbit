import AppKit
import CoreText

/// The button tints this template using the actual menu bar appearance. The leading
/// space belongs to the separate badge so animation never redraws the lettering.
@MainActor
enum CompactItem {
    private struct TextRun {
        let line: CTLine
        let bounds: CGRect
        var width: CGFloat { ceil(bounds.width) }

        init(_ text: String, size: CGFloat, weight: NSFont.Weight = .medium) {
            let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
            line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
                .font: font, .foregroundColor: NSColor.black
            ]))
            bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        }

        func draw(in context: CGContext, x: CGFloat, centerY: CGFloat, maxWidth: CGFloat) {
            context.saveGState()
            context.translateBy(x: x, y: centerY)
            // A CLI may return a longer window label than 5h or 7d.
            if width > maxWidth { context.scaleBy(x: maxWidth / width, y: 1) }
            context.textPosition = CGPoint(x: -bounds.minX, y: -bounds.midY)
            CTLineDraw(line, context)
            context.restoreGState()
        }
    }

    // Measure each column once. Every page in a mode has the same width and
    // the same leading edges, including while the first CLI result is pending.
    private static let statusSize: CGFloat = 11.5
    private static let singleSize: CGFloat = 11
    private static let stackedSize: CGFloat = 9.5
    private static let logoSize: CGFloat = 13
    private static let separatorWidth: CGFloat = 10
    private static let stateWidth = ["Run", "Wait", "Idle", "Load"]
        .map { TextRun($0, size: statusSize).width }.max()!
    private static let labelWidth = ["5h", "7d"].map { TextRun($0, size: singleSize).width }.max()!
    private static let valueWidth = max(TextRun("100%", size: singleSize, weight: .semibold).width,
                                        TextRun("≈100%", size: stackedSize, weight: .semibold).width)
    private static let quotaWidth = logoSize + 3 + labelWidth + 3 + valueWidth

    static func image(badgeWidth: CGFloat, mode: ReadingMode, work: Workload, budget: Budget?,
                      showResetTime: Bool = false, now: Date = Date()) -> NSImage {
        let leading = badgeWidth + 3
        let endOfStatus = mode == .carousel ? badgeWidth : leading + stateWidth
        let logoX = endOfStatus + separatorWidth
        let width = mode == .activity ? endOfStatus + 1 : logoX + quotaWidth + 1
        let showQuota = mode != .activity && budget?.limits.isEmpty == false
        return MenuImage.draw(width: width, template: true) { context in
            if mode != .carousel || !showQuota {
                TextRun(work.englishText, size: statusSize).draw(in: context, x: leading, centerY: 9,
                                                                maxWidth: stateWidth)
            }
            guard showQuota, let budget else { return }
            context.setFillColor(NSColor.black.cgColor)
            context.fillEllipse(in: CGRect(x: logoX - separatorWidth / 2 - 1, y: 8, width: 2, height: 2))
            let logo = ProviderLogo.menuImage(name: budget.source)
            logo.draw(in: NSRect(x: logoX, y: (18 - logoSize) / 2, width: logoSize, height: logoSize))

            let labelX = logoX + logoSize + 3
            let valueX = labelX + labelWidth + 3
            let stacked = budget.limits.count > 1
            let size = stacked ? stackedSize : singleSize
            let marker = budget.sessionStamp == nil ? "" : "≈"
            for (index, window) in budget.limits.prefix(2).enumerated() {
                let centerY: CGFloat = stacked ? (index == 0 ? 13.5 : 4.5) : 9
                let label = showResetTime ? window.menuResetText(at: now) : window.label
                TextRun(label, size: size).draw(in: context, x: labelX, centerY: centerY, maxWidth: labelWidth)
                let value = TextRun("\(marker)\(window.percent)%", size: size, weight: .semibold)
                value.draw(in: context, x: valueX, centerY: centerY, maxWidth: valueWidth)
            }
        }
    }

    /// Rasterize the lettering and logos only once per page. Each intermediate
    /// frame reuses the static prefix and moves the two quota strips by whole pixels.
    @MainActor
    struct Slide {
        private let current: NSImage
        let destination: NSImage
        private let fixed: CGImage
        private let outgoing: CGImage
        private let incoming: CGImage
        private let split: CGFloat

        init?(from current: NSImage?, to destination: NSImage, reduceMotion: Bool) {
            guard !reduceMotion, let current, current.size == destination.size,
                  let old = (current.representations.first as? NSBitmapImageRep)?.cgImage,
                  let new = (destination.representations.first as? NSBitmapImageRep)?.cgImage else { return nil }
            let split = destination.size.width - quotaWidth - 1
            let prefix = CGRect(x: 0, y: 0, width: 2 * split, height: CGFloat(new.height))
            let strip = CGRect(x: 2 * split, y: 0, width: 2 * (quotaWidth + 1), height: CGFloat(new.height))
            guard split > 0, let fixed = new.cropping(to: prefix),
                  let outgoing = old.cropping(to: strip), let incoming = new.cropping(to: strip) else { return nil }
            self.current = current
            self.destination = destination
            self.fixed = fixed
            self.outgoing = outgoing
            self.incoming = incoming
            self.split = split
        }

        func frame(at progress: CGFloat) -> NSImage {
            let size = destination.size
            let offset = (progress * size.height * 2).rounded() / 2
            if offset <= 0 { return current }
            if offset >= size.height { return destination }
            return MenuImage.draw(width: size.width, template: true) { context in
                let strip = CGRect(x: split, y: offset, width: size.width - split, height: size.height)
                context.draw(fixed, in: CGRect(x: 0, y: 0, width: split, height: size.height))
                context.draw(outgoing, in: strip)
                context.draw(incoming, in: strip.offsetBy(dx: 0, dy: -size.height))
            }
        }
    }
}
