import SwiftUI

@MainActor
final class ScheduleDraft: ObservableObject {
    enum Tab: String {
        case schedule, budget

        init?(storedValue: String) {
            switch storedValue {
            case "workdays", "sessions": self = .schedule
            default: self.init(rawValue: storedValue)
            }
        }
    }

    enum ApplyScope: Hashable {
        case editedDays, entireWeek
    }

    enum SessionList: Hashable {
        case day(Workday)
        case week
    }

    @Published var tab: Tab = .schedule
    @Published var allDay = false
    @Published var budgetPercent = 100
    @Published var workdays = Workday.standard
    @Published var daysOff: Set<DateComponents> = []
    @Published var day: Workday = .monday
    @Published private(set) var applyScope: ApplyScope = .entireWeek
    private var originalSchedule = WorkSchedule.standard
    @Published private var editedSchedule: WorkSchedule = .standard
    @Published private var sharedSessions: [SessionTemplate]?

    var sessionList: SessionList { applyScope == .entireWeek ? .week : .day(day) }
    var sessions: [SessionTemplate] { sessions(in: sessionList) }
    var canAddSession: Bool { nextTimeSlot != nil }

    // Opening the editor to change workdays or days off must preserve individual hours.
    var replacesWeek: Bool { applyScope == .entireWeek && sharedSessions != nil }

    var scheduleToSave: WorkSchedule {
        // Hidden edits (especially Entire week) must never replace the saved schedule.
        var result = originalSchedule
        if !allDay {
            result = replacesWeek ? WorkSchedule(sessions: sessions) : editedSchedule
            result.daysOff = daysOff
        }
        result.allDay = allDay
        result.budgetPercent = budgetPercent
        return result
    }

    func begin(_ schedule: WorkSchedule, workdays: Set<Workday>, lastTab: Tab? = nil) {
        tab = lastTab ?? (schedule.allDay ? .budget : .schedule)
        allDay = schedule.allDay
        budgetPercent = schedule.budgetPercent
        self.workdays = workdays
        daysOff = schedule.daysOff
        originalSchedule = schedule
        editedSchedule = schedule
        sharedSessions = nil
        applyScope = .entireWeek
        let weekday = Workday(rawValue: WorkClock.calendar.component(.weekday, from: .now))
        day = weekday.flatMap { workdays.contains($0) ? $0 : nil }
            ?? Workday.allCases.first(where: workdays.contains) ?? weekday ?? .monday
    }

    func selectScope(_ scope: ApplyScope) {
        guard applyScope != scope else { return }
        if scope == .entireWeek && sharedSessions == nil {
            sharedSessions = editedSchedule.sessions(on: day)
        }
        applyScope = scope
    }

    func sessions(in list: SessionList) -> [SessionTemplate] {
        switch list {
        case let .day(day): editedSchedule.sessions(on: day)
        case .week: sharedSessions ?? editedSchedule.sessions(on: day)
        }
    }

    func addSession() -> UUID? {
        guard let slot = nextTimeSlot else { return nil }
        let session = SessionTemplate(
            id: UUID(), name: "Session \(sessions.count + 1)", startMinute: slot.start, endMinute: slot.end
        )
        replaceSessions(sessions + [session], in: sessionList)
        return session.id
    }

    func removeSession(_ id: UUID, from list: SessionList) {
        replaceSessions(sessions(in: list).filter { $0.id != id }, in: list)
    }

    func applyTemplate(_ template: SavedSessionTemplate) {
        replaceSessions(template.sessions, in: sessionList)
    }

    func setSessionField<Value>(
        _ keyPath: WritableKeyPath<SessionTemplate, Value>, to value: Value, id: UUID, in list: SessionList
    ) {
        var values = sessions(in: list)
        guard let index = values.firstIndex(where: { $0.id == id }) else { return }
        values[index][keyPath: keyPath] = value
        replaceSessions(values, in: list)
    }

    private func replaceSessions(_ sessions: [SessionTemplate], in list: SessionList) {
        switch list {
        case let .day(day): editedSchedule.setSessions(sessions, on: day)
        case .week: sharedSessions = sessions
        }
    }

