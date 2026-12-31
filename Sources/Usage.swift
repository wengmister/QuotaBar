import Foundation

enum Provider: String, CaseIterable, Sendable {
    case codex = "Codex"
    case claude = "Claude"
}

enum UsageError: String, Error {
    case missing = "CLI not found"
    case unavailable = "Check your connection and CLI sign-in"
    case timeout = "Refresh timed out"
    case noWeek = "No weekly quota reported"
    case invalid = "Unexpected usage response"
    case expired = "Waiting for the new week’s quota"
    case account = "Check your Claude Code sign-in"
}

struct Reading: Equatable, Sendable {
    let remaining: Double
    let reset: Date
    let asOf: Date

    init(used: Double, reset: Date, asOf: Date) throws {
        guard (0...100).contains(used), reset.timeIntervalSince(asOf) <= 8 * 86400 else {
            throw UsageError.invalid
        }
        guard reset > asOf else { throw UsageError.expired }
        self.remaining = 100 - used
        self.reset = reset
        self.asOf = asOf
    }

    func percent(compact: Bool = false) -> String {
        let scale: Double = compact ? 1 : 10
        let display = (remaining * scale).rounded() / scale
        if display == 0 && remaining > 0 { return compact ? "<1%" : "<0.1%" }
        if display == 100 && remaining < 100 { return compact ? ">99%" : ">99.9%" }
        return display.formatted(.number.precision(.fractionLength(0...1))) + "%"
    }
}

func countdown(until end: Date, from now: Date) -> String {
    let minutes = Int(end.timeIntervalSince(now) / 60)
    if minutes >= 1440 { return "\(minutes / 1440)d \(minutes / 60 % 24)h" }
    if minutes >= 60 { return "\(minutes / 60)h \(minutes % 60)m" }
    return minutes > 0 ? "\(minutes)m" : "<1m"
}

func age(of date: Date, at now: Date) -> String {
    let minutes = Int(now.timeIntervalSince(date) / 60)
    if minutes >= 1440 { return "\(minutes / 1440)d ago" }
    if minutes >= 60 { return "\(minutes / 60)h ago" }
    return minutes > 0 ? "\(minutes)m ago" : "just now"
}

struct Meter {
    var reading: Reading?
    var failure: UsageError?

    func active(at now: Date) -> Reading? {
        guard let reading, reading.reset > now else { return nil }
        return reading
    }

    func isCurrent(at now: Date) -> Bool {
        guard let value = active(at: now) else { return false }
        return failure == nil && now.timeIntervalSince(value.asOf) < 600
    }

    func title(at now: Date) -> String {
        guard isCurrent(at: now), let reading else { return "–" }
        return reading.percent(compact: true)
    }

    mutating func update(_ result: Result<Reading, UsageError>, at now: Date) {
        switch result {
        case .success(let value):
            reading = value
            failure = nil
        case .failure(let problem):
            failure = problem
            // A changed account or a missing plan window supersedes an old quota.
            if problem == .account || problem == .noWeek || problem == .expired || active(at: now) == nil {
                reading = nil
            }
        }
    }
}

enum Quotas {
    private struct CodexResult: Decodable {
        struct Window: Decodable {
            let usedPercent: Double?
            let windowDurationMins: Int?
            let resetsAt: Double?
        }
        struct Bucket: Decodable {
            let limitId: String?
            let primary: Window?
            let secondary: Window?
        }
        let rateLimitsByLimitId: [String: Bucket]?
        let rateLimits: Bucket?
    }

    static func codex(_ data: Data, now: Date) throws -> Reading {
        let limits = try JSONDecoder().decode(CodexResult.self, from: data)
        let bucket = limits.rateLimitsByLimitId?["codex"] ?? limits.rateLimits
        guard let bucket, (bucket.limitId ?? "codex") == "codex",
              let week = [bucket.primary, bucket.secondary].compactMap({ $0 })
                .first(where: { $0.windowDurationMins == 7 * 24 * 60 })
        else { throw UsageError.noWeek }
        guard let used = week.usedPercent, let date = week.resetsAt else { throw UsageError.invalid }
        return try Reading(used: used, reset: Date(timeIntervalSince1970: date), asOf: now)
    }

    private struct ClaudeResult: Decodable {
        struct Limits: Decodable {
            struct Week: Decodable {
                let utilization: Double?
                let utilization_precise: Double?
                let resets_at: String?
                var used: Double? { utilization_precise ?? utilization }
            }
            let seven_day: Week?
        }
        let rate_limits_available: Bool?
        let rate_limits: Limits?
    }

    // get_usage can return a cached reading. Use its actual fetch time when it matches.
    private struct ClaudeState: Decodable {
        struct Account: Decodable { let accountUuid: String? }
        struct Cache: Decodable {
            let accountUuid: String?
            let fetchedAtMs: Double
            let utilization: ClaudeResult.Limits
        }
        let oauthAccount: Account?
        let cachedUsageUtilization: Cache?
    }

    static func claude(_ data: Data, now: Date, state: Data?) throws -> Reading {
        let result = try JSONDecoder().decode(ClaudeResult.self, from: data)
        guard result.rate_limits_available != false else { throw UsageError.unavailable }
        guard let week = result.rate_limits?.seven_day else { throw UsageError.noWeek }
        guard let used = week.used, let iso = week.resets_at,
              let reset = (try? Date(iso, strategy: .iso8601)) ??
                 (try? Date(iso, strategy: .iso8601.time(includingFractionalSeconds: true)))
        else { throw UsageError.invalid }
        guard reset > now else { throw UsageError.expired }
        var asOf = now
        if let state, let meta = try? JSONDecoder().decode(ClaudeState.self, from: state),
           let cache = meta.cachedUsageUtilization, let saved = cache.utilization.seven_day,
           saved.used == used, saved.resets_at == iso {
            guard let id = meta.oauthAccount?.accountUuid, id == cache.accountUuid else {
                throw UsageError.account
            }
            asOf = min(now, Date(timeIntervalSince1970: cache.fetchedAtMs / 1000))
        }
        return try Reading(used: used, reset: reset, asOf: asOf)
    }
}
