import SwiftUI
import WidgetKit

#if !WIDGET_CHECKS
@main
#endif
struct DeskWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: DeskReport.kind, provider: DeskProvider()) { entry in
            DeskView(entry: entry)
        }
        .configurationDisplayName("Orbit")
        .description("查看运行状态、全部 Token、近 7 天趋势和最近两家服务的剩余额度。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

struct DeskEntry: TimelineEntry {
    let date: Date
    let report: DeskReport?

    // Two missed one-minute host updates make a running/waiting signal unreliable.
    static let statusLifetime: TimeInterval = 120

    var liveStatus: String? {
        guard let report, (0..<Self.statusLifetime).contains(date.timeIntervalSince(report.stamp)) else { return nil }
        let headline = report.headline.trimmingCharacters(in: .whitespacesAndNewlines)
        return headline.isEmpty ? nil : headline
    }

    // Respect the host's filtered list. An expired session is not a quota.
    var visibleBudgets: [Budget] {
        guard let report else { return [] }
        return report.budgets.prefix(2).compactMap { $0.valid(at: date) }.filter {
            !$0.limits.isEmpty || $0.credits != nil
        }
    }

    func week(calendar: Calendar = .current) -> [Int?] {
        guard let report else { return Array(repeating: nil, count: 7) }
        return recentSamples(report.series, from: report.stamp, to: date, calendar: calendar)
    }

    static func change(_ samples: [Int?]) -> String {
        guard samples.count == 7, let today = samples[6], let first = samples[0],
              first > 0 else { return "—" }
        let percent = ((Double(today) / Double(first) - 1) * 100).rounded()
        let number = abs(percent).formatted(.number.precision(.fractionLength(0)))
        return (percent > 0 ? "+" : percent < 0 ? "−" : "") + number + "%"
    }

    func history(calendar: Calendar = .current) -> [Int?] {
        guard let report, report.activityDays.count == 112 else { return [] }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: report.stamp),
                                           to: calendar.startOfDay(for: date)).day ?? 112
        guard (0..<112).contains(days) else { return [] }
        return Array(report.activityDays.dropFirst(days)) + Array(repeating: nil, count: days)
    }

    func models(calendar: Calendar = .current) -> [(key: String, value: Int)] {
        guard let report, calendar.isDate(report.stamp, inSameDayAs: date) else { return [] }
        return report.leaders.filter { $0.value > 0 }.sorted {
            $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value
        }
    }

    // Refresh even if the host is suspended, especially at midnight and when
    // a reset or session expiry falls between two relative-time ticks.
    var refreshDate: Date { date.addingTimeInterval(report == nil ? 5 * 60 : 15 * 60) }

    func timelineDates(calendar: Calendar = .current, showsCountdown: Bool = true) -> [Date] {
        guard let report else { return [date] }
        var dates: Set<Date> = [date]
        if liveStatus != nil {
            dates.insert(report.stamp.addingTimeInterval(Self.statusLifetime))
        }
        if let midnight = calendar.dateInterval(of: .day, for: date)?.end {
            dates.insert(midnight)
        }
        let budgets = report.budgets.prefix(2)
        for budget in budgets {
            if let stamp = budget.sessionStamp {
                dates.insert(stamp.addingTimeInterval(1800))
            }
        }
        let windows = budgets.flatMap(\.limits)
        dates.formUnion(windows.compactMap(\.renews))
        // WidgetKit renders and archives every entry up front. Keep the first
        // two minute ticks through the status lifetime, then a five-minute
        // fallback if the host stops sending its one-minute heartbeat.
        if showsCountdown {
            var previous = date
            for minute in [1, 2, 5, 10, 15] {
                let next = date.addingTimeInterval(Double(minute * 60))
                if windows.contains(where: { $0.resetText(at: previous) != $0.resetText(at: next) }) {
                    dates.insert(next)
                }
                previous = next
            }
        }
        return dates.filter { $0 >= date }.sorted()
    }

    static func gallery(at now: Date) -> DeskEntry {
        let samples: [Int?] = [153_700_000, 75_600_000, 42_300_000, 99_500_000,
                               125_000_000, 53_600_000, 123_300_000]
        let history: [Int?] = (0..<105).map { index in
            (index % 7 > 4 || (22..<65).contains(index)) ? 0 : (index * 47 % 113) * 1_000_000
        }
        return DeskEntry(date: now, report: DeskReport(
            stamp: now, headline: "Codex · Run", badge: nil, series: samples,
            budgets: [
                Budget(source: "Antigravity", tier: nil, limits: [
                    Allowance(minutes: 300, percent: 69, renews: now.addingTimeInterval(18 * 60)),
                    Allowance(minutes: 10080, percent: 54, renews: now.addingTimeInterval(90 * 3600))
                ], credits: nil, activity: now),
                Budget(source: "Codex", tier: nil, limits: [
                    Allowance(minutes: 10080, percent: 73, renews: now.addingTimeInterval(90 * 3600))
                ], credits: 0, activity: now)
            ], activityDays: history + samples,
            leaders: ["gpt-5.4": 99_200_000, "gemini-3-pro": 16_300_000,
                      "claude-sonnet-4": 7_400_000, "grok-4": 400_000]))
    }
}

