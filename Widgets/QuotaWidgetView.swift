import SwiftUI
import WidgetKit

struct QuotaWidgetView: View {
    let snapshot: WidgetSnapshot?
    let date: Date
    let medium: Bool

    private var accent: Color { Color(red: 0.15, green: 0.56, blue: 0.41) }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: "gauge.with.dots.needle.50percent")
                    .foregroundStyle(accent)
                    .widgetAccentable()
                    .accessibilityHidden(true)
                Text(snapshot?.title(at: date) ?? "Codex Ticker")
                    .fontWeight(.semibold)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if medium, let snapshot {
                    Spacer(minLength: 4)
                    timestamp(snapshot)
                }
            }
            .font(.system(size: 13))

            if let snapshot, date < snapshot.scheduledReset {
                let current = snapshot.isCurrent(at: date)
                HStack(spacing: 14) {
                    if let reading = snapshot.reading(at: date) {
                        meter(reading, current: current)
                    } else {
                        Text(current ? "Outside work hours" : "Refresh in Ticker")
                            .font(.callout.weight(.medium))
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    }
                    if medium {
                        Divider()
                        details(snapshot, current: current)
                    }
                }
                .privacySensitive()
                if medium {
                    Divider()
                    resetDate(snapshot).privacySensitive()
                } else {
                    timestamp(snapshot)
                }
            } else {
                Spacer(minLength: 0)
                Text(snapshot == nil ? "Open Codex Ticker to load usage." : "Open Codex Ticker for a new reading.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .monospacedDigit()
    }

    private func meter(_ reading: QuotaProgress, current: Bool) -> some View {
        let credit = reading.carryoverCredit
        return VStack(alignment: .leading, spacing: 5) {
            Text(percent(100 * (credit ?? max(0, reading.displayedAmount))))
                .font(.system(size: 36, weight: .bold, design: .rounded))
                .minimumScaleFactor(0.7)
                .lineLimit(1)
            GeometryReader { area in
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(current ? (credit == nil ? accent : Color.blue) : Color.secondary)
                    .frame(width: area.size.width * reading.barFraction)
                    .widgetAccentable()
                if current, let marker = reading.markerFraction {
                    Capsule()
                        .fill(.primary)
                        .frame(width: 2, height: 11)
                        .offset(x: (area.size.width - 2) * marker, y: -2.5)
                }
            }
            .frame(height: 6)
            .accessibilityHidden(true)
            if current, let planned = reading.displayedTarget {
                HStack(spacing: 6) {
                    Text("Planned by now")
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(percent(planned * 100))
                        .font(.system(size: 23, weight: .bold, design: .rounded))
                        .layoutPriority(1)
                }
            } else {
                Text(current ? "No work scheduled" : "Last reading")
            }
        }
        .font(.system(size: 12))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func details(_ snapshot: WidgetSnapshot, current: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if current {
                if snapshot.focus == .session {
                    metric(snapshot.weekly.showsRemaining ? "Weekly left" : "Weekly used",
                           percent(snapshot.weekly.displayedAmount * 100))
                } else if let session = snapshot.session {
                    if let credit = session.carryoverCredit {
                        metric("Session credit", percent(credit * 100), tint: .blue)
                    } else {
                        metric(session.showsRemaining ? "Session left" : "Session used",
                               percent(max(0, session.displayedAmount) * 100))
                    }
                } else if snapshot.allDay == true {
                    metric("Weekly target", percent(snapshot.budgetPercent ?? 100))
                } else {
                    Text("Outside work hours").foregroundStyle(.secondary)
                }
                if let session = snapshot.session, let credit = session.unusedCredit {
                    if session.showsRemaining {
                        metric("Session credit", percent(credit * 100), tint: .blue)
                    } else {
                        metric("Session left", percent((1 + credit) * 100))
                    }
                }
                if let projected = snapshot.projected {
                    metric("Est. weekly use", percent(projected), tint: projected >= (snapshot.budgetPercent ?? 100) ? .orange : .primary)
                } else {
                    Text("No forecast yet").foregroundStyle(.secondary)
                }
            } else {
                Text("Forecast unavailable")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.system(size: 12))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func metric(_ label: String, _ value: String, tint: Color = .primary) -> some View {
        HStack(spacing: 3) {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(value).fontWeight(.semibold).foregroundStyle(tint).layoutPriority(1)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .accessibilityElement(children: .combine)
    }

    private func timestamp(_ snapshot: WidgetSnapshot) -> some View {
        HStack(spacing: 3) {
            Text("Updated")
            if Calendar.current.isDate(snapshot.observedAt, inSameDayAs: date) {
                Text(snapshot.observedAt, style: .time)
            } else {
                Text(snapshot.observedAt, format: .dateTime.month(.abbreviated).day().hour().minute())
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .accessibilityElement(children: .combine)
    }

    private func resetDate(_ snapshot: WidgetSnapshot) -> some View {
        HStack(spacing: 4) {
            Image(systemName: snapshot.manualTarget == nil ? "clock" : "target").accessibilityHidden(true)
            Text(snapshot.manualTarget == nil ? "Scheduled reset" :
                 snapshot.deadline >= snapshot.scheduledReset ? "Saved target" : "Manual target")
            Text(snapshot.deadline, format: .dateTime.weekday(.abbreviated).hour().minute())
                .foregroundStyle(.secondary)
            if snapshot.deadline <= date {
                Text("Passed")
            }
        }
        .font(.system(size: 12))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .accessibilityElement(children: .combine)
    }

    private func percent(_ value: Double) -> String {
        (value / 100).formatted(.percent.precision(.fractionLength(0...1)))
    }
}