    private var nextTimeSlot: (start: Int, end: Int)? {
        let sessions = sessions.sorted { $0.startMinute < $1.startMinute }
        if sessions.isEmpty { return (9 * 60 + 30, 10 * 60 + 30) }

        let lastMinute = 24 * 60 - 1
        var next = 0
        var lastGap: Range<Int>?
        for session in sessions {
            if next < session.startMinute { lastGap = next..<session.startMinute }
            next = max(next, session.endMinute)
        }
        if next < lastMinute { return (next, min(next + 60, lastMinute)) }
        guard let lastGap else { return nil }
        return (lastGap.lowerBound, min(lastGap.lowerBound + 60, lastGap.upperBound))
    }
}

struct ScheduleEditor: View {
    @ObservedObject var scheduleDraft: ScheduleDraft
    @StateObject private var templateDraft = ScheduleDraft()
    @ViewState private var editing: String?
    @ViewState private var confirmingDelete = false
    @ViewState private var templateName = ""
    @Binding var sessionTemplates: [SavedSessionTemplate]
    let cancel: () -> Void
    let save: (WorkSchedule) -> Void
    @FocusState private var focusedName: UUID?
    @ViewState private var addedSession: UUID?

    private var draft: ScheduleDraft { editing == nil ? scheduleDraft : templateDraft }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if editing != nil {
                templateEditor
            } else {
                scheduleEditor
            }
        }
    }

    @ViewBuilder private var scheduleEditor: some View {
        HStack {
            Text("Edit schedule")
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Toggle("I work all day", isOn: $scheduleDraft.allDay)
                .toggleStyle(.switch)
                .tint(Graphite.onPace)
        }

        GraphiteSegments("Schedule settings", selection: $scheduleDraft.tab, options: [
            ("Schedule", .schedule), ("Budget", .budget)
        ], style: .tabs)
        .onChange(of: draft.tab) { focusedName = nil }

        let readOnly = draft.allDay && draft.tab == .schedule
        switch draft.tab {
        case .schedule:
            scrollingFields {
                VStack(alignment: .leading, spacing: 12) {
                    workdayFields
                    Divider()
                    sessionSettings
                    Divider()
                    DaysOffEditor(daysOff: $scheduleDraft.daysOff)
                }
                .disabled(readOnly)
                .opacity(readOnly ? 0.6 : 1)
            }
            .frame(height: 390)
        case .budget:
            VStack(alignment: .leading, spacing: 12) { budgetFields }
                .frame(maxWidth: .infinity, minHeight: 240, alignment: .topLeading)
        }

        let scheduleToSave = draft.scheduleToSave
        if !scheduleToSave.isValid {
            ValidationMessage(message: draft.tab == .schedule
                ? validationMessage(for: scheduleToSave)
                : "Open Schedule to fix missing names or overlapping hours.")
        }

        Divider()
        HStack(spacing: 8) {
            if readOnly {
                Text("Turn off “I work all day” to edit your schedule.")
                    .font(.callout)
                    .foregroundStyle(Graphite.muted)
            } else if !draft.allDay && draft.replacesWeek {
                Text(draft.sessions.isEmpty ? "Saving clears sessions for all days." : "Saving replaces sessions for all days.")
                    .font(.callout)
                    .foregroundStyle(Graphite.muted)
            }
            Spacer(minLength: 0)
            Button("Cancel", action: cancel)
                .graphiteButton(.quiet)
                .keyboardShortcut(.cancelAction)
            Button("Save", action: saveSchedule)
                .graphiteButton(.primary)
                .keyboardShortcut(.defaultAction)
                .disabled(!scheduleToSave.isValid)
        }
    }

    @ViewBuilder private var templateEditor: some View {
        Text("Edit template").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
        TextField("Template name", text: $templateName)
            .graphiteField()
            .onSubmit(submit)
        if duplicateName {
            ValidationMessage(message: "This template name is already in use.")
        } else if templateName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            ValidationMessage(message: "Enter a template name.")
        }
        VStack(alignment: .leading, spacing: 12) {
            scrollingFields { sessionRows }
            sessionActions
        }
        .frame(height: 240)
        if draft.sessions.isEmpty {
            ValidationMessage(message: "Add at least one session.")
        } else if !SavedSessionTemplate.canSave(draft.sessions) {
            ValidationMessage(message: sessionRules)
        }
        Divider()
        HStack(spacing: 8) {
            if let editing {
                Button("Delete template…") { confirmingDelete = true }
                    .graphiteButton(.danger)
                    .confirmationDialog("Delete “\(editing)”?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                        Button("Delete template", role: .destructive) {
                            guard let index = sessionTemplates.firstIndex(where: { $0.name == editing }) else { return }
                            sessionTemplates.remove(at: index)
                            self.editing = nil
                        }
                    } message: {
                        Text("Your schedule will stay the same.")
                    }
            }
            Spacer(minLength: 0)
            Button("Cancel") {
                editing = nil
            }
            .graphiteButton(.quiet)
            .keyboardShortcut(.cancelAction)
            Button("Save template", action: submit)
                .graphiteButton(.primary)
                .keyboardShortcut(.defaultAction)
                .disabled(duplicateName || editedTemplate == nil)
        }
    }

    private var duplicateName: Bool {
        SavedSessionTemplate.nameExists(templateName, in: sessionTemplates, excluding: editing)
    }

    private var editedTemplate: SavedSessionTemplate? {
        SavedSessionTemplate(name: templateName, sessions: templateDraft.sessions)
    }

    private func editTemplate(_ template: SavedSessionTemplate) {
        focusedName = nil
        templateDraft.applyTemplate(template)
        templateName = template.name
        editing = template.name
    }

    private func submit() {
        guard let editing else { return saveSchedule() }
        guard !duplicateName, let editedTemplate,
              let index = sessionTemplates.firstIndex(where: { $0.name == editing }) else { return }
        sessionTemplates[index] = editedTemplate
        self.editing = nil
    }

    @ViewBuilder
    private var workdayFields: some View {
        Text("Regular workdays").font(.headline)
        HStack(spacing: 4) {
            ForEach(Workday.allCases, id: \.self) { day in
                Toggle(String(day.title.prefix(3)), isOn: Binding(
                    get: { draft.workdays.contains(day) },
                    set: { enabled in
                        if enabled { draft.workdays.insert(day) }
                        else { draft.workdays.remove(day) }
                    }
                ))
                .toggleStyle(WorkdayCheckboxStyle())
                .accessibilityLabel(day.title)
            }
        }
    }

    @ViewBuilder
    private var budgetFields: some View {
        let end = draft.allDay ? "by reset" : "by the end of the last session"
        Text("Weekly usage target").font(.headline)
        Text("How much of your weekly quota do you plan to use \(end)?")
            .foregroundStyle(Graphite.muted)
            .fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 12) {
            Slider(value: Binding(
                get: { Double(draft.budgetPercent) },
                set: { draft.budgetPercent = Int($0.rounded()) }
            ), in: 1...100)
            .accessibilityLabel("Weekly usage target")
            .accessibilityValue("\(draft.budgetPercent)%")
            .tint(Graphite.onPace)
            Stepper("\(draft.budgetPercent)%", value: $scheduleDraft.budgetPercent, in: 1...100)
                .monospacedDigit()
                .accessibilityLabel("Weekly usage target")
                .accessibilityValue("\(draft.budgetPercent)%")
        }
        Text(draft.budgetPercent == 100
             ? "Your plan uses the full weekly quota."
             : "Your plan leaves \(100 - draft.budgetPercent)% in reserve.")
            .foregroundStyle(Graphite.muted)
    }

    @ViewBuilder
    private var sessionSettings: some View {
        scopeControls

        if draft.applyScope == .editedDays {
            dayBar
            if !draft.workdays.contains(draft.day) {
                Text("\(draft.day.title) is excluded from your quota plan.")
                    .font(.caption)
                    .foregroundStyle(Graphite.muted)
            }
        }

        sessionRows
        sessionActions
    }

    private func scrollingFields<Content: View>(@ViewBuilder _ content: @escaping () -> Content) -> some View {
        ScrollViewReader { scroll in
            ScrollView {
                content().padding(3)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: addedSession, initial: true) { _, added in
                guard let added else { return }
                scroll.scrollTo(added, anchor: .center)
                focusedName = added
                addedSession = nil
            }
        }
    }

    @ViewBuilder private var sessionRows: some View {
        if draft.sessions.isEmpty {
            Text("No sessions")
                .font(.callout)
                .foregroundStyle(Graphite.muted)
        } else {
            sessionFields(in: draft.sessionList)
                .id(draft.sessionList)
        }
    }

    private var sessionActions: some View {
        HStack(spacing: 8) {
            Button {
                addedSession = draft.addSession()
            } label: {
                Label("Add session", systemImage: "plus")
            }
            .graphiteButton(.quiet)
            .disabled(!draft.canAddSession)

            Spacer(minLength: 0)

            if editing == nil {
                SessionTemplateControls(templates: $sessionTemplates, sessions: draft.sessions, edit: editTemplate) {
                    focusedName = nil
                    draft.applyTemplate($0)
                }
            }
        }
    }

    private var scopeControls: some View {
        HStack(spacing: 10) {
            Text("Work sessions").font(.headline)
            Spacer()
            Text("Apply to")
                .font(.caption)
                .foregroundStyle(Graphite.muted)
                .accessibilityHidden(true)
            GraphiteSegments(
                "Apply to",
                selection: Binding(
                    get: { draft.applyScope },
                    set: { scope in
                        focusedName = nil
                        draft.selectScope(scope)
                    }
                ),
                options: [("Edited days", ScheduleDraft.ApplyScope.editedDays), ("Entire week", .entireWeek)]
            )
        }
    }

    private var dayBar: some View {
        HStack(spacing: 4) {
            ForEach(Workday.allCases, id: \.self) { day in
                let selected = draft.day == day
                let isWorkday = draft.workdays.contains(day)
                Button {
                    focusedName = nil
                    draft.day = day
                } label: {
                    Text(String(day.title.prefix(3)))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(ScheduleDayButtonStyle(selected: selected, isWorkday: isWorkday))
                .accessibilityLabel(isWorkday ? day.title : "\(day.title), excluded from your quota plan")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Graphite.field, in: RoundedRectangle(cornerRadius: 9))
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Graphite.line).allowsHitTesting(false) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Session weekday")
    }

    private func sessionFields(in list: ScheduleDraft.SessionList) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 7) {
            GridRow {
                Text("Session name")
                Text("Start")
                Text("End")
                Color.clear.frame(width: 24, height: 1)
                    .accessibilityHidden(true)
            }
            .font(.caption)
            .foregroundStyle(Graphite.muted)

            ForEach(draft.sessions(in: list)) { session in
                GridRow {
                    TextField("Session name", text: field(session, \.name, in: list))
                        .graphiteField()
                        .frame(minWidth: 65, maxWidth: .infinity)
                        .focused($focusedName, equals: session.id)
                        .onSubmit(submit)
                    GraphiteTimeField("Start time", minutes: field(session, \.startMinute, in: list))
                    GraphiteTimeField("End time", minutes: field(session, \.endMinute, in: list))
                    Button {
                        draft.removeSession(session.id, from: list)
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption)
                    }
                    .graphiteButton(.danger)
                    .accessibilityLabel(session.name.isEmpty ? "Remove session" : "Remove \(session.name)")
                }
                .id(session.id)
            }
        }
    }

    private func field<Value>(
        _ session: SessionTemplate, _ keyPath: WritableKeyPath<SessionTemplate, Value>, in list: ScheduleDraft.SessionList
    ) -> Binding<Value> {
        let draft = self.draft
        return Binding(
            get: {
                draft.sessions(in: list).first { $0.id == session.id }?[keyPath: keyPath] ?? session[keyPath: keyPath]
            },
            set: { draft.setSessionField(keyPath, to: $0, id: session.id, in: list) }
        )
    }

    private let sessionRules = "Give each session a name and valid hours that don’t overlap."

    private func validationMessage(for schedule: WorkSchedule) -> String {
        guard draft.applyScope == .editedDays, !schedule.invalidDays.isEmpty else { return sessionRules }
        let days = schedule.invalidDays.map(\.title).formatted(.list(type: .and))
        return "Check \(days). \(sessionRules)"
    }

    private func saveSchedule() {
        let schedule = draft.scheduleToSave
        guard schedule.isValid else { return }
        save(schedule)
    }
}

