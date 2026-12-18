using System.Text.Json;

namespace CodexTicker;

internal sealed record BankedResets(long AvailableCount, DateTimeOffset? EarliestExpiry, DateTimeOffset ObservedAt)
{
    public static BankedResets? Read(JsonElement response, DateTimeOffset now)
    {
        if (response.ValueKind != JsonValueKind.Object
            || !response.TryGetProperty("rateLimitResetCredits", out var summary)
            || summary.ValueKind != JsonValueKind.Object
            || !summary.TryGetProperty("availableCount", out var value)
            || value.ValueKind != JsonValueKind.Number || !value.TryGetInt64(out long count) || count < 0)
            return null;

        // The returned detail rows can be capped. Only the summary supplies the count.
        DateTimeOffset? earliest = null;
        if (count > 0 && summary.TryGetProperty("credits", out var rows) && rows.ValueKind == JsonValueKind.Array)
        {
            foreach (var row in rows.EnumerateArray())
            {
                if (row.ValueKind != JsonValueKind.Object
                    || !row.TryGetProperty("status", out var status) || status.ValueKind != JsonValueKind.String
                    || status.GetString() != "available"
                    || !row.TryGetProperty("expiresAt", out var expiry) || expiry.ValueKind != JsonValueKind.Number
                    || !expiry.TryGetInt64(out long seconds) || seconds is <= 0 or > 253402300799)
                    continue;

                var expiresAt = DateTimeOffset.FromUnixTimeSeconds(seconds);
                if (expiresAt > now && (earliest is null || expiresAt < earliest.Value))
                    earliest = expiresAt;
            }
        }

        return new BankedResets(count, earliest, now);
    }

    public bool IsCurrent(DateTimeOffset now) =>
        now >= ObservedAt && now - ObservedAt <= TimeSpan.FromMinutes(3)
        && (EarliestExpiry is null || now < EarliestExpiry.Value);
}
