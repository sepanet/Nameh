import SwiftUI

/// The e-mails waiting to be sent: why each one did not go out, and Send again, Edit or Delete.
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
                if outbox.items.isEmpty {
                    ContentUnavailableView("Nothing waiting", systemImage: "tray.and.arrow.up",
                                           description: Text("E-mails that could not be sent wait here until they go out."))
                        .listRowBackground(Color.clear)
                } else {
                    Section {
                        ForEach(outbox.items.reversed()) { item in row(item) }
                    } footer: {
                        Text("Nameh tries again by itself when the connection is back and when the app opens. Nothing here is lost when the app closes.")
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
                if outbox.items.count > 1 {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            for item in outbox.items where !outbox.sending.contains(item.id) { outbox.sendAgain(item.id) }
                        } label: {
                            Label("Send all", systemImage: "paperplane")
                        }
                    }
                }
            }
            .confirmationDialog("Delete this e-mail? It has not been sent.",
                                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let deleting { outbox.delete(deleting.id) }
                    deleting = nil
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
            HStack(spacing: 4) {
                Text(verbatim: "To:")
                Text(verbatim: item.recipients)
            }
            .environment(\.layoutDirection, .leftToRight)
            .font(.subheadline)
            .foregroundStyle(theme.secondaryText)
            .lineLimit(1)
            if busy {
                Text("Sending…").font(.footnote).foregroundStyle(theme.accent)
            } else if let error = item.lastError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            if item.attempts > 0 {
                Text("Tried \(item.attempts) times").font(.caption).foregroundStyle(theme.secondaryText)
            }
            HStack(spacing: 10) {
                Button { outbox.sendAgain(item.id) } label: {
                    Label("Send again", systemImage: "paperplane")
                }
                Button { edit(item) } label: {
                    Label("Edit", systemImage: "pencil")
                }
                Button(role: .destructive) { deleting = item } label: {
                    Label("Delete", systemImage: "trash")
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
