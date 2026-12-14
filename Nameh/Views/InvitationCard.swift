import SwiftUI

/// A meeting invitation inside an e-mail: when, where, who, whether the user is free, and Accept / Tentative / Decline.
/// Answering puts the meeting into the calendar (or takes it out) and, unless the user chooses otherwise, tells the organizer.
struct InvitationCard: View {
    let invitation: Invitation
    let message: MailMessage
    @Environment(MailStore.self) private var mail
    @Environment(CalendarService.self) private var calendar
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @Environment(\.openURL) private var openURL
    @State private var answer: Invitation.Answer?
    @State private var working = false
    @State private var errorText: String?
    @State private var conflicts: [String]?
    @State private var showAll = false
    @State private var inCalendar = false
    /// "Ask every time" (Settings › Calendar): the calendars to choose from, and the answer waiting for the choice.
    @State private var calendarChoices: [InvitationStore.CalendarTarget] = []
    @State private var choosingCalendar = false
    @State private var waiting: (answer: Invitation.Answer, send: Bool)?

    private var accountAddresses: [String] {
        guard let a = mail.account(message.accountID) else { return message.toAddresses }
        return [a.email, a.username] + message.toAddresses + message.ccAddresses
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: invitation.cancelled ? "calendar.badge.minus" : "calendar.badge.clock")
                    .foregroundStyle(invitation.cancelled ? .red : theme.accent)
                Text(invitation.cancelled ? "This meeting was cancelled" : (invitation.method == .reply ? "Answer to an invitation" : "Invitation"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(invitation.cancelled ? .red : theme.secondaryText)
            }
            BidiText(invitation.title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(theme.text)
                .strikethrough(invitation.cancelled)
            Label { Text(verbatim: when) } icon: { Image(systemName: "clock") }
                .foregroundStyle(theme.text)
            if invitation.repeats {
                Label("Repeats", systemImage: "repeat").font(.footnote).foregroundStyle(theme.secondaryText)
            }
            if !invitation.location.isEmpty {
                Label { BidiText(invitation.location) } icon: { Image(systemName: "mappin.and.ellipse") }
                    .foregroundStyle(theme.text)
            }
            if let url = invitation.onlineURL {
                Button { openURL(url) } label: {
                    Label("Join the meeting online", systemImage: "video")
                }
                .buttonStyle(.borderless)
            }
            people
            if invitation.method == .request && !invitation.cancelled { freeBusy }
            Divider()
            actions
            if let errorText {
                Label(errorText, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(theme.accent.opacity(0.25)))
        .confirmationDialog("Which calendar should it go into?", isPresented: $choosingCalendar, titleVisibility: .visible) {
            ForEach(calendarChoices) { target in
                Button(target.label) {
                    if let w = waiting { perform(w.answer, send: w.send, target: target.id) }
                    waiting = nil
                }
            }
            Button("Cancel", role: .cancel) { waiting = nil }
        } message: {
            Text("A calendar for every invitation can be chosen in Settings › Calendar.")
        }
        .task(id: invitation.uid) {
            answer = InvitationStore.answer(for: invitation)
            inCalendar = InvitationStore.isInCalendar(invitation, calendar: calendar)
            if invitation.method == .request && !invitation.cancelled {
                conflicts = await InvitationStore.conflicts(invitation, calendar: calendar)
            }
        }
    }

    private var when: String {
        let start = invitation.start, end = invitation.end
        if invitation.allDay {
            let last = end.addingTimeInterval(-1)
            return Calendar.current.isDate(start, inSameDayAs: last)
                ? settings.format(start, date: .complete, time: .omitted)
                : settings.format(start, date: .abbreviated, time: .omitted) + " – " + settings.format(last, date: .abbreviated, time: .omitted)
        }
        if Calendar.current.isDate(start, inSameDayAs: end) {
            return settings.format(start, date: .complete, time: .shortened) + " – " + settings.format(end, date: .omitted, time: .shortened)
        }
        return settings.format(start) + " – " + settings.format(end)
    }

    @ViewBuilder private var people: some View {
        if let organizer = invitation.organizer {
            Label {
                Text("Organizer: \(organizer.display)")
            } icon: { Image(systemName: "person.crop.circle") }
            .foregroundStyle(theme.text)
        }
        let attendees = invitation.attendees.filter { $0.email.lowercased() != invitation.organizer?.email.lowercased() }
        if !attendees.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Label("\(attendees.count) invited", systemImage: "person.2")
                    .foregroundStyle(theme.text)
                ForEach(Array((showAll ? attendees : Array(attendees.prefix(4))).enumerated()), id: \.offset) { _, p in
                    HStack(spacing: 6) {
                        statusIcon(p.answer)
                        Text(verbatim: p.display).lineLimit(1)
                        if p.optional { Text("optional").foregroundStyle(theme.secondaryText) }
                    }
                    .font(.footnote)
                    .environment(\.layoutDirection, .leftToRight)
                    .padding(.leading, 28)
                }
                if attendees.count > 4 {
                    Button(showAll ? "Show less" : "Show all") { withAnimation { showAll.toggle() } }
                        .font(.footnote)
                        .buttonStyle(.borderless)
                        .padding(.leading, 28)
                }
            }
        }
    }

