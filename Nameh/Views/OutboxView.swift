import SwiftUI

/// The e-mails that could not be sent yet: at the top the newest problem and when Nameh tries again, then each e-mail
/// with why it did not go out, the log of its tries, and Send again, Edit or Delete.
/// Also e-mails that went out without their copy in Sent. E-mails still being written are not here: they go to Drafts.
struct OutboxView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @Environment(SettingsStore.self) private var settings
    @Environment(MailStore.self) private var mail
    @State private var deleting: Outbox.Item?
    @State private var openLogs: Set<UUID> = []
    private var outbox: Outbox { .shared }

    var body: some View {
        NavigationStack {
            List {
                if outbox.waiting.isEmpty {
                    ContentUnavailableView("Nothing waiting", systemImage: "tray.and.arrow.up",
                                           description: Text("E-mails that could not be sent wait here until they go out."))
                        .listRowBackground(Color.clear)
                } else {
                    Section { status }
                        .listRowBackground(outbox.failedCount > 0 ? Color.orange.opacity(0.12) : theme.surface)
                    Section {
                        ForEach(outbox.waiting.reversed()) { item in row(item) }
                    } footer: {
                        Text("Nameh tries again by itself every few minutes, when the connection is back and when the app opens. Nothing here is lost when the app closes.")
                    }
                    .listRowBackground(theme.surface)
                }
            }
            .themedList(theme)
            .navigationTitle("Outbox")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
                if outbox.waiting.count > 1 {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            for item in outbox.waiting where !outbox.sending.contains(item.id) { outbox.sendAgain(item.id) }
                        } label: {
                            Label("Send all", systemImage: "paperplane")
                        }
                    }
                }
            }
            .confirmationDialog(deleting?.sent == true
                                    ? Text("Remove it from the Outbox? The e-mail was sent; only its copy in Sent is missing.")
                                    : Text("Delete this e-mail? It has not been sent."),
                                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible) {
                Button(role: .destructive) {
                    if let deleting { outbox.delete(deleting.id) }
                    deleting = nil
                } label: {
                    deleting?.sent == true ? Text("Remove") : Text("Delete")
                }
            }
        }
    }

    private func row(_ item: Outbox.Item) -> some View {
        let busy = outbox.sending.contains(item.id)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Group {
                    if item.message.subject.trimmed.isEmpty {
                        Text("(No subject)")
                    } else {
                        BidiText(item.message.subject)
                    }
                }
                .font(.headline)
                .foregroundStyle(theme.text)
                .lineLimit(2)
                Spacer(minLength: 8)
                if busy {
                    ProgressView().controlSize(.small)
                } else {
                    Text(settings.listDate(item.created))
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                }
            }
            if !item.message.allRecipients.isEmpty {
                HStack(spacing: 4) {
                    Text(verbatim: "To:")
                    Text(verbatim: item.recipients)
                }
                .environment(\.layoutDirection, .leftToRight)
                .font(.subheadline)
                .foregroundStyle(theme.secondaryText)
                .lineLimit(1)
            }
            if busy {
                (item.sent ? Text("Saving the copy in Sent…") : Text("Sending…")).font(.footnote).foregroundStyle(theme.accent)
            } else if let error = item.lastError {
                Label(error, systemImage: item.sent ? "checkmark.circle" : "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            HStack(spacing: 6) {
                if item.attempts > 0 {
                    Text("Tried \(item.attempts) times")
                }
                if !busy, let next = outbox.nextTry(item) {
                    Text(verbatim: "·")
                    Text("Next try \(next.formatted(date: .omitted, time: .shortened))")
                } else if !busy && (item.interrupted || item.manual) {
                    Text(verbatim: "·")
                    Text("Only sent by hand")
                }
            }
            .font(.caption)
            .foregroundStyle(theme.secondaryText)
            if !item.log.isEmpty {
                DisclosureGroup(isExpanded: Binding(get: { openLogs.contains(item.id) },
                                                    set: { if $0 { openLogs.insert(item.id) } else { openLogs.remove(item.id) } })) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(item.log.reversed().enumerated()), id: \.offset) { _, entry in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(entry.date.formatted(date: .abbreviated, time: .standard))
                                    .monospacedDigit()
                                    .foregroundStyle(theme.secondaryText)
                                Text(verbatim: entry.text)
                                    .foregroundStyle(theme.text)
                                    .textSelection(.enabled)
                            }
                            .font(.caption)
                        }
                    }
                    .padding(.top, 4)
                } label: {
                    Text("Log").font(.caption.weight(.semibold)).foregroundStyle(theme.accent)
                }
            }
            HStack(spacing: 10) {
                if item.sent {
                    Button { outbox.sendAgain(item.id) } label: {
                        Label("Save the copy again", systemImage: "tray.and.arrow.down")
                    }
                } else {
                    Button { outbox.sendAgain(item.id) } label: {
                        Label("Send again", systemImage: "paperplane")
                    }
                    Button { edit(item) } label: {
                        Label("Edit", systemImage: "pencil")
                    }
                }
                Button(role: .destructive) { deleting = item } label: {
                    Label { item.sent ? Text("Remove") : Text("Delete") } icon: { Image(systemName: "trash") }
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(busy)
            .padding(.top, 2)
        }
        .padding(.vertical, 4)
    }

    /// The newest problem and when Nameh tries again (or that it is sending now).
    @ViewBuilder private var status: some View {
        let busy = !outbox.sending.isEmpty
        VStack(alignment: .leading, spacing: 6) {
            if busy {
                Label("Sending…", systemImage: "paperplane")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.accent)
            } else if !outbox.online {
                Label("No internet connection", systemImage: "wifi.slash")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)
            } else if outbox.failedCount > 0 {
                Label {
                    outbox.failedCount == 1 ? Text("1 e-mail could not be sent") : Text("\(outbox.failedCount) e-mails could not be sent")
                } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)
            }
            if let problem = outbox.latestProblem {
                Text(verbatim: problem.text)
                    .font(.footnote)
                    .foregroundStyle(theme.text)
                    .textSelection(.enabled)
                Text(problem.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText)
            }
            if let next = outbox.waiting.compactMap({ outbox.nextTry($0) }).min(), !busy {
                Text(outbox.online ? Text("Next try \(next.formatted(date: .omitted, time: .shortened))")
                                   : Text("It goes out by itself as soon as the connection is back."))
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText)
            }
        }
        .padding(.vertical, 2)
    }

    /// Back to the composer (the outbox closes first, so the composer can open).
    private func edit(_ item: Outbox.Item) {
        guard let context = outbox.takeForEditing(item.id) else { return }
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { mail.reopenCompose = context }
    }
}
