#if WIDGET_CHECKS
import SwiftUI
import WidgetKit

@main
enum WidgetChecks {
    @MainActor static func main() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let stamp = calendar.date(from: DateComponents(year: 2026, month: 3, day: 8))!
        let nextDay = calendar.date(byAdding: .day, value: 1, to: stamp)!
        precondition(nextDay.timeIntervalSince(stamp) == 23 * 3600)

        let report = DeskReport(stamp: stamp, headline: "等待工具", badge: nil,
            series: [0, 10, nil, 4, 8, 16, 0], budgets: [
                Budget(source: "Codex", tier: nil, limits: [
                    Allowance(minutes: 10080, percent: 83, renews: nil),
                    Allowance(minutes: 300, percent: 0, renews: nil)
                ], credits: 0, activity: stamp),
                Budget(source: "Antigravity", tier: "Gemini", limits: [
                    Allowance(minutes: 300, percent: 100, renews: nil)
                ], credits: nil, activity: nil)
            ])
        let decoded = try JSONDecoder().decode(DeskReport.self, from: JSONEncoder().encode(report))
        precondition(decoded == report)
        let entry = DeskEntry(date: stamp, report: decoded)
        precondition(entry.week(calendar: calendar) == report.series)
        let tomorrow = DeskEntry(date: nextDay, report: decoded)
        precondition(tomorrow.week(calendar: calendar) == [10, nil, 4, 8, 16, 0, nil])
        let stale = DeskEntry(date: calendar.date(byAdding: .day, value: 7, to: stamp)!, report: decoded)
        let empty = DeskEntry(date: stamp, report: nil)
        precondition(stale.week(calendar: calendar) == Array(repeating: nil, count: 7))
        precondition(empty.week() == Array(repeating: nil, count: 7))

        let bounds = CGRect(x: 0, y: 0, width: 60, height: 16)
        let curve = TokenCurve(samples: report.series).path(in: bounds)
        var starts: [CGPoint] = []
        var ends: [CGPoint] = []
        curve.forEach { element in
            switch element {
            case .move(let p): starts.append(p)
            case .curve(let p, let a, let b):
                precondition((0...16).contains(a.y) && (0...16).contains(b.y))
                ends.append(p)
            default: preconditionFailure("Unexpected path element")
            }
        }
        precondition(starts.count == 1 && starts[0].x == 0 && abs(starts[0].y - 14.4) < 0.001)
        precondition(ends.map(\.x) == [10, 30, 40, 50, 60])
        precondition(abs((ends.last?.y ?? 0) - 14.4) < 0.001)
        precondition(TokenCurve(samples: empty.week()).path(in: bounds).isEmpty)
        let isolated = TokenCurve(samples: [nil, 0, nil]).path(in: bounds).boundingRect
        precondition(isolated.width > 0 && isolated.midX == 30 && isolated.midY == 16)