    @ViewBuilder private func statusIcon(_ a: Invitation.Answer) -> some View {
        switch a {
        case .accepted: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .tentative: Image(systemName: "questionmark.circle.fill").foregroundStyle(.orange)
        case .declined: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        case .none: Image(systemName: "circle.dotted").foregroundStyle(theme.secondaryText)
        }
    }

    @ViewBuilder private var freeBusy: some View {
        if let conflicts {
            if conflicts.isEmpty {
                Label("You seem to be free at this time.", systemImage: "checkmark.seal").font(.footnote).foregroundStyle(.green)
            } else {
                Label {
                    Text("At the same time: \(conflicts.prefix(3).joined(separator: ", "))")
                } icon: { Image(systemName: "exclamationmark.triangle") }
                .font(.footnote).foregroundStyle(.orange)
            }
        }
    }

    @ViewBuilder private var actions: some View {
        if invitation.cancelled {
            if inCalendar {
                Button(role: .destructive) {
                    InvitationStore.removeCancelled(invitation, calendar: calendar)
                    inCalendar = false
                } label: { Label("Remove from calendar", systemImage: "calendar.badge.minus") }
                .buttonStyle(.bordered)
            }
        } else if invitation.method == .request || invitation.method == .publish {
            if let answer {
                HStack {
                    statusIcon(answer)
                    Text(answerText(answer)).font(.subheadline.weight(.medium))
                    Spacer()
                    Menu("Change") { answerButtons }
                        .font(.subheadline)
                }
            } else {
                HStack(spacing: 8) {
                    answerButton(.accepted, "Accept", color: .green)
                    answerButton(.tentative, "Maybe", color: .orange)
                    answerButton(.declined, "Decline", color: .red)
                }
                .disabled(working)
                Menu {
                    answerButtons
                } label: {
                    Label("Answer without telling the organizer…", systemImage: "ellipsis.circle").font(.footnote)
                }
                .disabled(working)
            }
            if working { ProgressView().frame(maxWidth: .infinity) }
        }
    }

    @ViewBuilder private var answerButtons: some View {
        Section("Tell the organizer") {
            Button("Accept") { respond(.accepted, send: true) }
            Button("Maybe") { respond(.tentative, send: true) }
            Button("Decline") { respond(.declined, send: true) }
        }
        Section("Only in my calendar") {
            Button("Accept") { respond(.accepted, send: false) }
            Button("Maybe") { respond(.tentative, send: false) }
            Button("Decline") { respond(.declined, send: false) }
        }
    }

    private func answerButton(_ a: Invitation.Answer, _ title: LocalizedStringKey, color: Color) -> some View {
        Button { respond(a, send: invitation.organizer != nil) } label: {
            Text(title).font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .tint(color)
    }

    private func answerText(_ a: Invitation.Answer) -> LocalizedStringKey {
        switch a {
        case .accepted: "You accepted – it is in your calendar."
        case .tentative: "You answered maybe – it is in your calendar as tentative."
        case .declined: "You declined."
        case .none: ""
        }
    }

    /// Accepting puts the meeting into the calendar chosen in Settings › Calendar, or asks which one.
    private func respond(_ a: Invitation.Answer, send: Bool) {
        guard a != .declined, !inCalendar else { return perform(a, send: send, target: nil) }
        Task {
            if !calendar.eventsAccess { await calendar.requestAccess() }
            let choices = InvitationStore.targets(calendar: calendar)
            let saved = settings.data.invitationCalendarID
            if !saved.isEmpty, choices.contains(where: { $0.id == saved }) {
                perform(a, send: send, target: saved)
            } else if choices.count > 1 {
                calendarChoices = choices
                waiting = (a, send)
                choosingCalendar = true
            } else {
                perform(a, send: send, target: choices.first?.id)
            }
        }
    }

    private func perform(_ a: Invitation.Answer, send: Bool, target: String?) {
        working = true
        errorText = nil
        Task {
            do {
                try await InvitationStore.respond(invitation, answer: a, sendReply: send && invitation.organizer != nil,
                                                  message: message, mail: mail, calendar: calendar, target: target)
                withAnimation { answer = a }
                inCalendar = InvitationStore.isInCalendar(invitation, calendar: calendar)
            } catch {
                errorText = error.localizedDescription
                // Whatever was done before the error (the calendar) stays; the answer can be given again.
                inCalendar = InvitationStore.isInCalendar(invitation, calendar: calendar)
            }
            working = false
        }
    }
}
