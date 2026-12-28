import AppKit
import SwiftUI

typealias ViewState<Value> = State<Value>

enum DashboardFormat {
    static func timeRange(start: Int, end: Int) -> String {
        "\(time(start))–\(time(end))"
    }

    static func time(_ minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    static func templateHours(_ template: SavedSessionTemplate) -> String {
        template.sessions.sorted { $0.startMinute < $1.startMinute }
            .map { timeRange(start: $0.startMinute, end: $0.endMinute) }
            .joined(separator: ", ")
    }
}

enum Graphite {
    static let surface = adaptive(0xeeefed, 0x151716)
    static let panel = adaptive(0xfafbf9, 0x1d201e)
    static let ink = adaptive(0x252826, 0xf3f4f1)
    static let muted = adaptive(0x5d645f, 0xbac2bd)
    static let line = adaptive(0xdce1dc, 0x3b443e)
    static let selection = adaptive(0xe6ebe6, 0x353e37)
    static let hero = adaptive(0xfdfefc, 0x222723)
    static let track = adaptive(0xe8ece8, 0x48554e)
    static let quotaCredit = adaptive(0x4e7ca9, 0xa3c9ed)
    static let quotaUsage = adaptive(0x468464, 0xa0d5af)
    static let onPace = adaptive(0x287653, 0x8ac99e)
    static let caution = adaptive(0x946217, 0xe2ba73)
    static let risk = adaptive(0xa93846, 0xefa5a9)
    static let sessionsAccent = adaptive(0x255889, 0xa3c9ed)
    static let resetTargetAccent = adaptive(0x6c418e, 0xd9b4f2)
    static let field = adaptive(0xf2f4f0, 0x292f2a)
    static let primary = adaptive(0x263b2d, 0xd7eadb)
    static let primaryInk = adaptive(0xffffff, 0x17241a)
    static let focus = adaptive(0x37774e, 0xa3c9a8)
    static let controlHeight: CGFloat = 34

    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
}

extension QuotaProgress {
    func fillColor(weeklyAction: PaceAction? = nil) -> Color {
        if weeklyAction == .checkUsage { return Graphite.muted }
        if weeklyAction == .keepPace { return Graphite.quotaUsage }
        if carryoverCredit != nil { return Graphite.quotaCredit }
        return switch level {
        case .unknown: Graphite.muted
        case .withinTarget: Graphite.quotaUsage
        case .slightlyOverTarget: Graphite.caution
        case .overTarget: Graphite.risk
        }
    }
}

enum GraphiteButtonRole: Equatable {
    case primary, secondary, quiet, danger
    case accented(Color)

    fileprivate var text: Color {
        switch self {
        case .accented(let color): color
        case .primary: Graphite.primaryInk
        case .danger: Graphite.risk
        case .secondary, .quiet: Graphite.ink
        }
    }

    fileprivate var border: Color {
        switch self {
        case .accented(let color): color.opacity(0.4)
        case .secondary: Graphite.line
        default: .clear
        }
    }

    fileprivate func fill(highlighted: Bool) -> Color {
        if case .accented(let color) = self {
            return color.opacity(highlighted ? 0.16 : 0.08)
        }
        if self == .primary {
            return Graphite.primary.opacity(highlighted ? 0.85 : 1)
        }
        if highlighted {
            return self == .danger ? Graphite.risk.opacity(0.08) : Graphite.selection
        }
        return self == .secondary ? Graphite.hero : .clear
    }
}

extension View {
    func graphiteButton(_ role: GraphiteButtonRole) -> some View {
        buttonStyle(GraphiteButtonStyle(role: role))
    }

    func graphiteField() -> some View {
        textFieldStyle(.plain)
            .modifier(GraphiteFieldChrome())
    }

