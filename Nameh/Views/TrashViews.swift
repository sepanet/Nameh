import SwiftUI
import SwiftData

/// One entry in a Recently deleted list.
struct TrashItem: Identifiable {
    var id: UUID
    var title: String
    var deletedAt: Date
}

/// Recently deleted tasks (or anything else): restore, delete for good, empty.
struct TrashListView: View {
    let items: [TrashItem]
    var restore: (UUID) -> Void
    var purge: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @Environment(SettingsStore.self) private var settings
    @State private var confirmEmpty = false

    var body: some View {
        @Bindable var s = settings
        NavigationStack {
            List {
                Section {
                    Picker("Delete for good after", selection: $s.data.noteTrashDays) {
                        ForEach([7, 15, 30, 60], id: \.self) { Text("\($0) days").tag($0) }
                    }
                }
                .listRowBackground(theme.surface)
                Section {
                    if items.isEmpty { Text("Nothing here.").foregroundStyle(theme.secondaryText) }
                    ForEach(items.sorted { $0.deletedAt > $1.deletedAt }) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            BidiText(item.title).lineLimit(2)
                            Text(daysLeft(item)).font(.caption).foregroundStyle(theme.secondaryText)
                        }
                        .swipeActions(edge: .leading) {
                            Button { withAnimation { restore(item.id) } } label: { Label("Restore", systemImage: "arrow.uturn.backward") }
                                .tint(.green)
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { purge(item.id) } label: { Label("Delete for good", systemImage: "trash") }
                        }
                        .contextMenu {
                            Button { restore(item.id) } label: { Label("Restore", systemImage: "arrow.uturn.backward") }
                            Button(role: .destructive) { purge(item.id) } label: { Label("Delete for good", systemImage: "trash") }
                        }
                    }
                } footer: {
                    Text("Swipe right to restore, left to delete for good.")
                }
                .listRowBackground(theme.surface)
            }
            .themedList(theme)
            .navigationTitle("Recently deleted")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Empty", role: .destructive) { confirmEmpty = true }.disabled(items.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .confirmationDialog("Delete all these items for good?", isPresented: $confirmEmpty, titleVisibility: .visible) {
                Button("Delete for good", role: .destructive) { for item in items { purge(item.id) } }
            }
        }
    }

    private func daysLeft(_ item: TrashItem) -> String {
        let end = Calendar.current.date(byAdding: .day, value: settings.data.noteTrashDays, to: item.deletedAt) ?? .now
        let days = max(0, Calendar.current.dateComponents([.day], from: .now, to: end).day ?? 0)
        return String(localized: "Deleted for good in \(days) days")
    }
}

/// Removes notes, tasks and e-mail notes that have been in Recently deleted longer than the chosen number of days.
enum Trash {
    @MainActor
    static func purge(_ context: ModelContext) {
        let days = max(1, SettingsStore.shared.data.noteTrashDays)
        guard let limit = Calendar.current.date(byAdding: .day, value: -days, to: .now) else { return }
        let notes = (try? context.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.deletedAt != nil }))) ?? []
        let tasks = (try? context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.deletedAt != nil }))) ?? []
        let comments = (try? context.fetch(FetchDescriptor<MailComment>(predicate: #Predicate { $0.deletedAt != nil }))) ?? []
        var changed = false
        for n in notes where (n.deletedAt ?? .now) < limit { context.delete(n); changed = true }
        for t in tasks where (t.deletedAt ?? .now) < limit { context.delete(t); changed = true }
        for c in comments where (c.deletedAt ?? .now) < limit { context.delete(c); changed = true }
        if changed { try? context.save() }
    }
}
