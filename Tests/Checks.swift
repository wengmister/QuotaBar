import Foundation

@main struct Checks {
    static func main() throws {
        func expectError(_ expected: UsageError, _ block: () throws -> Void) throws {
            do {
                try block()
                fatalError("Expected \(expected)")
            } catch let error as UsageError { precondition(error == expected, "\(error), expected \(expected)") }
        }
        let now = try Date("2024-02-26T22:00:00Z", strategy: .iso8601)
        let reset = try Date("2024-03-03T22:00:00Z", strategy: .iso8601)
        let weekly = #"{"windowDurationMins":10080,"usedPercent":33,"resetsAt":1709503200}"#
        let session = #"{"windowDurationMins":300,"usedPercent":100,"resetsAt":1708988400}"#
        func codex(_ string: String) throws -> Reading {
            try Quotas.codex(Data(string.utf8), now: now)
        }
        let first = try codex(#"{"rateLimits":{"primary":\#(weekly),"secondary":null}}"#)
        let second = try codex(#"{"rateLimitsByLimitId":{"codex":{"primary":\#(session),"secondary":\#(weekly)}},"rateLimits":{"primary":\#(session)}}"#)
        precondition(first == second && first.remaining == 67 && first.reset == reset)
        try expectError(.noWeek) {
            _ = try codex(#"{"rateLimits":{"primary":\#(session)},"rateLimitsByLimitId":{"other":{"primary":\#(weekly)}}}"#)
        }
        try expectError(.noWeek) {
            _ = try codex(#"{"rateLimits":{"limitId":"other","primary":\#(weekly)}}"#)
        }
        try expectError(.invalid) {
            _ = try codex(#"{"rateLimits":{"primary":{"windowDurationMins":10080,"usedPercent":10}}}"#)
        }

        let day7 = #"{"utilization":26,"utilization_precise":25.6,"resets_at":"2024-03-03T22:00:00+00:00"}"#
        let limits = #"{"five_hour":{"utilization":100},"seven_day":\#(day7),"seven_day_opus":{"utilization":92}}"#
        func claude(_ fields: String, _ state: String? = nil) throws -> Reading {
            try Quotas.claude(Data(#"{"rate_limits":\#(fields)}"#.utf8), now: now,
                              state: state.map { Data($0.utf8) })
        }
        let cache = #"{"oauthAccount":{"accountUuid":"user"},"cachedUsageUtilization":{"accountUuid":"user","fetchedAtMs":\#(now.addingTimeInterval(-650).timeIntervalSince1970*1000),"utilization":\#(limits)}}"#
        let read = try claude(limits)
        precondition(abs(read.remaining - 74.4) < 0.001 && read.reset == reset)
        precondition(read.percent(compact: true) == "74%")
        let integer = try claude(#"{"seven_day":{"utilization":100,"resets_at":"2024-03-03T14:00:00.000-08:00"}}"#)
        precondition(integer.remaining == 0 && integer.reset == reset && integer.percent() == "0%")
        try expectError(.noWeek) { _ = try claude(#"{"five_hour":{},"seven_day":null}"#) }
        try expectError(.invalid) { _ = try claude(#"{"seven_day":{"utilization":0,"resets_at":"invalid"}}"#) }
        try expectError(.expired) { _ = try claude(#"{"seven_day":{"utilization":100,"resets_at":"2024-02-26T21:59:59Z"}}"#) }
        try expectError(.account) {
            _ = try claude(limits, cache.replacingOccurrences(of: #""oauthAccount":{"accountUuid":"user"}"#,
                                                            with: #""oauthAccount":{"accountUuid":"other"}"#))
        }
        let cached = try claude(limits, cache)
        precondition(!Meter(reading: cached).isCurrent(at: now))
        precondition(now.timeIntervalSince(cached.asOf) == 650)
        for bad in [-1.0, 101, .nan, .infinity] {
            try expectError(.invalid) { _ = try Reading(used: bad, reset: reset, asOf: now) }
        }

        var meter = Meter(reading: first)
        precondition(meter.title(at: now) == "67%")
        meter.update(.failure(.timeout), at: now)
        precondition(meter.title(at: now) == "–" && meter.active(at: now) == first)
        meter.update(.success(read), at: now)
        precondition(meter.title(at: now) == "74%")
        precondition(meter.active(at: reset) == nil && meter.title(at: reset) == "–")
        meter.update(.failure(.unavailable), at: reset)
        precondition(meter.reading == nil)
        meter.update(.success(read), at: now)
        meter.update(.failure(.noWeek), at: now)
        precondition(meter.reading == nil)
        for (interval, expected): (Double, String) in [
            (1, "<1m"), (60, "1m"), (3599, "59m"), (3600, "1h 0m"),
            (86399, "23h 59m"), (86400, "1d 0h"), (6 * 86400 + 7200, "6d 2h")
        ] {
            precondition(countdown(until: now.addingTimeInterval(interval), from: now) == expected)
        }
        let low = try Reading(used: 99.9, reset: reset, asOf: now)
        precondition(low.percent(compact: true) == "<1%" && !low.percent().hasPrefix("<"))

        // Real pipes with deterministic fake servers. Check handshake, partial lines, EOF, and timeout.
        let fake = #"""
        read -r init
        echo '{"id":1,"result":{}}'
        read -r ready
        read -r request
        case "$request" in *account/rateLimits/read*) ;; *) exit 1;; esac
        echo '{"method":"unrelated"}'
        printf '{"id":2,'
        sleep 0.05
        echo '"result":{"rateLimits":{"primary":\#(weekly)}}}'
        """#
        let shell = URL(fileURLWithPath: "/bin/sh")
        let result = try Clients.request(shell, arguments: ["-c", fake], provider: .codex)
        let fromPipe = try Quotas.codex(result, now: now)
        precondition(fromPipe == first)
        let fakeClaude = #"""
        read -r init
        read -r request
        case "$request" in *get_usage*) ;; *) exit 1;; esac
        echo '{"type":"control_response","response":{"request_id":"init","response":{}}}'
        echo '{"type":"control_response","response":{"request_id":"quota","subtype":"success","response":{"rate_limits":\#(limits)}}}'
        """#
        let reply = try Clients.request(shell, arguments: ["-c", fakeClaude], provider: .claude)
        let fromClaude = try Quotas.claude(reply, now: now, state: nil)
        precondition(fromClaude == read)
        try expectError(.unavailable) {
            _ = try Clients.request(shell, arguments: ["-c", "exit 1"], provider: .codex)
        }
        try expectError(.timeout) {
            _ = try Clients.request(URL(fileURLWithPath: "/bin/sleep"), arguments: ["20"], provider: .codex, timeout: 0.2)
        }
        print("Quota windows, dates, cache, stale state, both CLI protocols, EOF and timeout passed")
    }
}
