#if WIDGET_CHECKS
import SwiftUI
import WidgetKit

@main
enum WidgetChecks {
    // The desktop large widget is 344 pt square. Check the colored marks in
    // the two-provider fixture without matching font rasterization or labels.
    private static func checkDesktopLayout(_ bitmap: NSBitmapImageRep) {
        func coloredColumns(_ columns: Range<Int>, _ rows: Range<Int>) -> Int {
            columns.filter { x in
                rows.contains { y in
                    guard let pixel = bitmap.colorAt(x: 2 * x, y: 2 * y) else { return false }
                    return pixel.blueComponent - pixel.redComponent > 0.14
                }
            }.count
        }
        precondition(coloredColumns(176..<330, 40..<94) > 120, "Trend must be at the upper right")
        precondition(coloredColumns(110..<330, 149..<156) > 100, "Missing first horizontal quota row")
        precondition(coloredColumns(110..<330, 187..<194) > 75, "Missing second horizontal quota row")
        precondition(coloredColumns(15..<155, 240..<302) > 80, "Activity grid must be at the lower left")
        precondition(coloredColumns(180..<330, 250..<261) > 100, "Model meters must be at the lower right")

        // In Run, only the separator should be red. Test the ink area rather
        // than the exact x coordinate, which depends on the system font.
        let red = (72..<96).reduce(0) { sum, y in
            sum + (15..<163).filter { x in
                let p = bitmap.colorAt(x: 2 * x, y: 2 * y)!
                return p.redComponent - p.greenComponent > 0.35
            }.count
        }
        precondition((12...35).contains(red), "Expected a single colored status dot")

        // Compare each logo's center with the full two-line label, not just
        // the first line. Allow for antialiasing and the marks' different shapes.
        for rows in [135..<169, 172..<207] {
            func ink(_ columns: Range<Int>) -> [Int] {
                rows.filter { y in
                    let background = bitmap.colorAt(x: 16, y: 2 * y)!.redComponent
                    return columns.contains { x in
                        abs(bitmap.colorAt(x: 2 * x, y: 2 * y)!.redComponent - background) > 0.18
                    }
                }
            }
            let logo = ink(15..<33), label = ink(36..<110)
            precondition(logo.count >= 14 && !label.isEmpty, "Missing or undersized quota provider logo")
            precondition(abs((logo.first! + logo.last!) - (label.first! + label.last!)) <= 4,
                         "Quota logo is not centered on its label")
        }
    }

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

        let bounds = CGRect(x: 3, y: 4, width: 60, height: 16)
        let curve = TokenCurve(samples: report.series, in: bounds)
        var starts = [CGPoint](), ends = [CGPoint]()
        var last = CGPoint.zero
        curve.line.forEach { element in
            switch element {
            case .move(let p):
                starts.append(p)
                last = p
            case .curve(let p, let a, let b):
                let range = min(last.y, p.y)...max(last.y, p.y)
                precondition(range.contains(a.y) && range.contains(b.y))
                precondition(last.x < a.x && a.x < b.x && b.x < p.x)
                ends.append(p)
                last = p
            default: preconditionFailure("Unexpected curve element")
            }
        }
        precondition(starts == [CGPoint(x: 3, y: 20), CGPoint(x: 33, y: 16)])
        precondition(ends.map(\.x) == [13, 43, 53, 63])
        precondition(ends.last?.y == 20 && starts[1].x > ends[0].x + 10, "Missing day must leave a gap")
        let missing = TokenCurve(samples: empty.week(), in: bounds)
        precondition(missing.line.isEmpty && missing.isolated.isEmpty)
        let zero = TokenCurve(samples: [0, 0, 0, 0, 0, 0, 0], in: bounds)
        precondition(zero.line.boundingRect == CGRect(x: 3, y: 20, width: 60, height: 0))
        let sparse = TokenCurve(samples: [nil, 0, nil, nil, nil, 10, nil], in: bounds)
        precondition(sparse.line.isEmpty)
        precondition(sparse.isolated == [CGPoint(x: 13, y: 20), CGPoint(x: 53, y: 4)])
        let onlyToday = TokenCurve(samples: [nil, nil, 8], in: bounds)
        precondition(onlyToday.isolated == [CGPoint(x: 63, y: 12)])
        let weekend = TokenCurve(samples: [10, 0, 0, 9, 1, 0, nil], in: bounds)
        precondition(weekend.line.boundingRect == CGRect(x: 3, y: 4, width: 50, height: 16))
        weekend.line.forEach { element in
            if case let .curve(p, a, b) = element, p.x == 23 {
                precondition(p.y == 20 && a.y == 20 && b.y == 20, "Flat zero days must stay at zero")
            }
        }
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
        let grouped = DeskStatus("  App · Codex  ·  Run  ")
        precondition(grouped?.agent == "App · Codex" && grouped?.state == "Run" && grouped?.tint == .red)
        precondition(DeskStatus("Claude Code·Wait")?.tint == .orange)
        precondition(DeskStatus("Agent · Idle")?.tint == Color(red: 0.09, green: 0.68, blue: 0.44))
        precondition(DeskStatus("Agent · Load")?.tint == .secondary)
        precondition(DeskStatus("等待工具") == nil && DeskStatus(" · Idle") == nil && DeskStatus("App · Custom") == nil)
        precondition(DeskEntry(date: stamp.addingTimeInterval(-1), report: gallery.report).liveStatus == nil)
        precondition(DeskEntry(date: expiration.addingTimeInterval(-1), report: gallery.report).liveStatus != nil)
        let expired = DeskEntry(date: expiration, report: gallery.report)
        precondition(expired.liveStatus == nil && empty.liveStatus == nil)
        precondition(expired.week(calendar: calendar) == gallery.week(calendar: calendar))
        let schedule = gallery.timelineDates(calendar: calendar)
        precondition(empty.timelineDates(calendar: calendar) == [stamp])
        precondition(schedule.count <= 10 && schedule.contains(stamp.addingTimeInterval(60)))
        let small = gallery.timelineDates(calendar: calendar, showsCountdown: false)
        precondition(!small.contains(stamp.addingTimeInterval(60)) && small.contains(expiration))
        precondition(small.contains(nextDay) && small.contains(stamp.addingTimeInterval(18 * 60)))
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
        precondition(DeskEntry(date: stamp, report: fading).visibleBudgets.count == 1)
        precondition(DeskEntry(date: stamp.addingTimeInterval(1710), report: fading).visibleBudgets.isEmpty)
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
        let quiet = DeskReport(stamp: stamp, headline: "Codex · Idle", badge: nil,
                               series: Array(repeating: 0, count: 7), budgets: [
                                Budget(source: "Codex", tier: nil, limits: [
                                    Allowance(minutes: 300, percent: 12, renews: stamp.addingTimeInterval(3600))
                                ], credits: nil, activity: stamp)
                               ], activityDays: Array(repeating: 0, count: 112))
        previews.append(("quiet", DeskEntry(date: stamp, report: quiet)))
        previews.append(("stale", stale))
        let hidden = DeskReport(stamp: stamp, headline: "Antigravity · Wait", badge: nil,
                                series: gallery.report!.series, budgets: [],
                                activityDays: gallery.report!.activityDays, leaders: summary.leaders)
        let hiddenEntry = DeskEntry(date: stamp, report: hidden)
        precondition(hiddenEntry.visibleBudgets.isEmpty && hiddenEntry.week() == gallery.week())
        precondition(hiddenEntry.liveStatus == hidden.headline)
        precondition(!hiddenEntry.timelineDates().contains(stamp.addingTimeInterval(18 * 60)))
        previews.append(("hidden", hiddenEntry))

