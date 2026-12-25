import AppKit
import SwiftUI
import Combine
import QuartzCore
import WidgetKit

@MainActor
final class MenuAgent: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let monitor = Console()
    private var item: NSStatusItem!
    private let panel = NSPopover()
    private let badge = BadgeView()
    private var host: NSHostingController<Panel>!
    private var binding: AnyCancellable?
    private var carousel: Task<Void, Never>?
    private var sliding: Task<Void, Never>?
    private var needsRefresh = false
    private var page = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // Keep the position chosen before the Orbit rename.
        item.autosaveName = "NextIndicator"
        if let button = item.button {
            button.title = ""
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleNone
            // Let the status bar tint template artwork for the wallpaper of each screen.
            button.contentTintColor = nil
            badge.frame = button.bounds
            badge.autoresizingMask = [.width, .height]
            button.addSubview(badge)
            button.alignment = .left
            button.target = self
            button.action = #selector(showPanel(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        panel.behavior = .transient
        panel.delegate = self
        host = NSHostingController(rootView: Panel(monitor: monitor))
        panel.contentViewController = host
        let hasBalance = monitor.$options.map { $0.codeAPIAgents != nil }.removeDuplicates()
        let pages = monitor.$editing.combineLatest(monitor.$listingAgents, monitor.$configuringBalance, hasBalance)
        binding = pages.sink { [weak self] _ in
            // Published values fire before committing. Size the settled page.
            Task { @MainActor in
                guard let self else { return }
                if self.monitor.editing && self.monitor.listingAgents {
                    self.monitor.listingAgents = false
                    return
                }
                if !self.monitor.editing && self.monitor.configuringBalance {
                    self.monitor.configuringBalance = false
                    return
                }
                self.sizePanel()
            }
        }
        monitor.onChange = { [weak self] preferencesUpdated in
            guard let self else { return }
            if preferencesUpdated { configure() }
            else { render() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(motionSettingChanged(_:)),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil
        )
        configure()
        monitor.start()
        // A manual replacement or an older updater can leave Glance running
        // against the previous bundle, rejecting the first timeline refresh.
        Task {
            if await WidgetRecovery.retireStale(installed: Bundle.main.bundleURL) {
                WidgetCenter.shared.reloadTimelines(ofKind: DeskReport.kind)
            }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let cleanup = monitor.cancelUpdateForQuit() else { return .terminateNow }
        Task {
            await cleanup.value
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        monitor.stop()
        carousel?.cancel()
        sliding?.cancel()
        if let item { NSStatusBar.system.removeStatusItem(item) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !panel.isShown, let button = item?.button { present(button, options: false) }
        return true
    }

    func popoverDidShow(_ notification: Notification) { monitor.panelVisible = true }
    func popoverDidClose(_ notification: Notification) { monitor.panelVisible = false }

    private func configure() {
        carousel?.cancel()
        cancelSlide()
        let options = monitor.options
        // Keep the current provider when switching between period and reset time.
        if !options.showQuota { page = 0 }
        syncAppearance()
        render()
        if options.showQuota {
            carousel = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(options.seconds)) } catch { return }
                    guard let self else { return }
                    let count = available.count
                    guard count > 0, sliding == nil else { continue }
                    if count == 1 {
                        // Even without a page change, the displayed countdown can cross a boundary.
                        if options.showResetTime { render() }
                        continue
                    }
                    page = (page + 1) % count
                    render(advance: true)
                }
            }
        }
    }

    private func syncAppearance() {
        let appearance: NSAppearance? = switch monitor.options.tone {
        case .day: NSAppearance(named: .aqua)
        case .night: NSAppearance(named: .darkAqua)
        case .device: nil
        }
        panel.appearance = appearance
        host.view.appearance = appearance
        host.view.window?.appearance = appearance
    }

    @objc private func motionSettingChanged(_ notification: Notification) {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { cancelSlide() }
        render()
    }

    private func cancelSlide() {
        sliding?.cancel()
        sliding = nil
        needsRefresh = false
    }

    private func animate(_ slide: CompactItem.Slide, on button: NSStatusBarButton) {
        sliding = Task { [weak self] in
            let start = CACurrentMediaTime()
            while true {
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
                guard !Task.isCancelled else { return }
                let t = (CACurrentMediaTime() - start) / 0.28
                if t >= 1 { break }
                button.image = slide.frame(at: t * t * (3 - 2 * t))
            }
            button.image = slide.destination
            guard let self else { return }
            sliding = nil
            if needsRefresh { render() }
        }
    }

    private var available: [Budget] { monitor.rows.filter { !$0.limits.isEmpty } }

    private func render(advance: Bool = false) {
        // A concurrent sample must not replace the rolling image for a single frame.
        guard sliding == nil else { needsRefresh = true; return }
        needsRefresh = false
        guard let button = item?.button else { return }
        let options = monitor.options
        let work = monitor.data.work
        let rows = available
        let budget = !options.showQuota || rows.isEmpty ? nil : rows[page % rows.count]
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        // Use the same instant for the menu item and accessibility label.
        let now = Date()
        let target = CompactItem.image(options: options, work: work, budget: budget, now: now)
        if advance, let slide = CompactItem.Slide(from: button.image, to: target,
                                                   reduceMotion: reduceMotion, options: options) {
            animate(slide, on: button)
        } else {
            button.image = target
        }
        badge.isHidden = !options.showBadge
        badge.show(options.face, work.lamp, moving: options.showBadge && !reduceMotion, sampled: work.sampled)
        // VoiceOver can still identify the agent, state and provider without a hover tooltip.
        var spoken = options
        spoken.showStatus = true
        spoken.showLogo = true
        let summary = spoken.menuCaption(work: work, budget: budget, now: now)
        button.setAccessibilityLabel("Orbit \(work.sources) \(summary)")
    }

    @objc private func showPanel(_ sender: NSStatusBarButton) {
        let editing = NSApp.currentEvent?.type == .rightMouseUp ||
            NSApp.currentEvent?.modifierFlags.contains(.control) == true
        if panel.isShown {
            if editing && !monitor.editing {
                monitor.listingAgents = false
                monitor.editing = true
            } else {
                panel.performClose(nil)
            }
        } else {
            present(sender, options: editing)
        }
    }

    private func present(_ button: NSStatusBarButton, options: Bool) {
        monitor.listingAgents = false
        monitor.editing = options
        sizePanel()
        panel.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        // AppKit creates the popover window lazily on presentation.
        syncAppearance()
        host.view.window?.makeKey()
    }

    private func sizePanel() {
        host.view.layoutSubtreeIfNeeded()
        panel.contentSize = host.view.fittingSize
    }
}