private struct DaysOffEditor: View {
    @Binding var daysOff: Set<DateComponents>
    @ViewState private var showingCalendar = false

    var body: some View {
        let calendar = WorkClock.calendar
        let today = calendar.startOfDay(for: .now)
        // Past dates still affect pacing within the current quota window.
        let upcoming = daysOff.compactMap { calendar.date(from: $0) }.filter { $0 >= today }.sorted()
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(upcoming.isEmpty ? "Days off" : "Days off (\(upcoming.count))")
                    .font(.headline)
                Text("Skip a date without changing your weekly schedule.")
                    .font(.caption)
                    .foregroundStyle(Graphite.muted)
            }
            Spacer()
            Button {
                showingCalendar = true
            } label: {
                Label("Add day off…", systemImage: "plus")
            }
            .graphiteButton(.secondary)
            .popover(isPresented: $showingCalendar, arrowEdge: .top) {
                DayOffPicker(daysOff: $daysOff, today: today, close: { showingCalendar = false })
            }
        }
        if !upcoming.isEmpty {
            VStack(spacing: 0) {
                ForEach(upcoming, id: \.self) { date in
                    let label = date.formatted(.dateTime.weekday(.wide).day().month().year())
                    HStack {
                        Label(label, systemImage: "calendar")
                            .font(.callout.weight(.medium))
                        Spacer()
                        Button {
                            daysOff.remove(WorkClock.localDay(date))
                        } label: {
                            Image(systemName: "trash").font(.caption)
                        }
                        .graphiteButton(.danger)
                        .accessibilityLabel("Remove day off on \(label)")
                    }
                    .padding(.leading, 4)
                }
            }
        }
    }
}

