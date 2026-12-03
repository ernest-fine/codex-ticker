using System.Text.Json;
using CodexTicker;

internal static class BankedResetChecks
{
    private static readonly DateTimeOffset Now = DateTimeOffset.FromUnixTimeSeconds(1_800_000_000);

    internal static void ReadsLiveSummary()
    {
        Require(Parse("""{"rateLimits":{}}""") is null, "Old CLI omits summary");
        Require(FromSummary("null") is null, "Null summary is unknown");
        Require(FromSummary("""{"availableCount":true}""") is null, "Boolean counts are not numeric");
        Require(FromSummary("""{"availableCount":-1}""") is null, "Negative counts are invalid");
        foreach (string details in new[] { "null", "[]", """[{"status":"available","expiresAt":null}]""" })
            Require(FromSummary($$"""{"availableCount":2,"credits":{{details}} }""")
                is { AvailableCount: 2, EarliestExpiry: null }, "Count without expiry");

        Require(FromSummary("""{"availableCount":0,"credits":[{"status":"available","expiresAt":1800000010}]}""")
            is { AvailableCount: 0, EarliestExpiry: null }, "Confirmed zero is not unknown");

        var banked = FromSummary("""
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
            """);
        Require(banked?.AvailableCount == 20, "Use the count rather than the capped details list");
        Require(banked?.EarliestExpiry == Now.AddSeconds(30), "Earliest known future, available expiry");
        Require(banked?.IsCurrent(Now) == true, "Recent reading is current");
        Require(banked?.IsCurrent(Now.AddSeconds(30)) == false, "Hide when a known expiry passes");

        var countOnly = new BankedResets(3, null, Now);
        Require(!countOnly.IsCurrent(Now.AddSeconds(181)), "Hide stale counts");
        Require(!countOnly.IsCurrent(Now.AddSeconds(-1)), "Hide counts after a backwards clock change");

        var quota = new QuotaSample(Now, Now.AddDays(1), 10080, 20);
        var telemetry = new Telemetry(quota, null, [quota], null, [], "Codex account", null, banked);
        Require(Planner.Calculate(telemetry, [quota], new Preferences(), Now).BankedResets == banked,
            "The live summary reaches weekly dashboard data");
        Require(Planner.Calculate(telemetry with { BankedResets = null }, [quota], new Preferences(), Now).BankedResets is null,
            "The weekly dashboard does not fill missing reset credits from quota history");
    }

    private static BankedResets? FromSummary(string summary) =>
        Parse("""{"rateLimits":{}, "rateLimitResetCredits":""" + summary + "}");

    private static BankedResets? Parse(string json)
    {
        using var document = JsonDocument.Parse(json);
        return BankedResets.Read(document.RootElement, Now);
    }

    private static void Require(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }
}
