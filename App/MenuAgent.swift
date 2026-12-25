import AppKit
import SwiftUI
import Combine
import QuartzCore
import WidgetKit

@MainActor
final class MenuAgent: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let monitor = Console()
    private var item: NSStatusItem!
    private let panel = NSPopover()
    private let badge = BadgeView()
    private var host: NSHostingController<Panel>!
    private var settingsWindow: NSWindow?
    private var binding: AnyCancellable?
    private var carousel: Task<Void, Never>?
    private var sliding: Task<Void, Never>?
    private var displaySync: Task<Void, Never>?
    private var needsRefresh = false
    private var lastContent: CompactItem.Content?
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
        host = NSHostingController(rootView: Panel(monitor: monitor, openSettings: { [weak self] page in
            self?.showSettings(page)
        }))
        panel.contentViewController = host
        let rowCount = monitor.$data.map { $0.rows().count }.removeDuplicates()
        binding = monitor.$listingAgents.combineLatest(monitor.$options, rowCount)
            .sink { [weak self] _ in
                // Re-measure after the published change reaches SwiftUI.
                Task { @MainActor in
                    guard let self, self.panel.isShown else { return }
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
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(menuBarsChanged(_:)),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil
        )
        for name in [NSWindow.didChangeScreenNotification, NSWindow.didChangeOcclusionStateNotification,
                     NSWindow.didResizeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(menuBarsChanged(_:)),
                                                   name: name, object: nil)
        }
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
        NotificationCenter.default.removeObserver(self)
        monitor.stop()
        carousel?.cancel()
        sliding?.cancel()
        displaySync?.cancel()
        badge.stopSnapshots()
        if let item { NSStatusBar.system.removeStatusItem(item) }
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        cancelSlide()
        render()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings(monitor.settingsPage)
        return true
    }

    private func showSettings(_ page: SettingsPage) {
        if panel.isShown { panel.performClose(nil) }
        monitor.settingsPage = page
        if settingsWindow == nil {
            let window = SettingsWindow(rootView: OrbitSettings(monitor: monitor))
            window.delegate = self
            window.center()
            window.setFrameAutosaveName("OrbitSettings")
            settingsWindow = window
            syncAppearance()
        }
        NSApp.activate()
        if settingsWindow?.isMiniaturized == true { settingsWindow?.deminiaturize(nil) }
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        // Drop the hosting tree, including the unsaved credential fields.
        if notification.object as? NSWindow === settingsWindow { settingsWindow = nil }
    }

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
        settingsWindow?.appearance = appearance
        panel.appearance = appearance
        host.view.appearance = appearance
        host.view.window?.appearance = appearance
    }

    @objc private func motionSettingChanged(_ notification: Notification) {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { cancelSlide() }
        render()
    }

    @objc private func menuBarsChanged(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window.level != .statusBar { return }
        // AppKit updates several copies in a single pass when changing Spaces.
        guard displaySync == nil else { return }
        displaySync = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            badge.syncDisplays()
            displaySync = nil
        }
    }

    private func cancelSlide() {
        sliding?.cancel()
        sliding = nil
        lastContent = nil
        needsRefresh = false
    }

    private func animate(_ slide: CompactItem.Slide, mirrored: Bool) {
        sliding = Task { [weak self] in
            let start = CACurrentMediaTime()
            while true {
                do { try await Task.sleep(for: .milliseconds(mirrored ? 33 : 16)) } catch { return }
                guard !Task.isCancelled else { return }
                let t = (CACurrentMediaTime() - start) / 0.28
                if t >= 1 { break }
                self?.badge.setMenuTemplate(slide.frame(at: t * t * (3 - 2 * t)))
            }
            guard let self else { return }
            badge.setMenuTemplate(slide.destination)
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
        let mirrored = NSScreen.screens.count > 1
        let snapshots = options.showBadge && mirrored
        badge.isHidden = !options.showBadge
        badge.show(options.face, work.lamp, moving: options.showBadge && !reduceMotion,
                   sampled: work.sampled, snapshots: snapshots, lowPower: options.lowPower)
        let content = CompactItem.Content(options: options, work: work, budget: budget, now: now)
        if content != lastContent {
            lastContent = content
            let target = CompactItem.image(content)
            if advance, let slide = CompactItem.Slide(from: badge.menuTemplate, to: target,
                                                      reduceMotion: reduceMotion || options.lowPower, options: options) {
                animate(slide, mirrored: mirrored)
            } else {
                badge.setMenuTemplate(target)
            }
        }
        // VoiceOver can still identify the agent, state and provider without a hover tooltip.
        var spoken = options
        spoken.showStatus = true
        spoken.showLogo = true
        let summary = spoken.menuCaption(work: work, budget: budget, now: now)
        button.setAccessibilityLabel("Orbit \(work.sources) \(summary)")
    }

    @objc private func showPanel(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp ||
            NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            showSettings(monitor.settingsPage)
        } else if panel.isShown {
            panel.performClose(nil)
        } else {
            present(sender)
        }
    }

    private func present(_ button: NSStatusBarButton) {
        monitor.listingAgents = false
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
