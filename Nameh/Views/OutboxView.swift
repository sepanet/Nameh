import SwiftUI

/// The e-mails waiting to be sent: why each one did not go out, and Send again, Edit or Delete.
/// Also e-mails that went out without their copy in Sent, and e-mails that were being written when the app stopped.
struct OutboxView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @Environment(SettingsStore.self) private var settings
    @Environment(MailStore.self) private var mail
    @State private var deleting: Outbox.Item?
    private var outbox: Outbox { .shared }

    var body: some View {
        NavigationStack {
            List {
                if outbox.visible.isEmpty {
                    ContentUnavailableView("Nothing waiting", systemImage: "tray.and.arrow.up",
                                           description: Text("E-mails that could not be sent wait here until they go out."))
                        .listRowBackground(Color.clear)
                }
                if !outbox.waiting.isEmpty {
                    Section {
                        ForEach(outbox.waiting.reversed()) { item in row(item) }
                    } footer: {
                        Text("Nameh tries again by itself when the connection is back and when the app opens. Nothing here is lost when the app closes.")
                    }
                    .listRowBackground(theme.surface)
                }
                if !outbox.unfinished.isEmpty {
                    Section {
                        ForEach(outbox.unfinished.reversed()) { item in row(item) }
                    } header: {
                        Text("Not finished")
                    } footer: {
                        Text("Nameh keeps what you write while you write it, so an e-mail is not lost when the app closes or stops. These are never sent by themselves.")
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
                    Text(settings.listDate(item.saved ?? item.created))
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
            if item.unfinished {
                let text = item.message.body.trimmed
                if !text.isEmpty {
                    BidiText(String(text.prefix(160)))
                        .font(.subheadline)
                        .foregroundStyle(theme.secondaryText)
                        .lineLimit(2)
                }
            } else if busy {
                (item.sent ? Text("Saving the copy in Sent…") : Text("Sending…")).font(.footnote).foregroundStyle(theme.accent)
            } else if let error = item.lastError {
                Label(error, systemImage: item.sent ? "checkmark.circle" : "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            if !item.unfinished && item.attempts > 0 {
                Text("Tried \(item.attempts) times").font(.caption).foregroundStyle(theme.secondaryText)
            }
            HStack(spacing: 10) {
                if item.unfinished {
                    Button { edit(item) } label: {
                        Label("Continue writing", systemImage: "pencil")
                    }
                } else if item.sent {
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

    /// Back to the composer (the outbox closes first, so the composer can open).
    private func edit(_ item: Outbox.Item) {
        guard let context = outbox.takeForEditing(item.id) else { return }
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { mail.reopenCompose = context }
    }
}