private struct DeskProvider: TimelineProvider {
    func placeholder(in context: Context) -> DeskEntry {
        DeskEntry(date: Date(), report: nil)
    }

    private func read() -> DeskReport? {
        guard let data = try? Data(contentsOf: DeskReport.file) else { return nil }
        return try? JSONDecoder().decode(DeskReport.self, from: data)
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (DeskEntry) -> Void) {
        let now = Date()
        completion(context.isPreview ? .gallery(at: now) : DeskEntry(date: now, report: read()))
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<DeskEntry>) -> Void) {
        let now = Date()
        let current = DeskEntry(date: now, report: read())
        let dates = current.timelineDates(showsCountdown: context.family != .systemSmall)
        let entries = dates.map { DeskEntry(date: $0, report: current.report) }
        completion(Timeline(entries: entries, policy: .after(current.refreshDate)))
    }
}

private struct DeskView: View {
    let entry: DeskEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        DeskCard(entry: entry, family: family)
            .containerBackground(for: .widget) { DeskBackground() }
    }
}

struct DeskBackground: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        scheme == .dark ? Color(red: 0.116, green: 0.124, blue: 0.133)
                        : Color(red: 0.97, green: 0.973, blue: 0.98)
    }
}

private func compactCount(_ value: Int) -> String {
    for (scale, unit) in [(1_000_000_000, "B"), (1_000_000, "M"), (1_000, "K")] where value >= scale {
        let number = Double(value) / Double(scale)
        return number.formatted(.number.precision(.fractionLength(0...1))) + unit
    }
    return String(value)
}

private let trendBlue = Color(red: 0.15, green: 0.39, blue: 1)

/// Older snapshots store the whole headline as one string. Keep agent names
/// intact even if they contain a separator, and preserve unrecognized labels.
struct DeskStatus {
    let agent: String
    let state: String
    let tint: Color

    init?(_ headline: String) {
        guard let divider = headline.lastIndex(of: "·") else { return nil }
        agent = headline[..<divider].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !agent.isEmpty else { return nil }
        state = headline[headline.index(after: divider)...].trimmingCharacters(in: .whitespacesAndNewlines)
        // Match the Agent activity panel's Lamp.readable colors.
        switch state {
        case "Run": tint = .red
        case "Wait": tint = .orange
        case "Idle": tint = Color(red: 0.09, green: 0.68, blue: 0.44)
        case "Load": tint = .secondary
        default: return nil
        }
    }
}

private struct DeskSignal: View {
    let entry: DeskEntry
    var compact = false

    var body: some View {
        Group {
            if let headline = entry.liveStatus {
                HStack(spacing: compact ? 4 : 5) {
                    if let status = DeskStatus(headline) {
                        Text(status.agent)
                        Circle().fill(status.tint)
                            .frame(width: compact ? 4.5 : 5.5, height: compact ? 4.5 : 5.5)
                        Text(status.state).fixedSize()
                    } else {
                        Text(headline)
                    }
                }
                .font(.system(size: compact ? 12 : 14.5, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.78))
                .tracking(-0.1)
                .minimumScaleFactor(0.78)
                .truncationMode(.middle)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("运行状态，\(headline)")
            } else if let stamp = entry.report?.stamp {
                let sameDay = Calendar.current.isDate(stamp, inSameDayAs: entry.date)
                Text("更新于 " + stamp.formatted(date: sameDay ? .omitted : .numeric, time: .shortened))
                    .accessibilityLabel("上次更新于 \(stamp.formatted())")
            } else {
                Text("待同步")
            }
        }
        .font(.system(size: compact ? 9 : 10.5, weight: .medium))
        .foregroundStyle(.secondary)
    }
}

struct DeskCard: View {
    let entry: DeskEntry
    let family: WidgetFamily
    private var small: Bool { family == .systemSmall }
    private var large: Bool { family == .systemLarge }