        let zeroLine = TokenCurve(samples: [0, 0, 0, 0, 0, 0, 0]).path(in: bounds).boundingRect
        precondition(zeroLine.minX == 0 && zeroLine.maxX == 60 && zeroLine.height == 0)
        let sparse = TokenCurve(samples: [nil, 1, nil, nil, nil, 10, nil]).path(in: bounds)
        precondition(sparse.boundingRect.minX == 10 && sparse.boundingRect.maxX == 50)
        precondition(report.series[2] == nil)
        precondition(ModelBrand("gpt-6.3-astra") == .openAI)
        precondition(ModelBrand("antigravity") == .antigravity)
        precondition(ModelBrand("antigravity/gemini-4-neon") == .gemini)
        precondition(ModelBrand("Anthropic/claude-opus-4") == .claude)
        precondition(ModelBrand("xai-grok-4.6") == .grok)
        precondition(ModelBrand("other-llm") == .other)
        // CoreSVG can accept a compact SVG while silently rasterizing just one dot.
        for name in ["Codex", "Antigravity", "Gemini", "Claude Code", "xAI", "Grok"] {
            guard let data = ProviderLogo.menuImage(name: name).tiffRepresentation,
                  let bitmap = NSBitmapImageRep(data: data) else { preconditionFailure("Missing mark for \(name)") }
            var visible = 0
            for y in 0..<bitmap.pixelsHigh {
                for x in 0..<bitmap.pixelsWide {
                    if (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.4 { visible += 1 }
                }
            }
            precondition(visible * 10 > bitmap.pixelsWide * bitmap.pixelsHigh, "Incomplete mark for \(name)")
        }

        let gallery = DeskEntry.gallery(at: stamp)
        let expiration = stamp.addingTimeInterval(DeskEntry.statusLifetime)
        precondition(gallery.liveStatus == "Codex · Run")
        precondition(DeskEntry(date: stamp.addingTimeInterval(-1), report: gallery.report).liveStatus == nil)
        precondition(DeskEntry(date: expiration.addingTimeInterval(-1), report: gallery.report).liveStatus != nil)
        let expired = DeskEntry(date: expiration, report: gallery.report)
        precondition(expired.liveStatus == nil && empty.liveStatus == nil)
        precondition(expired.week(calendar: calendar) == gallery.week(calendar: calendar))
        let schedule = gallery.timelineDates(calendar: calendar)
        precondition(schedule.contains(expiration))
        let late = DeskEntry(date: stamp.addingTimeInterval(13), report: gallery.report)
        precondition(late.timelineDates(calendar: calendar).contains(expiration))
        precondition(schedule == Array(Set(schedule)).sorted())
        precondition(schedule.first == stamp && schedule.contains(nextDay))
        precondition(schedule.contains(stamp.addingTimeInterval(18 * 60)))
        precondition(empty.refreshDate.timeIntervalSince(stamp) < gallery.refreshDate.timeIntervalSince(stamp))
        let nearMidnight = DeskEntry.gallery(at: nextDay.addingTimeInterval(-30))
        precondition(nearMidnight.timelineDates(calendar: calendar).contains(nextDay))
        let snapshot = Budget(source: "Codex", tier: nil, limits: gallery.report!.budgets[0].limits,
                              credits: nil, activity: nil, sessionStamp: stamp.addingTimeInterval(-90))
        let fading = DeskReport(stamp: stamp, headline: "", badge: nil, series: report.series, budgets: [snapshot])
        let expirationSchedule = DeskEntry(date: stamp, report: fading).timelineDates(calendar: calendar)
        precondition(expirationSchedule.contains(stamp.addingTimeInterval(1710)))
        precondition(gallery.history(calendar: calendar).count == 112)
        precondition(Array(gallery.history(calendar: calendar).suffix(7)) == gallery.week(calendar: calendar))
        let shifted = DeskEntry(date: nextDay, report: gallery.report)
        precondition(shifted.history(calendar: calendar) == Array(gallery.history(calendar: calendar).dropFirst()) + [nil])
        precondition(shifted.models(calendar: calendar).isEmpty)
        precondition(gallery.models(calendar: calendar).map(\.value) == [99_200_000, 16_300_000, 7_400_000, 400_000])
        precondition(entry.history(calendar: calendar).isEmpty && entry.models(calendar: calendar).isEmpty)
        precondition(DeskEntry.change(tomorrow.week(calendar: calendar)) == "—")
        precondition(DeskEntry.change(report.series) == "—")
        precondition(DeskEntry.change([0, 0, 0, 0, 0, 0, 10]) == "—")
        precondition(DeskEntry.change([10, 0, 0, 0, 0, 2, 11]) == "+10%")
        precondition(DeskEntry.change([10, 0, 0, 0, 0, 0, 10]) == "0%")
        precondition(DeskEntry.change([240, 0, 0, 108, 168, 40, 123]) == "−49%")
        precondition(DeskEntry.change([20, 0, 0, 0, 0, 0, 0]) == "−100%")
        let dual = gallery.report!.budgets[0].limits
        precondition(dual.map { $0.resetText(at: stamp) } == ["18m 后重置", "3d 18h 后重置"])
        precondition(dual[0].resetText(at: stamp.addingTimeInterval(18 * 60)) == "等待更新")
        precondition(report.budgets[0].limits[0].resetText(at: stamp) == "重置时间 —")

        let thursday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 24))!
        let grid = ActivityGrid(history: Array(1...112).map(Optional.some), now: thursday, calendar: calendar)
        precondition(grid.samples.count == 112 && grid.samples[0] == 3 && grid.samples[109] == 112)
        precondition(grid.samples[110] == nil && grid.samples[111] == nil)
        precondition(grid.months.map(\.number) == [9, 10, 11, 12])
        precondition(grid.months.map(\.column) == [0, 3, 8, 12])
        var single = gallery.report!
        single.leaders = ["gpt-long-model-name-codex-today": 123_300_000]
        single.activeDayCount = 137
        let summary = try JSONDecoder().decode(DeskReport.self, from: JSONEncoder().encode(single))
        precondition(summary.activeDayCount == 137 && gallery.report?.activeDayCount == nil)
        let singlePreview = DeskEntry(date: stamp, report: summary)
        var previews = [("gaps", entry), ("empty", empty), ("gallery", gallery),
                        ("single", singlePreview), ("expired", expired)]
        let environment = ProcessInfo.processInfo.environment
        if environment["WIDGET_LIVE_PREVIEW"] == "1" {
            let latest = try JSONDecoder().decode(DeskReport.self, from: Data(contentsOf: DeskReport.file))
            previews.append(("live", DeskEntry(date: Date(), report: latest)))
            let old = DeskEntry(date: latest.stamp.addingTimeInterval(DeskEntry.statusLifetime), report: latest)
            precondition(old.liveStatus == nil)
            previews.append(("old", old))
            let wide = DeskReport(stamp: latest.stamp, headline: "Antigravity · Wait", badge: latest.badge,
                                  series: latest.series, budgets: latest.budgets,
                                  activityDays: latest.activityDays, leaders: latest.leaders,
                                  activeDayCount: latest.activeDayCount)
            previews.append(("wide", DeskEntry(date: latest.stamp, report: wide)))
        }
        let sizes: [(WidgetFamily, CGFloat, CGFloat)] = [
            (.systemSmall, 164, 164), (.systemMedium, 344, 164), (.systemLarge, 344, 344),
            (.systemSmall, 169, 169), (.systemMedium, 360, 169), (.systemLarge, 360, 376),
            (.systemSmall, 155, 155), (.systemMedium, 328, 155), (.systemLarge, 328, 330)
        ]
        var renders = 0
        for (family, width, height) in sizes {
            for scheme in [ColorScheme.light, .dark] {
                for (name, preview) in previews {
                    let card = DeskCard(entry: preview, family: family)
                        .frame(width: width, height: height)
                        .background(DeskBackground())
                        .clipShape(RoundedRectangle(cornerRadius: 27, style: .continuous))
                        .environment(\.colorScheme, scheme)
                    let renderer = ImageRenderer(content: card)
                    renderer.scale = 2
                    guard let image = renderer.cgImage else { preconditionFailure("Cannot render widget") }
                    precondition(image.width == Int(width * 2) && image.height == Int(height * 2))
                    if let path = environment["WIDGET_PREVIEWS"] {
                        let file = "\(name)-\(family)-\(Int(width))-\(scheme).png"
                        let url = URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent(file)
                        guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
                        else { preconditionFailure("Cannot encode \(file)") }
                        try png.write(to: url)
                    }
                    renders += 1
                }
            }
        }
        print("Widget checks passed (status expiry, calendar rollover, refresh times, model brands, ranking, gaps, zeros, \(renders) renders)")
    }
}
#endif
