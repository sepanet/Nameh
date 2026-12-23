import SwiftUI

/// The day the week starts with: as usual for the language, or one of the seven.
struct FirstWeekdayPicker: View {
    @Environment(SettingsStore.self) private var settings

    private func name(_ day: Int) -> String { settings.calendar.standaloneWeekdaySymbols[day - 1] }

    var body: some View {
        @Bindable var s = settings
        Picker(selection: $s.data.firstWeekday) {
            Text("Automatic (\(name(settings.automaticFirstWeekday)))").tag(0)
            // Saturday, Sunday and Monday are the ones in use; the others follow.
            ForEach([7, 1, 2, 3, 4, 5, 6], id: \.self) { day in Text(verbatim: name(day)).tag(day) }
        } label: {
            Label("First day of the week", systemImage: "calendar.day.timeline.left")
        }
    }
}

/// Settings › Calendar: the first day of the week and where accepted invitations go.
struct CalendarSettingsView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(CalendarService.self) private var calendar
    @Environment(\.theme) private var theme
    @State private var targets: [InvitationStore.CalendarTarget] = []

    var body: some View {
        @Bindable var s = settings
        Form {
            Section {
                FirstWeekdayPicker()
            } footer: {
                Text("Automatic follows the language of the app: Saturday in Persian, Monday in German. It counts for the calendar, the reports, the mail list and the widgets.")
            }
            .listRowBackground(theme.surface)

            Section {
                Picker(selection: $s.data.invitationCalendarID) {
                    Text("Ask every time").tag("")
                    ForEach(targets) { Text(verbatim: $0.label).tag($0.id) }
                    // A calendar that is gone (or not loaded yet) stays selectable until another is chosen.
                    if !s.data.invitationCalendarID.isEmpty, !targets.contains(where: { $0.id == s.data.invitationCalendarID }) {
                        Text("A calendar that is no longer there").tag(s.data.invitationCalendarID)
                    }
                } label: {
                    Label("Accepted invitations go into", systemImage: "calendar.badge.checkmark")
                }
            } header: {
                Text("Invitations")
            } footer: {
                Text("When you accept a meeting in an e-mail, it is added to this calendar. With “Ask every time” Nameh asks which calendar, whenever there is more than one.")
            }
            .listRowBackground(theme.surface)
        }
        .themedList(theme)
        .navigationTitle("Calendar")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if !calendar.eventsAccess { await calendar.requestAccess() }
            targets = InvitationStore.targets(calendar: calendar)
        }
    }
}