    var body: some View {
        GeometryReader { proxy in
            let height = proxy.size.height
            let week = entry.week()
            let budgets = entry.visibleBudgets
            // Reserve the same bottom row whether quotas are shown or hidden.
            let overviewHeight = height * 0.616
            VStack(alignment: .leading, spacing: 0) {
                if entry.report == nil {
                    VStack(spacing: 4) {
                        Text("Orbit").font(.system(size: 24, weight: .semibold))
                        Text("打开 Orbit 同步用量").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    if budgets.isEmpty {
                        summaryWithoutQuotas(week)
                            .frame(height: large ? overviewHeight : nil)
                    } else if large {
                        VStack(spacing: height * 0.027) {
                            largeHeader(week)
                                .frame(height: height * 0.283)
                            quotaRows(budgets)
                        }
                        .frame(height: overviewHeight)
                    } else {
                        if small {
                            compactHeader(week)
                                .frame(height: height * 0.495)
                        } else {
                            mediumHeader(week)
                                .frame(height: height * 0.47)
                        }
                        quotaRows(budgets)
                    }
                    if large {
                        HStack(spacing: 23) {
                            ActivityView(history: entry.history(), now: entry.date,
                                         activeDayCount: entry.report?.activeDayCount)
                            ModelList(models: entry.models(), today: week[6], estimated: entry.report?.grokSnapshotModels ?? [])
                        }
                        .padding(.top, height * 0.029)
                        .padding(.bottom, height * 0.035)
                    }
                }
            }
            .padding(.horizontal, proxy.size.width * (small ? 0.075 : 0.044))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    private var title: some View {
        Text("TODAY")
            .font(.system(size: small ? 9 : 10.5, weight: .medium))
            .foregroundStyle(.secondary)
            .fixedSize()
    }

    private func change(_ week: [Int?]) -> some View {
        Text(DeskEntry.change(week))
            .font(.system(size: small ? 9 : 10.5, weight: .medium))
            .foregroundStyle(.secondary)
            .accessibilityLabel("与七天趋势首日相比")
            .accessibilityValue(DeskEntry.change(week))
    }

    private func total(_ count: Int?) -> some View {
        Text(count.map { (entry.report?.grokSnapshotModels == nil ? "" : "≈") + compactCount($0) } ?? "—")
            .font(.system(size: small ? 25 : large ? 39 : 36, weight: .semibold))
            .monospacedDigit()
            .tracking(small ? 0 : 0.3)
            .minimumScaleFactor(0.55)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel("今日全部 Token")
            .accessibilityValue(count.map { $0.formatted() } ?? "暂无数据")
    }

    private func trend(_ week: [Int?]) -> some View {
        Group {
            if week.contains(where: { $0 != nil }) {
                Canvas { context, size in
                    let rect = CGRect(origin: .zero, size: size).insetBy(dx: 2, dy: max(2, size.height * 0.1))
                    guard rect.width > 0, rect.height > 0 else { return }
                    let curve = TokenCurve(samples: week, in: rect)
                    context.stroke(curve.line, with: .color(trendBlue),
                                   style: StrokeStyle(lineWidth: small ? 1.35 : 1.7, lineCap: .round))
                    for point in curve.isolated {
                        let dot = CGRect(origin: point, size: .zero).insetBy(dx: -1.8, dy: -1.8)
                        context.fill(Path(ellipseIn: dot), with: .color(trendBlue))
                    }
                }
                .widgetAccentable()
            } else {
                Text(small ? "暂无记录" : "近 7 天暂无记录")
                    .font(.system(size: small ? 9 : 11))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("近七天全部 Token")
        .accessibilityValue(week.map { $0.map(String.init) ?? "缺测" }.joined(separator: "，"))
    }

    private func largeHeader(_ week: [Int?]) -> some View {
        HStack(alignment: .bottom, spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                title
                total(week[6])
                DeskSignal(entry: entry)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 2) {
                change(week)
                trend(week)
            }
            .padding(.top, 20)
        }
        .padding(.top, 12)
        .padding(.bottom, 4)
    }

    private func mediumHeader(_ week: [Int?]) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                title
                DeskSignal(entry: entry)
                Spacer(minLength: 4)
                change(week)
            }
            HStack(spacing: 14) {
                total(week[6])
                trend(week).padding(.vertical, 4)
            }
        }
        .padding(.top, 10)
        .padding(.bottom, 4)
    }

    private func compactHeader(_ week: [Int?]) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack {
                title
                Spacer(minLength: 0)
                change(week)
            }
            HStack(spacing: 7) {
                total(week[6])
                trend(week).padding(.vertical, 3)
            }
            DeskSignal(entry: entry, compact: true)
        }
        .padding(.top, 10)
        .padding(.bottom, 4)
    }

    // When all quotas are hidden, give their space to the trend and keep the
    // activity and model columns anchored at the bottom of the large widget.
    private func summaryWithoutQuotas(_ week: [Int?]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                title
                Spacer(minLength: 4)
                change(week)
            }
            total(week[6])
            DeskSignal(entry: entry, compact: small)
            trend(week)
        }
        .padding(.vertical, small ? 12 : 14)
    }

    private func quotaRows(_ budgets: [Budget]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if large {
                Text("额度").sectionLabel()
            }
            ForEach(budgets, id: \.source) { budget in
                QuotaRow(budget: budget, time: entry.date, family: family)
                    .frame(maxHeight: .infinity)
            }
        }
        .padding(.top, large ? 10 : 2)
        .padding(.bottom, large ? 4 : 8)
    }
}