private extension View {
    func schedulePopover() -> some View {
        padding(14)
            .frame(width: 285)
            .background(Graphite.panel)
            .foregroundStyle(Graphite.ink)
    }
}

struct ScheduleMonth {
    let start: Date
    let weekdays: [String]
    let cells: [Date?]

    init(containing date: Date, calendar: Calendar) {
        let first = calendar.dateInterval(of: .month, for: date)!.start
        start = first
        let symbols = calendar.shortStandaloneWeekdaySymbols
        weekdays = (0..<7).map { symbols[(calendar.firstWeekday - 1 + $0) % 7] }
        let offset = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
        let count = calendar.range(of: .day, in: .month, for: first)!.count
        cells = (0..<42).map { index in
            let delta = index - offset
            guard (0..<count).contains(delta) else { return nil }
            return calendar.date(byAdding: .day, value: delta, to: first)
        }
    }
}

private struct DayOffPicker: View {
    @Binding var daysOff: Set<DateComponents>
    let today: Date
    let close: () -> Void
    @ViewState private var visibleDate: Date?
    @ViewState private var selection: Date?
    @FocusState private var focusedDay: Date?
    @Environment(\.layoutDirection) private var direction

    private var calendar: Calendar {
        var calendar = WorkClock.calendar
        calendar.locale = .autoupdatingCurrent
        calendar.firstWeekday = Calendar.autoupdatingCurrent.firstWeekday
        return calendar
    }

