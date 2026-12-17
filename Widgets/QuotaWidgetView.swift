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
                Text("Weekly usage").fontWeight(.semibold)
                if medium, let snapshot {
                    Spacer(minLength: 4)
                    timestamp(snapshot)
                }
            }
            .font(.system(size: 13))

            if let snapshot, date < snapshot.scheduledReset {
                let current = snapshot.isCurrent(at: date)
                HStack(spacing: 14) {
                    weekly(snapshot, current: current)
                    if medium {
                        Divider()
                        details(snapshot, current: current)
                    }
                }
                .privacySensitive()
                if medium {
                    Divider()
                    countdown(snapshot).privacySensitive()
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

    private func weekly(_ snapshot: WidgetSnapshot, current: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(percent(snapshot.weeklyUsed))
                .font(.system(size: 36, weight: .bold, design: .rounded))
                .minimumScaleFactor(0.7)
                .lineLimit(1)
            GeometryReader { area in
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(current ? accent : Color.secondary)
                    .frame(width: area.size.width * min(1, max(0, snapshot.weeklyUsed / 100)))
                    .widgetAccentable()
                if current, let planned = snapshot.planned {
                    Capsule()
                        .fill(.primary)
                        .frame(width: 2, height: 11)
                        .offset(x: (area.size.width - 2) * min(1, max(0, planned / 100)), y: -2.5)
                }
            }
            .frame(height: 6)
            .accessibilityHidden(true)
            if current, let planned = snapshot.planned {
                Text("Planned by now \(percent(planned))")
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
                if let session = snapshot.session {
                    metric("Session left", percent(session.remaining))
                    metric("Incl. carryover", percent(session.credit), tint: session.credit > 0 ? .blue : .primary)
                } else {
                    Text("Outside work hours").foregroundStyle(.secondary)
                }
                if let projected = snapshot.projected {
                    metric("Weekly forecast", percent(projected), tint: projected >= 100 ? .orange : .primary)
                } else {
                    Text("No forecast yet").foregroundStyle(.secondary)
                }
            } else {
                Text("Open Ticker to refresh your session and forecast.")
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

    private func countdown(_ snapshot: WidgetSnapshot) -> some View {
        HStack(spacing: 4) {
            Image(systemName: snapshot.manualTarget == nil ? "clock" : "target").accessibilityHidden(true)
            Text(snapshot.manualTarget == nil ? "Scheduled reset" :
                 snapshot.deadline >= snapshot.scheduledReset ? "Saved target" : "Manual target")
            Text(snapshot.deadline, format: .dateTime.weekday(.abbreviated).hour().minute())
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if snapshot.deadline > date {
                Text(timerInterval: date...snapshot.deadline, countsDown: true)
                    .multilineTextAlignment(.trailing)
                    .fontWeight(.semibold)
                    .frame(width: 78)
            } else {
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