        let one = DeskReport(stamp: stamp, headline: "GitHub Copilot · Idle", badge: nil,
                             series: [nil, nil, nil, nil, nil, nil, 1_932_000_000],
                             budgets: [snapshot], leaders: summary.leaders, grokSnapshotModels: [])
        previews.append(("one", DeskEntry(date: stamp, report: one)))
        let codex = Budget(source: "Codex", tier: nil,
                           limits: [Allowance(minutes: 300, percent: 82, renews: stamp.addingTimeInterval(5160)),
                                    Allowance(minutes: 10080, percent: 73, renews: stamp.addingTimeInterval(162000))],
                           credits: 2, activity: stamp)
        let agy = Budget(source: "Antigravity", tier: nil, limits: dual, credits: 1, activity: stamp)
        let history: [Int?] = (0..<105).map { day in
            (day + 1).isMultiple(of: 4) ? 0 : (day * 47 % 113) * 1_000_000
        }
        let sample = DeskReport(stamp: stamp, headline: "Codex · Run", badge: nil, series: gallery.report!.series,
                                budgets: [codex, agy], activityDays: history + gallery.report!.series,
                                leaders: gallery.report!.leaders, activeDayCount: 137)
        previews.append(("summary", DeskEntry(date: stamp, report: sample)))
        // Exercise the longest headline alongside two full quotas and four models.
        let noHistory = DeskReport(stamp: stamp, headline: "GitHub Copilot · Wait", badge: nil,
                                   series: sample.series, budgets: sample.budgets, leaders: sample.leaders)
        previews.append(("no-history", DeskEntry(date: stamp, report: noHistory)))
        // A cached v0.8 report may still contain an image. It must not
        // reintroduce a status icon or shift the new text-only layout.
        let icon = ProviderLogo.menuImage(name: "Codex").tiffRepresentation!
        let legacy = DeskReport(stamp: stamp, headline: sample.headline, badge: icon, series: sample.series,
                                budgets: sample.budgets, activityDays: sample.activityDays, leaders: sample.leaders,
                                activeDayCount: sample.activeDayCount)
        previews.append(("legacy", DeskEntry(date: stamp, report: legacy)))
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
                var summaryPNG: Data?
                for (name, preview) in previews {
                    let card = DeskCard(entry: preview, family: family)
                        .frame(width: width, height: height)
                        .background(DeskBackground())
                        .clipShape(RoundedRectangle(cornerRadius: width == 344 || width == 164 ? 27.88 : 27,
                                                   style: .continuous))
                        .environment(\.colorScheme, scheme)
                    let renderer = ImageRenderer(content: card)
                    renderer.scale = 2
                    guard let image = renderer.cgImage else { preconditionFailure("Cannot render widget") }
                    precondition(image.width == Int(width * 2) && image.height == Int(height * 2))
                    let path = environment["WIDGET_PREVIEWS"]
                    if path != nil || name == "summary" || name == "legacy" {
                        let file = "\(name)-\(family)-\(Int(width))-\(scheme).png"
                        let bitmap = NSBitmapImageRep(cgImage: image)
                        guard let png = bitmap.representation(using: .png, properties: [:])
                        else { preconditionFailure("Cannot encode \(file)") }
                        if name == "summary" {
                            summaryPNG = png
                            if family == .systemLarge && width == 344 { checkDesktopLayout(bitmap) }
                        } else if name == "legacy" {
                            precondition(summaryPNG == png, "Legacy badge changed \(file)")
                        }
                        if let path {
                            let url = URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent(file)
                            try png.write(to: url)
                        }
                    }
                    renders += 1
                }
            }
        }
        print("Widget checks passed (status expiry, calendar rollover, refresh times, model brands, ranking, curves, gaps, zeros, \(renders) renders)")
    }
}
#endif
