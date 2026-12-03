import Foundation
import Darwin

@main
struct BankedResetTests {
    static func main() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func summary(_ credits: String) throws -> BankedResets? {
            let json = #"{"rateLimits": {}, "rateLimitResetCredits": "# + credits + "}"
            let response = try JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]
            return BankedResets.read(response, at: now)
        }

        check(BankedResets.read(["rateLimits": [:]], at: now) == nil, "Old CLI omits summary")
        try check(summary("null") == nil, "Null summary is unknown")
        try check(summary(#"{"availableCount": true}"#) == nil, "Boolean counts are not numeric")
        try check(summary(#"{"availableCount": -1}"#) == nil, "Negative counts are invalid")
        for details in ["null", "[]", #"[{"status":"available","expiresAt":null}]"#] {
            let countOnly = try summary(#"{"availableCount": 2, "credits": "# + details + "}")
            check(countOnly?.availableCount == 2 && countOnly?.earliestExpiry == nil, "Count without expiry")
        }
        let zero = try summary(#"{"availableCount": 0, "credits": [{"status":"available","expiresAt":1800000010}]}"#)
        check(zero?.availableCount == 0 && zero?.earliestExpiry == nil, "Confirmed zero is not unknown")

        let banked = try summary("""
            {"availableCount": 20, "credits": [
              {"status":"available","expiresAt":1800000090},
              {"status":"redeemed","expiresAt":1800000001},
              {"status":"redeeming","expiresAt":1800000002},
              {"status":"available","expiresAt":1799999999},
              {"status":"available","expiresAt":"1800000003"},
              {"status":"available","expiresAt":253402300800},
              null,
              {"status":"available","expiresAt":1800000030}
            ]}
            """)
        check(banked?.availableCount == 20, "Use the count rather than the capped details list")
        check(banked?.earliestExpiry == now.addingTimeInterval(30), "Earliest known future, available expiry")
        check(banked?.isCurrent(at: now) == true, "Recent reading is current")
        check(banked?.isCurrent(at: now.addingTimeInterval(30)) == false, "Hide when a known expiry passes")
        check(zero?.isCurrent(at: now.addingTimeInterval(181)) == false, "Hide stale counts")
        check(zero?.isCurrent(at: now.addingTimeInterval(-1)) == false, "Hide counts after a backwards clock change")

        // Query the same stdio entry point the app uses, against an isolated fake CLI.
        let telemetry = readTelemetry(now: Date())
        check(telemetry.quota != nil, "Fixture supplied live weekly quota")
        let expected = ProcessInfo.processInfo.environment["TICKER_EXPECT_BANKED"]
        let count = expected.flatMap { Int64($0) }
        check(telemetry.bankedResets?.availableCount == count, "Live result reaches telemetry without a disk fallback")
        let expiry = (count ?? 0) > 0 ? telemetry.quota?.resetsAt : nil
        check(telemetry.bankedResets?.earliestExpiry == expiry, "Live earliest expiry arrives separately from the quota")
        print("Banked reset parser and live-reader checks passed")
    }

    private static func check(_ result: Bool, _ message: String) {
        guard result else {
            print("FAIL: \(message)")
            exit(1)
        }
    }
}
