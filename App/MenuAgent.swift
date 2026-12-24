import AppKit
import SwiftUI
import Combine
import QuartzCore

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
        binding = monitor.$editing.combineLatest(monitor.$listingAgents).sink { [weak self] _ in
            // Both publishers fire before the value is committed. Size the settled page.
            Task { @MainActor in
                guard let self else { return }
                if self.monitor.editing && self.monitor.listingAgents {
                    self.monitor.listingAgents = false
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
        if options.mode == .activity { page = 0 }
        syncAppearance()
        render()
        if options.mode != .activity {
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
        let budget = options.mode == .activity || rows.isEmpty ? nil : rows[page % rows.count]
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        // Use the same instant for the menu item, tooltip and accessibility label.
        let now = Date()
        let target = CompactItem.image(badgeWidth: Beacon.width(options.face), mode: options.mode,
                                       work: work, budget: budget, showResetTime: options.showResetTime, now: now)
        if advance, let slide = CompactItem.Slide(from: button.image, to: target, reduceMotion: reduceMotion) {
            animate(slide, on: button)
        } else {
            button.image = target
        }
        badge.show(options.face, work.lamp, moving: !reduceMotion, sampled: work.sampled)
        let quota = budget?.shortText(resetTimesAt: options.showResetTime ? now : nil)
        let summary = [work.sources + " " + work.englishText, quota].compactMap { $0 }.joined(separator: "\n")
        button.toolTip = "Orbit · " + summary + "\n左键查看用量，右键调整显示"
        button.setAccessibilityLabel("Orbit \(summary)")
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
