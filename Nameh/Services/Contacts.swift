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

    /// A person in the Contacts module.
    struct Person: Identifiable, Hashable {
        var id: String
        var name: String
        var organization: String
        var emails: [String]
        var phones: [String]
        /// "device", "mail" or "dav.<account id>".
        var source: String
        var display: String {
            if !name.isEmpty { return name }
            if !organization.isEmpty { return organization }
            return emails.first ?? phones.first ?? ""
        }
    }

    /// Everyone in the shown sources, by name (the same address in two sources once).
    private(set) var people: [Person] = []

    static let deviceSource = "device"
    static let mailSource = "mail"
    static func davSource(_ id: UUID) -> String { "dav.\(id.uuidString)" }

    /// Whether a source is shown (Settings › Contacts).
    func shows(_ source: String) -> Bool { !SettingsStore.shared.data.hiddenContactSources.contains(source) }

    func sourceName(_ source: String) -> String {
        switch source {
        case Self.deviceSource: return String(localized: "Contacts on this device")
        case Self.mailSource: return String(localized: "People you wrote to")
        default:
            let account = DavStore.shared.accounts.first { Self.davSource($0.id) == source }
            return account.map { $0.name.isEmpty ? $0.username : $0.name } ?? "CardDAV"
        }
    }

    func reload(context: ModelContext) {
        var map: [String: Entry] = [:]
        var found: [Person] = []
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
        if shows(Self.deviceSource), status == .authorized || status.rawValue == 4 /* limited */ {
            let keys = [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactOrganizationNameKey, CNContactEmailAddressesKey,
                        CNContactPhoneNumbersKey] as [CNKeyDescriptor]
            let request = CNContactFetchRequest(keysToFetch: keys)
            try? CNContactStore().enumerateContacts(with: request) { c, _ in
                let name = [c.givenName, c.familyName].filter { !$0.isEmpty }.joined(separator: " ")
                let emails = c.emailAddresses.map { $0.value as String }
                for address in emails {
                    add(name.isEmpty ? c.organizationName : name, address, book: true)
                }
                let phones = c.phoneNumbers.map { $0.value.stringValue }
                if !name.isEmpty || !c.organizationName.isEmpty || !emails.isEmpty {
                    found.append(Person(id: "device.\(c.identifier)", name: name, organization: c.organizationName,
                                        emails: emails, phones: phones, source: Self.deviceSource))
                }
            }
        }

        // Address books added in Nameh (CardDAV).
        for (i, c) in DavStore.shared.contacts.enumerated() {
            let source = c.accountID.map(Self.davSource) ?? "dav"
            guard source == "dav" || shows(source) else { continue }
            for address in c.emails { add(c.name.isEmpty ? c.organization : c.name, address, book: true) }
            found.append(Person(id: "\(source).\(i)", name: c.name, organization: c.organization,
                                emails: c.emails, phones: c.phones, source: source))
        }

        var wroteTo: [String: String] = [:]
        if shows(Self.mailSource) {
            var descriptor = FetchDescriptor<MailMessage>(sortBy: [SortDescriptor(\.date, order: .reverse)])
            descriptor.fetchLimit = 3000
            for m in (try? context.fetch(descriptor)) ?? [] where !SettingsStore.shared.isHidden(m) {
                add(m.fromName, m.fromAddress, book: false)
                if m.mailboxRole == MailboxRole.sent.rawValue {
                    // People the user writes to count more.
                    for to in m.toAddresses {
                        add("", to, book: false); add("", to, book: false)
                        let a = to.trimmed
                        if a.contains("@"), !a.lowercased().contains("noreply") { wroteTo[a.lowercased()] = a }
                    }
                }
            }
        }
        entries = map.values.sorted { $0.count != $1.count ? $0.count > $1.count : $0.email < $1.email }
        names = map.compactMapValues { $0.name.isEmpty ? nil : $0.name }

        // People the user wrote to, when no address book has them.
        var known = Set(found.flatMap { $0.emails.map { $0.lowercased() } })
        for (key, address) in wroteTo where !known.contains(key) {
            found.append(Person(id: "mail.\(key)", name: names[key] ?? "", organization: "", emails: [address], phones: [],
                                source: Self.mailSource))
        }
        // The same person in two address books once (this device first, then the servers).
        known = []
        var unique: [Person] = []
        for p in found {
            let keys = p.emails.map { $0.lowercased() }
            if !keys.isEmpty, keys.allSatisfy(known.contains) { continue }
            known.formUnion(keys)
            unique.append(p)
        }
        people = unique.sorted { $0.display.localizedStandardCompare($1.display) == .orderedAscending }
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

    /// The address the arrow keys are on in the list shown now (Return in the field takes it).
    static var marked: String?

    /// Return in the field itself (when the key did not reach the list first): the marked suggestion, or the first,
    /// is taken. False when there is nothing to take (Return then does what it always does).
    static func takeFirstSuggestion(_ text: Binding<String>) -> Bool {
        let token = text.wrappedValue.components(separatedBy: CharacterSet(charactersIn: ",;")).last?.trimmed ?? ""
        guard !token.isEmpty else { return false }
        let already = Set(text.wrappedValue.lowercased().components(separatedBy: CharacterSet(charactersIn: ",; <>")))
        let list = ContactBook.shared.search(token).filter {
            !already.contains($0.email.lowercased()) || $0.email.lowercased() == token.lowercased()
        }
        guard let chosen = list.first(where: { $0.email == marked }) ?? list.first else { return false }
        text.wrappedValue = picking(chosen, in: text.wrappedValue)
        marked = nil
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
                case .up:
                    let next = current > 0 ? current - 1 : list.count - 1
                    highlighted = next
                    Self.marked = list[next].email
                case .down:
                    let next = current < list.count - 1 ? current + 1 : 0
                    highlighted = next
                    Self.marked = list[next].email
                case .enter:
                    pick(list[current])
                    highlighted = 0
                    Self.marked = nil
                case .escape: break
                }
            })
            .onChange(of: currentToken) { highlighted = 0; Self.marked = nil }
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
