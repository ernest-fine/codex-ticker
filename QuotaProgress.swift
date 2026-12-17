import Foundation

enum HeroFocus: String, Codable, Sendable {
    case session, weekly
}

struct QuotaProgress: Codable, Equatable, Sendable {
    enum Level {
        case unknown, withinTarget, slightlyOverTarget, overTarget
    }

    static let zeroDisplayThreshold = 0.05

    let used: Double
    let target: Double?
    let showsRemaining: Bool
    private let allowsNegativeUsed: Bool

    init(used: Double, target: Double?, showsRemaining: Bool, allowsNegativeUsed: Bool = false) {
        self.used = used
        self.target = target
        self.showsRemaining = showsRemaining
        self.allowsNegativeUsed = allowsNegativeUsed
    }

    var displayedAmount: Double { displayedFraction(forUsed: used) }
    var displayedTarget: Double? { target.map(displayedFraction(forUsed:)) }

    var unusedCredit: Double? {
        guard allowsNegativeUsed else { return nil }
        let credit = -used
        return credit.isFinite && 100 * credit > Self.zeroDisplayThreshold ? credit : nil
    }

    var carryoverCredit: Double? { showsRemaining ? nil : unusedCredit }

    var barFraction: Double {
        if let carryoverCredit { return carryoverCredit / (1 + carryoverCredit) }
        return min(1, max(0, displayedAmount))
    }

    var markerFraction: Double? {
        displayedTarget.map { target in
            let scheduledPosition = min(1, max(0, target))
            guard let carryoverCredit else { return scheduledPosition }
            // Credit extends the track before the scheduled quota.
            return (carryoverCredit + scheduledPosition) / (1 + carryoverCredit)
        }
    }

    var level: Level {
        guard let target else { return .unknown }
        if used <= target { return .withinTarget }
        if used <= target * 1.10 { return .slightlyOverTarget }
        return .overTarget
    }

    func displayedFraction(forUsed fraction: Double) -> Double {
        if showsRemaining { return max(0, 1 - fraction) }
        return allowsNegativeUsed ? fraction : max(0, fraction)
    }
}
