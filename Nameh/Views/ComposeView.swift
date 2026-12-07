import SwiftUI
import SwiftData

struct ComposeContext: Identifiable {
    let id = UUID()
    var accountID: UUID?
    var to = ""
    var cc = ""
    var bcc = ""
    var subject = ""
    var body = ""
    var inReplyTo: String?

    static func reply(to m: MailMessage, all: Bool, account: MailAccount?) -> ComposeContext {
        var c = ComposeContext()
        c.accountID = m.accountID
        c.to = m.fromAddress
        if all {
            let me = account?.email.lowercased() ?? ""
            c.cc = (m.toAddresses + m.ccAddresses)
                .filter { $0.lowercased() != me && $0.lowercased() != m.fromAddress.lowercased() }
                .joined(separator: ", ")
        }
        c.subject = m.subject.lowercased().hasPrefix("re:") ? m.subject : "Re: \(m.subject)"
        c.inReplyTo = m.messageIDHeader
        c.body = "\n\n" + quote(m)
        return c
    }

    static func forward(_ m: MailMessage, account: MailAccount?) -> ComposeContext {
        var c = ComposeContext()
        c.accountID = m.accountID
        c.subject = m.subject.lowercased().hasPrefix("fwd:") ? m.subject : "Fwd: \(m.subject)"
        c.body = "\n\n---------- " + String(localized: "Forwarded message") + " ----------\n"
            + "From: \(m.senderDisplay) <\(m.fromAddress)>\nSubject: \(m.subject)\n\n" + m.bodyText
        return c
    }

    private static func quote(_ m: MailMessage) -> String {
        let date = m.date.formatted(date: .abbreviated, time: .shortened)
        let header = String(localized: "On \(date), \(m.senderDisplay) wrote:")
        let quoted = m.bodyText.components(separatedBy: "\n").prefix(200).map { "> " + $0 }.joined(separator: "\n")
        return header + "\n" + quoted
    }
}