    var body: some View {
        let month = ScheduleMonth(containing: visibleDate ?? today, calendar: calendar)
        let selected = selection ?? today
        let day = WorkClock.localDay(selected)
        let duplicate = daysOff.contains(day)
        let inMonth = calendar.isDate(selected, equalTo: month.start, toGranularity: .month)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 0) {
                Text(month.start.formatted(.dateTime.month(.wide).year()))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                monthButton(-1, from: month.start)
                Button("Today") { select(today) }
                    .graphiteButton(.quiet)
                monthButton(1, from: month.start)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 7), spacing: 3) {
                ForEach(0..<7, id: \.self) { index in
                    Text(month.weekdays[index])
                        .font(.caption)
                        .foregroundStyle(Graphite.muted)
                        .accessibilityHidden(true)
                }
                ForEach(month.cells.indices, id: \.self) { index in
                    if let date = month.cells[index] {
                        Button(String(calendar.component(.day, from: date))) { select(date) }
                            .buttonStyle(CalendarDayStyle(selected: date == selected, today: date == today))
                            .disabled(date < today)
                            .focused($focusedDay, equals: date)
                            .accessibilityLabel(date.formatted(.dateTime.weekday(.wide).day().month().year()))
                            .accessibilityAddTraits(date == selected ? .isSelected : [])
                    } else {
                        Color.clear.frame(height: 28).accessibilityHidden(true)
                    }
                }
            }
            .onMoveCommand(perform: move)
            Divider()
            Text(!inMonth ? "Choose a date." : duplicate ? "This date is already a day off." :
                    selected.formatted(.dateTime.weekday(.wide).day().month().year()))
                .font(.callout)
                .foregroundStyle(Graphite.muted)
                .frame(maxWidth: .infinity)
            HStack {
                Spacer()
                Button("Cancel", action: close)
                    .graphiteButton(.quiet)
                    .keyboardShortcut(.cancelAction)
                Button("Add day off") {
                    daysOff.insert(day)
                    close()
                }
                .graphiteButton(.primary)
                .disabled(duplicate || !inMonth)
                .keyboardShortcut(.defaultAction)
            }
        }
        .schedulePopover()
    }

    private func monthButton(_ delta: Int, from start: Date) -> some View {
        let next = calendar.date(byAdding: .month, value: delta, to: start)
        let label = delta < 0 ? "Previous month" : "Next month"
        return Button {
            visibleDate = next
        } label: {
            Image(systemName: delta < 0 ? "chevron.backward" : "chevron.forward")
        }
        .graphiteButton(.quiet)
        .accessibilityLabel(label)
        .help(label)
        .disabled(next == nil || (delta < 0 && start <= today))
    }

    private func select(_ date: Date) {
        visibleDate = date
        selection = date
    }

    private func move(_ command: MoveCommandDirection) {
        guard let focusedDay else { return }
        let delta: Int
        switch command {
        case .left: delta = direction == .rightToLeft ? 1 : -1
        case .right: delta = direction == .rightToLeft ? -1 : 1
        case .up: delta = -7
        case .down: delta = 7
        default: return
        }
        guard let next = calendar.date(byAdding: .day, value: delta, to: focusedDay), next >= today else { return }
        select(next)
        self.focusedDay = next
    }
}