extension Allowance {
    var title: String {
        switch minutes {
        case 300: "5-hour"
        case 10080: "Weekly"
        default: label
        }
    }

    func resetText(at date: Date) -> String {
        guard let renews else { return "重置时间 —" }
        let interval = renews.timeIntervalSince(date)
        guard interval > 0 else { return "等待更新" }
        let minutes = Int(ceil(interval / 60))
        let hours = minutes / 60
        let days = hours / 24
        var text: String
        if days > 0 {
            text = "\(days)d" + (hours % 24 > 0 ? " \(hours % 24)h" : "")
        } else if hours > 0 {
            text = "\(hours)h" + (minutes % 60 > 0 ? " \(minutes % 60)m" : "")
        } else {
            text = "\(minutes)m"
        }
        return text + " 后重置"
    }
}

private struct QuotaRow: View {
    let budget: Budget
    let time: Date
    let family: WidgetFamily
    @Environment(\.colorScheme) private var scheme

    private var small: Bool { family == .systemSmall }
    private var large: Bool { family == .systemLarge }
    private var tint: Color { ModelBrand(budget.source).tint(scheme) }

    var body: some View {
        let windows = budget.limits.sorted { $0.minutes < $1.minutes }
        if small {
            VStack(spacing: 3) {
                HStack(spacing: 3) {
                    logo
                    name
                    Spacer(minLength: 0)
                    resets
                }
                meters(windows)
            }
        } else {
            HStack(spacing: 9) {
                HStack(spacing: 5) {
                    logo
                    VStack(alignment: .leading, spacing: 2) {
                        name
                        resets
                    }
                }
                .frame(width: large ? 94 : 92, alignment: .leading)
                meters(windows)
            }
        }
    }

    private var logo: some View {
        let side: CGFloat = small ? 13 : 16.5
        return ProviderLogo(name: budget.source)
            .frame(width: side, height: side)
    }

    private var name: some View {
        Text(budget.source)
            .font(.system(size: small ? 10 : 11, weight: .semibold))
            .tracking(-0.12)
            .layoutPriority(1)
    }

    private var resets: some View {
        let text = budget.credits.map { "\($0) 次" } ?? "—"
        return HStack(spacing: 2) {
            if let stamp = budget.sessionStamp {
                Text(stamp, format: .dateTime.hour().minute())
            }
            Text(small ? "重置 \(text)" : "可重置 \(text)")
        }
        .font(.system(size: small ? 8 : 8.5))
        .foregroundStyle(.secondary.opacity(0.85))
    }

