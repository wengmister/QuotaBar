import AppKit
import ServiceManagement
import SwiftUI

@MainActor
final class Dashboard: ObservableObject {
    @Published var meters: [Provider: Meter] = [:]
    @Published var loading: Set<Provider> = []
    @Published var login = SMAppService.mainApp.status
    @Published var loginError = false
    var onChange: () -> Void = {}
    private var timer: Timer?
    private var nextPoll = Date.distantPast

    func refreshIfDue() {
        if Date() >= nextPoll { refresh() }
    }

    func refresh() {
        guard loading.isEmpty else { return }
        timer?.invalidate()
        nextPoll = Date().addingTimeInterval(300)
        loading = Set(Provider.allCases)
        onChange()
        for provider in Provider.allCases {
            Task { [self] in
                let result = await Task.detached(priority: .utility) { Clients.read(provider) }.value
                let now = Date()
                meters[provider, default: Meter()].update(result, at: now)
                loading.remove(provider)
                onChange()
                if loading.isEmpty {
                    // Refresh just after a known reset, even between five-minute checks.
                    for meter in meters.values {
                        if let date = meter.reading?.reset {
                            nextPoll = min(nextPoll, max(now.addingTimeInterval(2), date.addingTimeInterval(1)))
                        }
                    }
                    let next = Timer(fire: nextPoll, interval: 0, repeats: false) { [weak self] _ in
                        Task { @MainActor in self?.refresh() }
                    }
                    RunLoop.main.add(next, forMode: .common)
                    timer = next
                }
            }
        }
    }

    func toggleLogin(_ enable: Bool) {
        do {
            if enable { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            loginError = false
        } catch {
            loginError = true
        }
        login = SMAppService.mainApp.status
    }

    func summary(at now: Date) -> String {
        Provider.allCases.map { provider in
            let meter = meters[provider] ?? Meter()
            guard meter.isCurrent(at: now), let value = meter.reading else {
                return provider.rawValue + (loading.contains(provider) ? " · Refreshing" : " · Update needed")
            }
            return "\(provider.rawValue)  \(value.percent()) left · Resets in \(countdown(until: value.reset, from: now))"
        }.joined(separator: "\n")
    }
}

extension Provider {
    var accent: Color {
        switch self {
        case .codex: Color(red: 0.04, green: 0.65, blue: 0.56)
        case .claude: Color(red: 0.90, green: 0.44, blue: 0.27)
        }
    }

    @MainActor func mark(size: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            NSColor.black.setStroke()
            let path = NSBezierPath()
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x * size, y: y * size) }
            switch self {
            case .codex:
                path.lineWidth = 0.12 * size
                path.appendRoundedRect(rect.insetBy(dx: size * 0.07, dy: size * 0.115),
                                       xRadius: 0.2 * size, yRadius: 0.2 * size)
                path.move(to: point(0.27, 0.65))
                path.line(to: point(0.41, 0.51))
                path.line(to: point(0.27, 0.37))
                path.move(to: point(0.55, 0.37))
                path.line(to: point(0.71, 0.37))
            case .claude:
                path.lineWidth = size * 0.105
                for i in 0..<12 {
                    let angle = CGFloat(i) * .pi / 6 + 0.12
                    let radius: CGFloat = i.isMultiple(of: 2) ? 0.44 : 0.37
                    path.move(to: point(0.5, 0.5))
                    path.line(to: point(0.5 + radius * cos(angle), 0.5 + radius * sin(angle)))
                }
            }
            path.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }
}

struct QuotaPanel: View {
    @ObservedObject var model: Dashboard

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            let now = context.date
            VStack(spacing: 0) {
                HStack(spacing: 9) {
                    Text("Weekly quota").font(.system(size: 16, weight: .semibold))
                    Spacer()
                    Group {
                        if !model.loading.isEmpty {
                            Text("Refreshing…")
                        } else if model.meters.values.allSatisfy({ $0.isCurrent(at: now) }),
                                  let date = model.meters.values.compactMap(\.reading?.asOf).min() {
                            Text("Updated " + age(of: date, at: now))
                        } else {
                            Text("Update needed")
                        }
                    }
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    Button(action: model.refresh) {
                        Image(systemName: "arrow.clockwise").font(.system(size: 13, weight: .medium))
                            .frame(width: 22, height: 22).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).disabled(!model.loading.isEmpty)
                    .help("Refresh both quotas (⌘R)").accessibilityLabel("Refresh both quotas")
                    .keyboardShortcut("r")
                }.padding(.bottom, 3)
                ForEach(Provider.allCases, id: \.self) { provider in
                    ProviderRow(provider: provider, meter: model.meters[provider] ?? Meter(),
                                refreshing: model.loading.contains(provider), now: now)
                        .padding(.vertical, 16)
                    Divider()
                }
                HStack {
                    Toggle("Launch at login", isOn: Binding(
                        get: { model.login == .enabled }, set: model.toggleLogin))
                        .toggleStyle(.switch).controlSize(.mini).fixedSize()
                    Spacer()
                    Button("Quit QuotaBar") { NSApplication.shared.terminate(nil) }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .keyboardShortcut("q")
                }
                .font(.system(size: 12)).padding(.top, 13)
                if model.login == .requiresApproval || model.loginError {
                    Button("Review in System Settings → Login Items") {
                        SMAppService.openSystemSettingsLoginItems()
                    }.buttonStyle(.link).font(.caption).padding(.top, 8)
                }
            }
            .padding(.horizontal, 18).padding(.top, 15).padding(.bottom, 16)
            .frame(width: 330)
        }
    }
}

private struct ProviderRow: View {
    let provider: Provider
    let meter: Meter
    let refreshing: Bool
    let now: Date

    var body: some View {
        let value = meter.active(at: now)
        let stale = !meter.isCurrent(at: now)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Image(nsImage: provider.mark(size: 19)).foregroundStyle(provider.accent)
                Text(provider.rawValue).font(.system(size: 14, weight: .semibold))
                if stale, let value {
                    Text("Last read " + age(of: value.asOf, at: now))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        .help(meter.failure?.rawValue ?? "Waiting for a newer reading")
                }
                Spacer()
                if let value {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(value.percent()).font(.system(size: 18, weight: .semibold, design: .rounded))
                        Text("left").font(.system(size: 12)).foregroundStyle(.secondary)
                    }.foregroundStyle(stale ? .secondary : .primary)
                } else {
                    Text("–").font(.system(size: 18)).foregroundStyle(.secondary)
                }
            }
            GeometryReader { proxy in
                Capsule().fill(.primary.opacity(0.09))
                    .overlay(alignment: .leading) {
                        if let value {
                            Capsule().fill(stale ? Color.secondary : provider.accent)
                                .frame(width: proxy.size.width * value.remaining / 100)
                        }
                    }
            }
            .frame(height: 7)
            HStack(spacing: 4) {
                if let value {
                    Text("Resets in " + countdown(until: value.reset, from: now))
                    Spacer()
                    Text(value.reset, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
                        .foregroundStyle(.secondary)
                } else {
                    Text(refreshing ? "Checking weekly quota…" : (meter.failure ?? .expired).rawValue)
                        .foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 11.5)).lineLimit(1).minimumScaleFactor(0.85)
        }
        .accessibilityElement(children: .combine)
    }
}