private struct CalendarDayStyle: ButtonStyle {
    let selected: Bool
    let today: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isFocused) private var focused
    @ViewState private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7)
        let highlighted = enabled && (hovered || configuration.isPressed)
        return configuration.label
            .font(.callout.weight(selected || today ? .semibold : .regular))
            .monospacedDigit()
            .foregroundStyle(selected ? Graphite.primaryInk : Graphite.ink)
            .frame(maxWidth: .infinity, minHeight: 28)
            .background(selected ? Graphite.primary : highlighted ? Graphite.selection : .clear, in: shape)
            .overlay { if today && !selected { shape.strokeBorder(Graphite.onPace) } }
            .opacity(enabled ? 1 : 0.35)
            .graphiteFocusRing(focused, shape: shape)
            .contentShape(.rect)
            .onHover { hovered = $0 }
    }
}

private struct SessionTemplateControls: View {
    @Binding var templates: [SavedSessionTemplate]
    let sessions: [SessionTemplate]
    let edit: (SavedSessionTemplate) -> Void
    let apply: (SavedSessionTemplate) -> Void
    @ViewState private var listHeight: CGFloat = 52
    @ViewState private var isPresented = false
    @ViewState private var isNaming = false
    @ViewState private var name = ""
    @FocusState private var nameFocused: Bool

    var body: some View {
        Button {
            name = ""
            isNaming = templates.isEmpty
            isPresented = true
        } label: {
            if templates.isEmpty {
                Text("Save as template…")
            } else {
                HStack(spacing: 8) {
                    Text("Templates")
                    Image(systemName: "chevron.down").font(.caption).accessibilityHidden(true)
                }
            }
        }
        .graphiteButton(.quiet)
        .disabled(templates.isEmpty && !SavedSessionTemplate.canSave(sessions))
        .popover(isPresented: $isPresented, arrowEdge: .top) {
            if isNaming {
                nameForm
            } else {
                templateList
            }
        }
    }