    @ViewBuilder private func meters(_ windows: [Allowance]) -> some View {
        if windows.isEmpty {
            Text("暂无额度数据")
                .font(.system(size: small ? 9 : 10))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(spacing: small ? 7 : 11) {
                ForEach(Array(windows.prefix(2).enumerated()), id: \.offset) { _, window in
                    let expired = window.renews.map { $0 <= time } ?? false
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 2) {
                            Text(small ? window.label : window.title)
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                            let percent = expired ? "—" : "\(window.percent)%"
                            Text(small ? percent : "剩余 \(percent)")
                        }
                        .font(.system(size: small ? 9 : 9.5, weight: .medium))
                        .tracking(-0.08)
                        Meter(fraction: expired ? 0 : Double(window.percent) / 100, tint: tint)
                        if !small {
                            Text(window.resetText(at: time))
                                .font(.system(size: 8.5))
                                .foregroundStyle(.secondary.opacity(0.83))
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }
}

private struct Meter: View {
    let fraction: Double
    let tint: Color

    var body: some View {
        GeometryReader { proxy in
            Capsule().fill(.primary.opacity(0.075))
                .overlay(alignment: .leading) {
                    Capsule().fill(tint)
                        .frame(width: proxy.size.width * min(1, max(0, fraction)))
                }
        }
        .frame(height: 2)
    }
}

/// Each column is a calendar week, beginning on Sunday. Future days in
/// the rightmost column are left empty instead of moving the whole grid daily.
struct ActivityGrid {
    let samples: [Int?]
    let months: [(column: Int, number: Int)]
    init(history: [Int?], now: Date, calendar: Calendar = .current) {
        let trailing = 7 - calendar.component(.weekday, from: now)
        let known = history.suffix(112 - trailing)
        samples = Array(repeating: nil, count: 112 - trailing - known.count)
            + known + Array(repeating: nil, count: trailing)
        months = (0..<(112 - trailing)).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset + trailing - 111, to: now),
                  offset == 0 || calendar.component(.day, from: date) == 1 else { return nil }
            return (offset / 7, calendar.component(.month, from: date))
        }
    }
}

private struct ActivityView: View {
    let history: [Int?]
    let now: Date
    let activeDayCount: Int?