    func graphiteFocusRing(_ focused: Bool, shape: RoundedRectangle) -> some View {
        overlay {
            if focused {
                shape.inset(by: -2).stroke(Graphite.focus, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
    }
}

private struct GraphiteButtonStyle: ButtonStyle {
    let role: GraphiteButtonRole

    func makeBody(configuration: Configuration) -> some View {
        Label(role: role, configuration: configuration)
    }

    private struct Label: View {
        let role: GraphiteButtonRole
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.isFocused) private var isFocused
        @ViewState private var isHovered = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 8)
            let highlighted = isEnabled && (isHovered || configuration.isPressed)
            configuration.label
                .font(.callout.weight(.semibold))
                .foregroundStyle(role.text)
                .padding(.horizontal, 10)
                .frame(minHeight: Graphite.controlHeight)
                .background(role.fill(highlighted: highlighted), in: shape)
                .overlay {
                    shape.strokeBorder(role.border)
                        .allowsHitTesting(false)
                }
                .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.48)
                .graphiteFocusRing(isFocused, shape: shape)
                .contentShape(.rect)
                .onHover { isHovered = $0 }
        }
    }
}

struct GraphiteSegments<Value: Hashable>: View {
    enum Style { case segments, tabs }
    private let style: Style
    private let label: String
    @Binding private var selection: Value
    private let options: [(String, Value)]
    @FocusState private var focusedOption: Value?
    @Environment(\.layoutDirection) private var layoutDirection

    init(_ label: String, selection: Binding<Value>, options: [(String, Value)], style: Style = .segments) {
        self.style = style
        self.label = label
        _selection = selection
        self.options = options
    }

    var body: some View {
        HStack(spacing: style == .tabs ? 0 : 4) {
            ForEach(options.indices, id: \.self) { index in
                let (title, value) = options[index]
                Button(title) { selection = value }
                    .buttonStyle(SegmentStyle(style: style, selected: selection == value, focused: focusedOption == value))
                    .focused($focusedOption, equals: value)
                    .accessibilityAddTraits(selection == value ? .isSelected : [])
            }
        }
        .padding(style == .tabs ? 0 : 3)
        .background(alignment: .bottom) {
            if style == .tabs {
                Graphite.line.frame(height: 1)
            } else {
                RoundedRectangle(cornerRadius: 9).fill(Graphite.field).strokeBorder(Graphite.line)
            }
        }
        .fixedSize(horizontal: style == .segments, vertical: false)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
        .onMoveCommand { direction in
            guard let focusedOption, let index = options.firstIndex(where: { $0.1 == focusedOption }) else { return }
            let forward: Bool
            switch direction {
            case .left: forward = layoutDirection == .rightToLeft
            case .right: forward = layoutDirection == .leftToRight
            default: return
            }
            let next = index + (forward ? 1 : -1)
            guard options.indices.contains(next) else { return }
            selection = options[next].1
            self.focusedOption = selection
        }
    }

    private struct SegmentStyle: ButtonStyle {
        let style: Style
        let selected: Bool
        let focused: Bool

        func makeBody(configuration: Configuration) -> some View {
            let shape = RoundedRectangle(cornerRadius: 6)
            if style == .tabs {
                configuration.label
                    .font(.body.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Graphite.ink : Graphite.muted)
                    .frame(maxWidth: .infinity, minHeight: Graphite.controlHeight)
                    .overlay(alignment: .bottom) {
                        if selected { Graphite.onPace.frame(height: 2) }
                    }
                    .graphiteFocusRing(focused, shape: shape)
                    .contentShape(.rect)
            } else {
                configuration.label
                    .font(.callout.weight(selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Graphite.primaryInk : Graphite.muted)
                    .padding(.horizontal, 9)
                    .frame(minHeight: 24)
                    .background(selected ? Graphite.primary : configuration.isPressed ? Graphite.selection : .clear, in: shape)
                    .graphiteFocusRing(focused, shape: shape)
                    .contentShape(.rect)
            }
        }
    }
}

private struct GraphiteFieldChrome: ViewModifier {
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7)
        content
            .focused($isFocused)
            .font(.callout)
            .padding(.horizontal, 8)
            .frame(minHeight: Graphite.controlHeight)
            .background(Graphite.field, in: shape)
            .overlay {
                shape.strokeBorder(Graphite.line)
                    .allowsHitTesting(false)
            }
            .graphiteFocusRing(isFocused, shape: shape)
    }
}