    private var templateList: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Apply template")
                .font(.callout.weight(.medium))
                .foregroundStyle(Graphite.muted)
                .accessibilityAddTraits(.isHeader)
                .padding(.leading, 10)
                .padding(.bottom, 7)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(templates, id: \.name) { template in
                        let hours = DashboardFormat.templateHours(template)
                        HStack(spacing: 4) {
                            Button {
                                isPresented = false
                                apply(template)
                            } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(template.name)
                                        .font(.body.weight(.semibold))
                                        .lineLimit(1)
                                    Text(hours)
                                        .font(.callout.monospacedDigit())
                                        .foregroundStyle(Graphite.muted)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .padding(.vertical, 7)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .graphiteButton(.quiet)
                            .accessibilityLabel("Apply \(template.name)")
                            .accessibilityValue(hours)
                            .help("Apply \(template.name)")
                            Button {
                                isPresented = false
                                edit(template)
                            } label: {
                                Image(systemName: "pencil")
                                    .font(.title3.weight(.medium))
                                    .foregroundStyle(Graphite.sessionsAccent)
                            }
                            .graphiteButton(.quiet)
                            .accessibilityLabel("Edit \(template.name)")
                            .help("Edit \(template.name)")
                        }
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
            }
            .frame(height: min(listHeight, 270))
            .scrollBounceBehavior(.basedOnSize)
            Divider().padding(.horizontal, 10).padding(.vertical, 7)
            Button {
                isNaming = true
            } label: {
                Label("Save as template…", systemImage: "plus")
                    .foregroundStyle(Graphite.sessionsAccent)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .graphiteButton(.quiet)
            .disabled(!SavedSessionTemplate.canSave(sessions))
        }
        .padding(.horizontal, 8)
        .padding(.top, 16)
        .padding(.bottom, 7)
        .frame(width: 302)
        .background(Graphite.panel)
    }

    private var nameExists: Bool {
        SavedSessionTemplate.nameExists(name, in: templates)
    }

    private var nameForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Save as template")
                .font(.headline)
            TextField("Template name", text: $name)
                .graphiteField()
                .focused($nameFocused)
                .onSubmit(saveTemplate)
            ValidationMessage(message: nameExists ? "This template name is already in use." : nil)
            HStack {
                Spacer()
                Button("Cancel") { isPresented = false }
                    .graphiteButton(.quiet)
                Button("Save template", action: saveTemplate)
                    .graphiteButton(.primary)
                    .disabled(nameExists || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .schedulePopover()
        .onAppear { nameFocused = true }
    }

    private func saveTemplate() {
        guard !nameExists, let template = SavedSessionTemplate(name: name, sessions: sessions) else { return }
        templates.append(template)
        isPresented = false
    }
}

private struct WorkdayCheckboxStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square")
                    .foregroundStyle(configuration.isOn ? Graphite.onPace : Graphite.muted)
                    .accessibilityHidden(true)
                configuration.label
            }
        }
        .buttonStyle(WorkdayTileStyle(selected: configuration.isOn))
    }
}

private struct WorkdayTileStyle: ButtonStyle {
    let selected: Bool
    @Environment(\.isFocused) private var isFocused

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8)
        configuration.label
            .font(.callout.weight(selected ? .semibold : .regular))
            .foregroundStyle(Graphite.ink)
            .frame(maxWidth: .infinity, minHeight: Graphite.controlHeight)
            .background(selected || configuration.isPressed ? Graphite.selection : Graphite.hero, in: shape)
            .overlay {
                shape.strokeBorder(Graphite.line)
                    .allowsHitTesting(false)
            }
            .graphiteFocusRing(isFocused, shape: shape)
            .contentShape(.rect)
    }
}

private struct ScheduleDayButtonStyle: ButtonStyle {
    let selected: Bool
    let isWorkday: Bool
    @Environment(\.isFocused) private var isFocused

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7)
        configuration.label
            .font(.callout.weight(selected ? .semibold : .regular))
            .foregroundStyle(selected ? Graphite.primaryInk : isWorkday ? Graphite.ink : Graphite.muted)
            .frame(minHeight: 26)
            .background(selected ? Graphite.primary : configuration.isPressed ? Graphite.selection : .clear, in: shape)
            .graphiteFocusRing(isFocused, shape: shape)
            .contentShape(Rectangle())
    }
}
