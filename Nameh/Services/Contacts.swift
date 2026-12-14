import SwiftUI
import SwiftData
import Contacts
import ContactsUI

/// Everyone the user can write to: the iOS address book (which also holds Google, Outlook and iCloud
/// contacts added in iOS Settings) plus every address seen in the user's mail.
@MainActor @Observable
final class ContactBook {
    static let shared = ContactBook()

    struct Entry: Identifiable, Hashable {
        var name: String
        var email: String
        var fromAddressBook: Bool
        var count: Int
        var id: String { email.lowercased() }
        var display: String { name.isEmpty ? email : "\(name) <\(email)>" }
    }

    private(set) var entries: [Entry] = []
    private(set) var loadedAt: Date?
    var authorization: CNAuthorizationStatus { CNContactStore.authorizationStatus(for: .contacts) }

    func requestAccess(context: ModelContext) async {
        _ = try? await CNContactStore().requestAccess(for: .contacts)
        reload(context: context)
    }

    func loadIfNeeded(context: ModelContext) {
        if let loadedAt, Date.now.timeIntervalSince(loadedAt) < 300 { return }
        reload(context: context)
    }

    func reload(context: ModelContext) {
        var map: [String: Entry] = [:]
        func add(_ name: String, _ email: String, book: Bool) {
            let e = email.trimmed
            guard e.contains("@"), !e.lowercased().contains("noreply"), !e.lowercased().contains("no-reply") else { return }
            let key = e.lowercased()
            if var existing = map[key] {
                existing.count += 1
                if existing.name.isEmpty || book { if !name.isEmpty { existing.name = name } }
                existing.fromAddressBook = existing.fromAddressBook || book
                map[key] = existing
            } else {
                map[key] = Entry(name: name.trimmed, email: e, fromAddressBook: book, count: book ? 3 : 1)
            }
        }

        let status = authorization
        if status == .authorized || status.rawValue == 4 /* limited */ {
            let keys = [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactOrganizationNameKey, CNContactEmailAddressesKey] as [CNKeyDescriptor]
            let request = CNContactFetchRequest(keysToFetch: keys)
            try? CNContactStore().enumerateContacts(with: request) { c, _ in
                let name = [c.givenName, c.familyName].filter { !$0.isEmpty }.joined(separator: " ")
                for address in c.emailAddresses {
                    add(name.isEmpty ? c.organizationName : name, address.value as String, book: true)
                }
            }
        }

        // Address books added in Nameh (CardDAV).
        for c in DavStore.shared.contacts {
            for address in c.emails { add(c.name.isEmpty ? c.organization : c.name, address, book: true) }
        }

        var descriptor = FetchDescriptor<MailMessage>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        descriptor.fetchLimit = 3000
        for m in (try? context.fetch(descriptor)) ?? [] where !SettingsStore.shared.isHidden(m) {
            add(m.fromName, m.fromAddress, book: false)
            if m.mailboxRole == MailboxRole.sent.rawValue {
                // People the user writes to count more.
                for to in m.toAddresses { add("", to, book: false); add("", to, book: false) }
            }
        }
        entries = map.values.sorted { $0.count != $1.count ? $0.count > $1.count : $0.email < $1.email }
        names = map.compactMapValues { $0.name.isEmpty ? nil : $0.name }
        loadedAt = .now
    }

    /// Names by lower-case address (address book first, then names seen in e-mails).
    private var names: [String: String] = [:]

    /// The name for an address, when one is known.
    func name(for address: String) -> String? {
        names[address.trimmed.lowercased()]
    }

    func search(_ text: String, limit: Int = 6) -> [Entry] {
        let q = text.trimmed.lowercased().persianNormalized
        guard !q.isEmpty else { return [] }
        return Array(entries.lazy.filter {
            $0.email.lowercased().contains(q) || $0.name.lowercased().persianNormalized.contains(q)
        }.prefix(limit))
    }
}

// MARK: - Address field with suggestions

/// A comma-separated address field that suggests contacts for the word being typed.
struct AddressField: View {
    @Binding var text: String
    var focused: Bool
    @Environment(\.theme) private var theme
    /// The suggestion the arrow keys are on (Return takes it).
    @State private var highlighted = 0

    private var currentToken: String {
        text.components(separatedBy: CharacterSet(charactersIn: ",;")).last?.trimmed ?? ""
    }

