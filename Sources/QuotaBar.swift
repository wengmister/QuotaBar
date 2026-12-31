import AppKit
import SwiftUI
import ServiceManagement

@main @MainActor
final class QuotaBar: NSObject, NSApplicationDelegate {
    private let dashboard = Dashboard()
    private let panel = NSPopover()
    private var item: NSStatusItem!
    private var lastLabels: [String] = []

    static func main() {
        let app = NSApplication.shared
        let delegate = QuotaBar()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        item.button?.setAccessibilityLabel("QuotaBar weekly quota")
        panel.behavior = .transient
        panel.animates = false
        panel.contentViewController = NSHostingController(rootView: QuotaPanel(model: dashboard))
        dashboard.onChange = { [weak self] in self?.updateButton() }
        dashboard.refresh()
        _ = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.updateButton() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(woke), name: NSWorkspace.didWakeNotification, object: nil)
    }

    @objc private func woke() {
        updateButton()
        dashboard.refreshIfDue()
    }

    @objc private func togglePanel() {
        guard let button = item.button else { return }
        if panel.isShown {
            panel.performClose(nil)
        } else {
            dashboard.login = SMAppService.mainApp.status
            dashboard.refreshIfDue()
            NSApp.activate(ignoringOtherApps: true)
            panel.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            panel.contentViewController?.view.window?.makeKey()
        }
    }

    private func updateButton() {
        let now = Date()
        let summary = dashboard.summary(at: now)
        item.button?.toolTip = summary
        item.button?.setAccessibilityValue(summary)
        let titles = Provider.allCases.map { (dashboard.meters[$0] ?? Meter()).title(at: now) }
        guard titles != lastLabels else { return }
        lastLabels = titles
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.black
        ]
        let icons = Provider.allCases.map { $0.mark(size: 16) }
        let labels = titles.map { NSAttributedString(string: $0, attributes: attributes) }
        let width = labels.reduce(10.0) { $0 + 19 + ceil($1.size().width) }
        let badge = NSImage(size: NSSize(width: width, height: 18), flipped: false) { _ in
            var x: CGFloat = 0
            for (icon, label) in zip(icons, labels) {
                icon.draw(at: NSPoint(x: x, y: 1), from: .zero, operation: .sourceOver, fraction: 1)
                label.draw(at: NSPoint(x: x + 19, y: round((18 - label.size().height) / 2)))
                x += 29 + ceil(label.size().width)
            }
            return true
        }
        badge.isTemplate = true
        item.button?.image = badge
    }
}