    var body: some View {
        let known = history.compactMap { $0 }
        let activeCount = known.filter { $0 > 0 }.count
        let grid = ActivityGrid(history: history, now: now)
        let peak = Double(max(1, grid.samples.compactMap { $0 }.max() ?? 1))
        VStack(alignment: .leading, spacing: 0) {
            Text("活动").sectionLabel(size: 10)
            Spacer(minLength: 4)
            Canvas { context, size in
                let xStep = size.width / 16
                let yStep = size.height / 7
                let side = min(xStep, yStep) * 0.79
                for index in 0..<112 {
                    let rect = CGRect(x: CGFloat(index / 7) * xStep, y: CGFloat(index % 7) * yStep,
                                      width: side, height: side)
                    let tile = Path(roundedRect: rect, cornerRadius: side * 0.24)
                    let sample = grid.samples[index]
                    let tint: Color
                    if let sample, sample > 0 {
                        tint = trendBlue.opacity(0.25 + 0.75 * Double(sample) / peak)
                    } else {
                        tint = .primary.opacity(0.11)
                    }
                    context.fill(tile, with: .color(tint))
                }
            }
            .aspectRatio(16 / 7, contentMode: .fit)
            .accessibilityLabel("近 112 天用量，缺测 \(112 - known.count) 天")
            GeometryReader { proxy in
                ForEach(grid.months.indices, id: \.self) { index in
                    let month = grid.months[index]
                    let x = CGFloat(month.column) * proxy.size.width / 16
                    if index == grid.months.count - 1 || grid.months[index + 1].column - month.column >= 3 {
                        Text("\(month.number)月")
                            .offset(x: min(x, max(0, proxy.size.width - 22)))
                    }
                }
            }
            .frame(height: 11)
            .font(.system(size: 8.5))
            .foregroundStyle(.secondary.opacity(0.82))
            .padding(.top, 3)
            Spacer(minLength: 3)
            let recent = known.isEmpty ? "暂无活动记录" : "近 112 天活跃 \(activeCount) 天"
            Text(activeDayCount.map { "活跃 \($0) 天" } ?? recent)
                .font(.system(size: 8.5, weight: .regular))
                .foregroundStyle(.secondary)
        }
        .padding(.trailing, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

enum ModelBrand: Equatable {
    case openAI, antigravity, gemini, claude, grok, other

    init(_ model: String) {
        let parts = Set(model.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        // Provider-qualified IDs can also contain a host name, e.g. antigravity/claude-...
        if parts.contains("gemini") { self = .gemini }
        else if !parts.isDisjoint(with: ["claude", "anthropic", "opus", "sonnet", "haiku"]) { self = .claude }
        else if !parts.isDisjoint(with: ["grok", "xai"]) { self = .grok }
        else if !parts.isDisjoint(with: ["gpt", "chatgpt", "openai", "codex", "o1", "o3", "o4"]) { self = .openAI }
        else if !parts.isDisjoint(with: ["antigravity", "agy"]) { self = .antigravity }
        else { self = .other }
    }

    func tint(_ scheme: ColorScheme) -> Color {
        switch self {
        case .openAI: scheme == .dark ? .mint : Color(red: 0.15, green: 0.36, blue: 0.39)
        case .antigravity, .gemini: scheme == .dark ? .cyan : Color(red: 0.13, green: 0.29, blue: 0.55)
        case .claude: scheme == .dark ? .orange : Color(red: 0.76, green: 0.34, blue: 0.19)
        case .grok: .primary.opacity(0.82)
        case .other: .secondary
        }
    }
}

private struct BrandMark: View {
    let brand: ModelBrand

    var body: some View {
        switch brand {
        case .openAI: ProviderLogo(name: "Codex")
        case .antigravity: ProviderLogo(name: "Antigravity")
        case .gemini: ProviderLogo(name: "Gemini")
        case .claude: ProviderLogo(name: "Claude Code")
        case .grok: ProviderLogo(name: "xAI")
        case .other: Image(systemName: "cube").resizable().scaledToFit().foregroundStyle(.secondary)
        }
    }
}

private struct ModelList: View {
    let models: [(key: String, value: Int)]
    let today: Int?
    let estimated: [String]
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let total = max(Double(today ?? 0), models.reduce(0.0) { $0 + Double($1.value) })
        VStack(alignment: .leading, spacing: 0) {
            Text("模型").sectionLabel(size: 10)
            if models.isEmpty {
                Text("暂无模型记录").emptyDetail()
            } else {
                ForEach(models.prefix(4), id: \.key) { model in
                    VStack(spacing: 3.5) {
                        HStack(spacing: 5) {
                            BrandMark(brand: ModelBrand(model.key))
                                .frame(width: 11, height: 11)
                                .accessibilityHidden(true)
                            Text(model.key)
                                .font(.system(size: 10, weight: .medium))
                                .tracking(-0.1)
                                .minimumScaleFactor(0.97)
                                .truncationMode(.tail)
                            Spacer(minLength: 0)
                            Text((estimated.contains(model.key) ? "≈" : "") + compactCount(model.value))
                                .font(.system(size: 9, weight: .medium))
                                .fixedSize()
                                .foregroundStyle(.secondary)
                        }
                        Meter(fraction: Double(model.value) / total, tint: ModelBrand(model.key).tint(scheme))
                    }
                    .frame(maxHeight: .infinity)
                }
                ForEach(0..<max(0, 4 - models.count), id: \.self) { _ in
                    Color.clear.frame(maxHeight: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private extension Text {
    func sectionLabel(size: CGFloat = 10.5) -> some View {
        self.font(.system(size: size, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.bottom, 3)
    }

    func emptyDetail() -> some View {
        self.font(.system(size: 10))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// Missing days break the curve. Isolated samples keep their calendar positions.
struct TokenCurve {
    var line = Path()
    var isolated = [CGPoint]()

    init(samples: [Int?], in rect: CGRect) {
        let samples = samples.map { $0.map { max(0, $0) } }
        let values = samples.compactMap { $0 }
        let low = values.min() ?? 0, high = values.max() ?? 0
        let step = rect.width / CGFloat(max(1, samples.count - 1))
        let points = samples.enumerated().map { index, sample -> CGPoint? in
            guard let sample else { return nil }
            let ratio: CGFloat = low == high ? (high == 0 ? 0 : 0.5)
                : CGFloat(sample - low) / CGFloat(high - low)
            return CGPoint(x: rect.minX + CGFloat(index) * step, y: rect.maxY - rect.height * ratio)
        }
        for run in points.split(separator: nil) {
            let points = run.compactMap { $0 }
            guard let first = points.first else { continue }
            guard points.count > 1 else {
                isolated.append(first)
                continue
            }
            line.move(to: first)
            // Use the harmonic mean of adjacent slopes and a horizontal tangent
            // at local extrema. The curve cannot overshoot either observation.
            let slopes = zip(points, points.dropFirst()).map { $1.y - $0.y }
            func tangent(_ index: Int) -> CGFloat {
                if index == 0 { return slopes[0] }
                if index == slopes.count { return slopes[index - 1] }
                let a = slopes[index - 1], b = slopes[index]
                return a * b > 0 ? 2 * a * b / (a + b) : 0
            }
            for i in 1..<points.count {
                let start = points[i - 1], end = points[i]
                line.addCurve(to: end,
                    control1: CGPoint(x: start.x + step / 3, y: start.y + tangent(i - 1) / 3),
                    control2: CGPoint(x: end.x - step / 3, y: end.y - tangent(i) / 3))
            }
        }
    }
}