    var suggestions: [ContactBook.Entry] {
        guard focused, currentToken.count >= 1 else { return [] }
        let already = Set(text.lowercased().components(separatedBy: CharacterSet(charactersIn: ",; <>")))
        return ContactBook.shared.search(currentToken).filter { !already.contains($0.email.lowercased()) || $0.email.lowercased() == currentToken.lowercased() }
    }

    func pick(_ e: ContactBook.Entry) {
        text = Self.picking(e, in: text)
    }

    /// The field's text with the word being typed replaced by the chosen address.
    static func picking(_ e: ContactBook.Entry, in text: String) -> String {
        var parts = text.components(separatedBy: CharacterSet(charactersIn: ",;")).map(\.trimmed).filter { !$0.isEmpty }
        let typing = !(text.trimmed.hasSuffix(",") || text.trimmed.hasSuffix(";"))
        if typing && !parts.isEmpty { parts.removeLast() }
        parts.append(e.email)
        return parts.joined(separator: ", ") + ", "
    }

    /// Return in the field itself (when the key did not reach the list first): the first suggestion is taken.
    /// False when there is nothing to take (Return then does what it always does).
    static func takeFirstSuggestion(_ text: Binding<String>) -> Bool {
        let token = text.wrappedValue.components(separatedBy: CharacterSet(charactersIn: ",;")).last?.trimmed ?? ""
        guard !token.isEmpty else { return false }
        let already = Set(text.wrappedValue.lowercased().components(separatedBy: CharacterSet(charactersIn: ",; <>")))
        guard let first = ContactBook.shared.search(token).first(where: {
            !already.contains($0.email.lowercased()) || $0.email.lowercased() == token.lowercased()
        }) else { return false }
        text.wrappedValue = picking(first, in: text.wrappedValue)
        return true
    }

    var body: some View {
        let list = suggestions
        if !list.isEmpty {
            let current = min(max(highlighted, 0), list.count - 1)
            VStack(spacing: 0) {
                ForEach(Array(list.enumerated()), id: \.element.id) { index, e in
                    Button { pick(e) } label: {
                        HStack(spacing: 10) {
                            Avatar(name: e.name.isEmpty ? e.email : e.name, email: e.email, size: 28)
                            VStack(alignment: .leading, spacing: 0) {
                                if !e.name.isEmpty { Text(verbatim: e.name).font(.subheadline).foregroundStyle(theme.text) }
                                Text(verbatim: e.email).font(.caption).foregroundStyle(theme.secondaryText)
                                    .environment(\.layoutDirection, .leftToRight)
                            }
                            Spacer()
                            if e.fromAddressBook { Image(systemName: "person.crop.circle").foregroundStyle(theme.secondaryText) }
                        }
                        .padding(.horizontal, 16).padding(.vertical, 7)
                        .background(index == current && HardwareKeyboard.connected ? theme.accent.opacity(0.14) : Color.clear)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider().padding(.leading, 54)
                }
            }
            .background(theme.surface)
            // Addresses are written left to right, whatever the language of the app.
            .environment(\.layoutDirection, .leftToRight)
            // With a keyboard: ↑ ↓ move through the suggestions, Return puts the marked one into the field.
            .background(SuggestionKeys(active: focused) { key in
                switch key {
                case .up: highlighted = current > 0 ? current - 1 : list.count - 1
                case .down: highlighted = current < list.count - 1 ? current + 1 : 0
                case .enter: pick(list[current]); highlighted = 0
                case .escape: break
                }
            })
            .onChange(of: currentToken) { highlighted = 0 }
        }
    }
}

/// The system contact picker, filtered to people with an e-mail address.
struct ContactPicker: UIViewControllerRepresentable {
    var onPick: ([String]) -> Void

    func makeUIViewController(context: Context) -> CNContactPickerViewController {
        let vc = CNContactPickerViewController()
        vc.delegate = context.coordinator
        vc.displayedPropertyKeys = [CNContactEmailAddressesKey]
        vc.predicateForEnablingContact = NSPredicate(format: "emailAddresses.@count > 0")
        return vc
    }

    func updateUIViewController(_ vc: CNContactPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onPick) }

    final class Coordinator: NSObject, CNContactPickerDelegate {
        let onPick: ([String]) -> Void
        init(_ onPick: @escaping ([String]) -> Void) { self.onPick = onPick }

        func contactPicker(_ picker: CNContactPickerViewController, didSelect contacts: [CNContact]) {
            onPick(contacts.compactMap { $0.emailAddresses.first?.value as String? })
        }
    }
}