struct ValidationMessage: View {
    let message: String?
    var minimumLines = 1

    var body: some View {
        Text(message ?? " ")
            .font(.callout)
            .foregroundStyle(Graphite.risk)
            .lineLimit(minimumLines...)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityHidden(message == nil)
    }
}

extension PaceAction {
    var headingColor: Color {
        switch self {
        case .keepPace, .roomToSpeedUp: Graphite.onPace
        case .slowDown: Graphite.caution
        case .pause: Graphite.risk
        case .checkUsage, .awaitingReadings, .offHours: Graphite.muted
        }
    }
}

struct GraphiteTimeField: View {
    private let label: String
    @Binding private var minutes: Int

    init(_ label: String, minutes: Binding<Int>) {
        self.label = label
        _minutes = minutes
    }

    var body: some View {
        ClockEditor(label: label, minutes: $minutes)
            .fixedSize()
            .modifier(GraphiteFieldChrome())
    }
}

private struct ClockEditor: NSViewRepresentable {
    let label: String
    @Binding var minutes: Int
    @Environment(\.isEnabled) private var isEnabled

    // Use the Mac's time zone so NSDatePicker and accessibility agree on the displayed time.
    // The reference day keeps the Date representation separate from the saved wall-clock minutes.
    private static var clockCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    func makeNSView(context: Context) -> NSDatePicker {
        let picker = NSDatePicker()
        picker.datePickerStyle = .textField
        picker.datePickerElements = [.hourMinute]
        let calendar = Self.clockCalendar
        picker.calendar = calendar
        picker.timeZone = calendar.timeZone
        picker.isBezeled = false
        picker.isBordered = false
        picker.drawsBackground = false
        picker.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        picker.textColor = .labelColor
        picker.isContinuous = true
        picker.target = context.coordinator
        picker.action = #selector(Coordinator.updateMinutes(_:))
        picker.setAccessibilityLabel(label)
        picker.dateValue = Self.referenceDate(for: minutes, calendar: calendar)
        return picker
    }

    func updateNSView(_ picker: NSDatePicker, context: Context) {
        context.coordinator.minutes = $minutes
        picker.isEnabled = isEnabled
        let calendar = Self.clockCalendar
        let clockChanged = picker.timeZone != calendar.timeZone
        if clockChanged {
            picker.calendar = calendar
            picker.timeZone = calendar.timeZone
        }
        if clockChanged || Self.minutes(from: picker.dateValue, calendar: calendar) != minutes {
            picker.dateValue = Self.referenceDate(for: minutes, calendar: calendar)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSDatePicker, context: Context) -> CGSize? {
        let size = nsView.cell?.cellSize ?? nsView.fittingSize
        return CGSize(width: max(52, ceil(size.width)), height: max(18, ceil(size.height)))
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(minutes: $minutes)
    }

    private static func referenceDate(for minutes: Int, calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: 2001, month: 1, day: 15, hour: minutes / 60, minute: minutes % 60))!
    }

    private static func minutes(from date: Date, calendar: Calendar) -> Int {
        let time = calendar.dateComponents([.hour, .minute], from: date)
        return (time.hour ?? 0) * 60 + (time.minute ?? 0)
    }

    final class Coordinator: NSObject {
        var minutes: Binding<Int>

        init(minutes: Binding<Int>) {
            self.minutes = minutes
        }

        @objc func updateMinutes(_ picker: NSDatePicker) {
            minutes.wrappedValue = ClockEditor.minutes(from: picker.dateValue, calendar: picker.calendar ?? ClockEditor.clockCalendar)
        }
    }
}