struct ComposeView: View {
    @State private var draft: ComposeContext
    @Query(sort: \MailAccount.sortOrder) private var accounts: [MailAccount]
    @Environment(MailStore.self) private var mail
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.layoutDirection) private var layoutDirection

    @State private var showCc = false
    @State private var sending = false
    @State private var errorText: String?
    @State private var aiBusy = false
    @State private var showAIPrompt = false
    @State private var aiPrompt = ""
    @State private var undoBody: String?
    @FocusState private var focus: Field?

    enum Field { case to, cc, bcc, subject, body }

    init(context: ComposeContext) {
        _draft = State(initialValue: context)
    }

    private var account: MailAccount? {
        accounts.first { $0.id == draft.accountID } ?? accounts.first
    }

    private var bodyDirection: LayoutDirection {
        let firstLine = draft.body.trimmed
        if firstLine.isEmpty { return layoutDirection }
        return firstLine.isRTL ? .rightToLeft : .leftToRight
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    if accounts.count > 1 {
                        row("From") {
                            Picker("From", selection: Binding(get: { account?.id }, set: { draft.accountID = $0 })) {
                                ForEach(accounts) { Text(verbatim: $0.email).tag(Optional($0.id)) }
                            }
                            .labelsHidden()
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    row("To") {
                        addressField($draft.to, .to)
                        Button { withAnimation { showCc.toggle() } } label: {
                            Image(systemName: showCc ? "chevron.up" : "chevron.down").font(.footnote)
                        }
                        .accessibilityLabel(Text("Cc and Bcc"))
                    }
                    if showCc {
                        row("Cc") { addressField($draft.cc, .cc) }
                        row("Bcc") { addressField($draft.bcc, .bcc) }
                    }
                    row("Subject") {
                        TextField("", text: $draft.subject)
                            .focused($focus, equals: .subject)
                            .environment(\.layoutDirection, draft.subject.isEmpty ? layoutDirection : (draft.subject.isRTL ? .rightToLeft : .leftToRight))
                    }
                    if aiBusy { ProgressView().padding() }
                    if let errorText {
                        Label(errorText, systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(.orange).padding()
                    }
                    TextEditor(text: $draft.body)
                        .focused($focus, equals: .body)
                        .appFont(.body)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 340)
                        .padding(.horizontal, 12)
                        .environment(\.layoutDirection, bodyDirection)
                }
            }
            .background(theme.readingBackground.ignoresSafeArea())
            .navigationTitle(draft.subject.isEmpty ? Text("New message") : Text(verbatim: draft.subject))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if sending {
                        ProgressView()
                    } else {
                        Button { Task { await send() } } label: { Image(systemName: "paperplane.fill") }
                            .disabled(draft.to.trimmed.isEmpty || account == nil)
                            .accessibilityLabel(Text("Send"))
                    }
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    aiMenu
                    Spacer()
                    if let undoBody {
                        Button { draft.body = undoBody; self.undoBody = nil } label: {
                            Label("Undo", systemImage: "arrow.uturn.backward")
                        }
                    }
                }
            }
            .alert("Write with AI", isPresented: $showAIPrompt) {
                TextField("Describe the e-mail", text: $aiPrompt)
                Button("Write") { runAI(String(localized: "Write a complete e-mail based on this description: \(aiPrompt)")) }
                Button("Cancel", role: .cancel) {}
            }
            .onAppear {
                focus = draft.to.isEmpty ? .to : .body
                if draft.body.isEmpty, let signature = account?.signature, !signature.isEmpty {
                    draft.body = "\n\n-- \n" + signature
                }
            }
        }
    }

    private var aiMenu: some View {
        Menu {
            Button { showAIPrompt = true } label: { Label("Write with AI…", systemImage: "wand.and.stars") }
            Divider()
            Button { runAI("Improve clarity and flow without changing the meaning.") } label: {
                Label("Improve writing", systemImage: "text.badge.checkmark")
            }
            Button { runAI("Fix spelling, grammar and punctuation only.") } label: {
                Label("Fix spelling & grammar", systemImage: "checkmark.seal")
            }
            Button { runAI("Make it more formal and polite.") } label: { Label("More formal", systemImage: "briefcase") }
            Button { runAI("Make it friendlier and warmer.") } label: { Label("Friendlier", systemImage: "face.smiling") }
            Button { runAI("Make it shorter and more direct.") } label: { Label("Shorter", systemImage: "arrow.down.right.and.arrow.up.left") }
            Menu {
                ForEach(translationLanguages, id: \.self) { code in
                    Button(settings.languageName(code)) { runAI("Translate the whole text into \(Prompts.languageName(code)).") }
                }
            } label: { Label("Translate to", systemImage: "translate") }
        } label: {
            Label("AI", systemImage: "sparkles")
        }
        .disabled(aiBusy)
    }

    private func row<Content: View>(_ label: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(label).foregroundStyle(theme.secondaryText).frame(minWidth: 56, alignment: .leading)
                content()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            Divider().overlay(theme.separator)
        }
    }

    private func addressField(_ text: Binding<String>, _ field: Field) -> some View {
        TextField("", text: text)
            .keyboardType(.emailAddress)
            .textContentType(.emailAddress)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .focused($focus, equals: field)
            .environment(\.layoutDirection, .leftToRight)
    }

    private func runAI(_ instruction: String) {
        let original = draft.body
        aiBusy = true
        errorText = nil
        Task {
            do {
                let result = try await AIService.shared.rewrite(original.isEmpty ? draft.subject : original, instruction: instruction)
                undoBody = original
                draft.body = result
            } catch {
                errorText = error.localizedDescription
            }
            aiBusy = false
        }
    }

    private func send() async {
        guard let account else { return }
        func list(_ s: String) -> [String] {
            s.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == " " }).map { String($0).trimmed }.filter { $0.contains("@") }
        }
        let message = OutgoingMessage(from: account.email, fromName: account.displayName,
                                      to: list(draft.to), cc: list(draft.cc), bcc: list(draft.bcc),
                                      subject: draft.subject, body: draft.body,
                                      inReplyTo: draft.inReplyTo, references: draft.inReplyTo)
        sending = true
        errorText = nil
        do {
            try await mail.send(message, accountID: account.id)
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
        sending = false
    }
}
