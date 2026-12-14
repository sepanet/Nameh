import SwiftUI
import SwiftData
import UIKit

// MARK: - The app's objects for sheets

/// The app's shared objects, for sheets and windows made outside the main view tree. On the Mac a sheet does
/// not always get them from the view that opens it, and a view that reads a missing one stops the app
/// (that was the crash on the </> button). Set once when the app's main view appears.
@MainActor
enum AppObjects {
    static var mail: MailStore?
    static var calendar: CalendarService?
}

extension View {
    /// Gives a sheet the app's shared objects by hand (see `AppObjects`).
    @MainActor @ViewBuilder
    func appObjects() -> some View {
        if let mail = AppObjects.mail, let calendar = AppObjects.calendar {
            self.environment(SettingsStore.shared)
                .environment(mail)
                .environment(calendar)
                .environment(MCPManager.shared)
        } else {
            self.environment(SettingsStore.shared)
                .environment(MCPManager.shared)
        }
    }
}

// MARK: - State

enum OnboardingPhase {
    case terms, icloud, account, tour
}

/// Where the first start stands: terms accepted, first account added, tour seen. Kept in UserDefaults on
/// this device (not in the settings, so a backup restored on a new device still shows the terms there).
@Observable
@MainActor
final class Onboarding {
    static let shared = Onboarding()

    private static let termsKey = "onboarding.termsVersion"
    private static let tourKey = "onboarding.tourDone"
    private static let skipKey = "onboarding.accountSkipped"
    private static let icloudKey = "onboarding.icloudDecided"

    private(set) var acceptedTerms = UserDefaults.standard.integer(forKey: Onboarding.termsKey)
    private(set) var tourDone = UserDefaults.standard.bool(forKey: Onboarding.tourKey)
    /// "Skip for now" on the account step: the app opens without an account (Mail then offers to add one).
    private(set) var accountSkipped = UserDefaults.standard.bool(forKey: Onboarding.skipKey)
    /// The iCloud step was answered (sync on or off); asked once, also after an update, when iCloud can be used.
    private(set) var icloudDecided = UserDefaults.standard.bool(forKey: Onboarding.icloudKey)
    /// The step of the tour on screen, if it is shown.
    var tourStep: Int?
    /// Started from Settings › Help: it can be closed at any step.
    private(set) var replaying = false
    /// The account wizard of the first start is open.
    var addingAccount = false
    /// Mac UI check only: the screen of the first start to show, whatever was done before.
    var demoPhase: OnboardingPhase?
    /// The terms or the account step cover the app: menu commands and the Mac toolbar are off.
    var coversApp = false

    var termsAccepted: Bool { acceptedTerms >= TermsOfUse.version }

    func acceptTerms() {
        acceptedTerms = TermsOfUse.version
        UserDefaults.standard.set(TermsOfUse.version, forKey: Onboarding.termsKey)
    }

    /// iCloud (Apple's service) can be used here and the user has not chosen yet.
    var icloudStepDue: Bool {
        ICloud.builtIn && !icloudDecided && CloudDrive.shared.available
    }

    func decideICloud() {
        icloudDecided = true
        UserDefaults.standard.set(true, forKey: Onboarding.icloudKey)
    }

    func skipAccount() {
        accountSkipped = true
        UserDefaults.standard.set(true, forKey: Onboarding.skipKey)
    }

    func startTour() {
        replaying = false
        tourStep = 0
    }

    /// Settings › Help › Replay the tour.
    func replayTour() {
        replaying = true
        tourStep = 0
    }

    func finishTour() {
        tourStep = nil
        replaying = false
        tourDone = true
        UserDefaults.standard.set(true, forKey: Onboarding.tourKey)
    }
}

// MARK: - The layer over the app

/// Over the whole app (RootView): the terms, then the first e-mail account, then the tour. The first time all
/// three must be gone through; later only new terms are shown, and the tour when it is replayed.
struct OnboardingLayer: View {
    /// Shows a module, as a tap on its tab (or on the Mac's rail) does.
    let select: (PhoneTab) -> Void
    /// iPhone and iPad: the modules in the tab bar, in their order (the others are under More).
    let tabBar: [PhoneTab]
    let hasMore: Bool

    @Query private var accounts: [MailAccount]
    @Environment(\.theme) private var theme

    private var onboarding: Onboarding { .shared }

    private var phase: OnboardingPhase? {
        if DemoRun.isOn { return onboarding.demoPhase }
        if !onboarding.termsAccepted { return .terms }
        if onboarding.tourStep != nil { return .tour }
        if onboarding.icloudStepDue { return .icloud }
        if !onboarding.tourDone && ((accounts.isEmpty && !onboarding.accountSkipped) || onboarding.addingAccount) { return .account }
        return nil
    }

    /// The first start: once the terms are accepted and an account is there (or skipped), the tour begins.
    private var tourIsDue: Bool {
        !DemoRun.isOn && onboarding.termsAccepted && !onboarding.icloudStepDue && !onboarding.tourDone && onboarding.tourStep == nil
            && (!accounts.isEmpty || onboarding.accountSkipped) && !onboarding.addingAccount
    }

    var body: some View {
        ZStack {
            switch phase {
            case .terms:
                TermsView(mode: .accept) {
                    withAnimation(.easeInOut(duration: 0.3)) { onboarding.acceptTerms() }
                }
                .transition(.opacity)
            case .icloud:
                ICloudStepView()
                    .transition(.opacity)
            case .account:
                AccountStepView()
                    .transition(.opacity)
            case .tour:
                TourOverlay(select: select, tabBar: tabBar, hasMore: hasMore)
                    .transition(.opacity)
            case nil:
                Color.clear
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: phase)
        .onChange(of: phase, initial: true) { _, new in
            let covers = new == .terms || new == .icloud || new == .account
            onboarding.coversApp = covers
            MacChrome.cover(covers)
            if !covers && !DemoRun.isOn { Task { await NotificationService.shared.askOnce() } }
        }
        .onChange(of: tourIsDue, initial: true) { _, due in
            if due { onboarding.startTour() }
        }
    }
}

// MARK: - Terms

/// The terms of use: to accept at the first start (and when they change), to read later in Settings › Help.
struct TermsView: View {
    enum Mode { case accept, read }
    var mode: Mode = .read
    var onAccept: () -> Void = {}

    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @Environment(\.locale) private var locale

    var body: some View {
        // Read here, so a change of the language shows at once.
        let code = settings.uiLanguageCode
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if mode == .accept { header(code) }
                    Text(verbatim: TermsOfUse.intro.resolved(code))
                        .font(.callout)
                        .foregroundStyle(theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(TermsOfUse.sections) { section in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(verbatim: section.title.resolved(code))
                                .font(.headline)
                                .foregroundStyle(theme.text)
                            Text(verbatim: section.body.resolved(code))
                                .font(.callout)
                                .foregroundStyle(theme.text)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("In effect since \(TermsOfUse.effectiveDate.formatted(Date.FormatStyle(date: .long, time: .omitted).locale(locale)))")
                            .font(.footnote)
                            .foregroundStyle(theme.secondaryText)
                        Link(destination: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!) {
                            Label("Apple’s standard licence agreement", systemImage: "arrow.up.forward.square")
                                .font(.footnote)
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            if mode == .accept { acceptBar(code) }
        }
        .background(theme.background.ignoresSafeArea())
        .navigationTitle(Text(verbatim: TermsOfUse.title.resolved(code)))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func header(_ code: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                Image(systemName: "envelope.open.fill")
                    .font(.system(size: 38))
                    .foregroundStyle(theme.accent)
                Spacer()
                LanguageMenu()
            }
            Text("Welcome to Nameh")
                .font(.largeTitle.bold())
                .foregroundStyle(theme.text)
            OnboardingProgress(step: 0)
            Text(verbatim: TermsOfUse.title.resolved(code))
                .font(.title3.weight(.semibold))
                .foregroundStyle(theme.text)
                .padding(.top, 6)
        }
        .padding(.top, Platform.isMac ? 8 : 24)
    }

    private func acceptBar(_ code: String) -> some View {
        VStack(spacing: 8) {
            Divider()
            Button(action: onAccept) {
                Text("Accept and continue")
                    .fontWeight(.semibold)
                    .frame(maxWidth: 420)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            Text(verbatim: OnboardingCopy.acceptNote.resolved(code))
                .font(.caption)
                .foregroundStyle(theme.secondaryText)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 14)
        .background(theme.background.ignoresSafeArea())
    }
}

/// The app's language, to choose before reading the terms.
private struct LanguageMenu: View {
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        @Bindable var s = settings
        Menu {
            Picker(selection: $s.data.appLanguage) {
                ForEach(AppLanguage.allCases) { lang in
                    if lang == .system { Text("System").tag(lang) } else { Text(verbatim: lang.nativeName).tag(lang) }
                }
            } label: {
                Text("Language")
            }
        } label: {
            Label {
                if settings.data.appLanguage == .system { Text("Language") } else { Text(verbatim: settings.data.appLanguage.nativeName) }
            } icon: {
                Image(systemName: "globe")
            }
            .font(.callout)
        }
        .menuStyle(.button)
        .buttonStyle(.bordered)
    }
}

/// "1 – 2 – 3" over the screens of the first start: terms, iCloud (when it can be used), account, tour.
private struct OnboardingProgress: View {
    /// 0 terms, 1 iCloud, 2 account.
    let step: Int
    @Environment(\.theme) private var theme

    var body: some View {
        let withICloud = ICloud.builtIn && CloudDrive.shared.available
        let total = withICloud ? 4 : 3
        let current = withICloud || step < 2 ? step : step - 1
        HStack(spacing: 6) {
            ForEach(0..<total, id: \.self) { i in
                Capsule()
                    .fill(i <= current ? theme.accent : theme.secondaryText.opacity(0.25))
                    .frame(width: i == current ? 28 : 14, height: 6)
            }
            Text("Step \(current + 1) of \(total)")
                .font(.caption)
                .foregroundStyle(theme.secondaryText)
                .padding(.leading, 4)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - First account

/// The first start: an e-mail account must be added before the app can be used.
struct AccountStepView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @State private var importing = false
    @State private var restoreURL: URL?

    private var adding: Binding<Bool> {
        Binding(get: { Onboarding.shared.addingAccount }, set: { Onboarding.shared.addingAccount = $0 })
    }

    var body: some View {
        let code = settings.uiLanguageCode
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top) {
                    Image(systemName: "envelope.badge.person.crop")
                        .font(.system(size: 40))
                        .foregroundStyle(theme.accent)
                    Spacer()
                    LanguageMenu()
                }
                OnboardingProgress(step: 2)
                Text(verbatim: OnboardingCopy.accountTitle.resolved(code))
                    .font(.largeTitle.bold())
                    .foregroundStyle(theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: OnboardingCopy.accountBody.resolved(code))
                    .font(.body)
                    .foregroundStyle(theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                ProviderChips()
                Button {
                    adding.wrappedValue = true
                } label: {
                    Label("Add an e-mail account", systemImage: "plus.circle.fill")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .padding(.top, 4)
                // Not required: without an account the app opens, and Mail offers to add one.
                Button {
                    withAnimation(.easeInOut(duration: 0.3)) { Onboarding.shared.skipAccount() }
                } label: {
                    Text("Skip for now")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.bordered)
                .keyboardShortcut(.cancelAction)
                // A backup from another device (or from before) brings the accounts and everything else back.
                Button {
                    importing = true
                } label: {
                    Label("Restore from a backup file…", systemImage: "arrow.counterclockwise")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.bordered)
                Label {
                    Text(verbatim: OnboardingCopy.accountNote.resolved(code))
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "lock.shield")
                }
                .font(.footnote)
                .foregroundStyle(theme.secondaryText)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, Platform.isMac ? 28 : 40)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(theme.background.ignoresSafeArea())
        .sheet(isPresented: adding) {
            AccountSetupView()
                .environment(\.theme, theme)
                .appObjects()
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .json, .item]) { result in
            if case .success(let url) = result { restoreURL = url }
        }
        .restoreFlow($restoreURL)
    }
}

// MARK: - iCloud

/// The first start (and once after the update that brought iCloud): sync with iCloud, iCloud Keychain, and a
/// backup found in iCloud Drive to restore. It is Apple's service; Nameh has no server of its own.
struct ICloudStepView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @Environment(\.locale) private var locale
    @Query private var accounts: [MailAccount]
    @State private var syncOn = true
    @State private var keychainOn = true
    @State private var searching = false
    @State private var found: BackupEntry?
    @State private var restoreURL: URL?
    @State private var importing = false

    var body: some View {
        let code = settings.uiLanguageCode
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top) {
                    Image(systemName: "lock.icloud")
                        .font(.system(size: 40))
                        .foregroundStyle(theme.accent)
                    Spacer()
                    LanguageMenu()
                }
                OnboardingProgress(step: 1)
                Text(verbatim: OnboardingCopy.icloudTitle.resolved(code))
                    .font(.largeTitle.bold())
                    .foregroundStyle(theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: ICloudCopy.apple.resolved(code))
                    .font(.body)
                    .foregroundStyle(theme.text)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(spacing: 0) {
                    Toggle(isOn: $syncOn) {
                        Label("Sync with iCloud", systemImage: "arrow.triangle.2.circlepath.icloud")
                    }
                    .padding(12)
                    Divider().padding(.leading, 12)
                    Toggle(isOn: $keychainOn) {
                        Label("Passwords and API keys in iCloud Keychain", systemImage: "key.icloud")
                    }
                    .padding(12)
                }
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 12))
                .tint(theme.accent)

                Text(verbatim: ICloudCopy.whatSyncs.resolved(code))
                    .font(.footnote)
                    .foregroundStyle(theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                backupCard(code)

                Button {
                    withAnimation(.easeInOut(duration: 0.3)) { finish() }
                } label: {
                    Text("Continue")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)

                Text(verbatim: ICloudCopy.withoutICloud.resolved(code))
                    .font(.footnote)
                    .foregroundStyle(theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, Platform.isMac ? 28 : 40)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(theme.background.ignoresSafeArea())
        .task {
            // A new device or a new installation: offer the newest backup in iCloud Drive.
            guard accounts.isEmpty else { return }
            searching = true
            found = await CloudDrive.shared.searchBackups().first
            searching = false
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .json, .item]) { result in
            if case .success(let url) = result { restoreURL = url }
        }
        .restoreFlow($restoreURL)
    }

    @ViewBuilder private func backupCard(_ code: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if searching {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Looking for backups in iCloud Drive…")
                        .font(.footnote)
                        .foregroundStyle(theme.secondaryText)
                }
            } else if let found {
                let date = found.date.map { $0.formatted(Date.FormatStyle(date: .long, time: .shortened).locale(locale)) } ?? ""
                Label {
                    Text(verbatim: OnboardingCopy.icloudFound.resolved(code).replacingOccurrences(of: "{date}", with: date))
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "externaldrive.badge.icloud")
                        .foregroundStyle(theme.accent)
                }
                .font(.callout)
                .foregroundStyle(theme.text)
                Button {
                    restoreURL = found.url
                } label: {
                    Label("Restore this backup…", systemImage: "arrow.counterclockwise.icloud")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.bordered)
            }
            Button {
                importing = true
            } label: {
                Label("Restore from a backup file…", systemImage: "arrow.counterclockwise")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.bordered)
        }
    }

    private func finish() {
        if keychainOn != Keychain.syncsWithICloud { Keychain.setSyncsWithICloud(keychainOn) }
        if syncOn != CloudSync.shared.enabled { CloudSync.shared.setEnabled(syncOn) }
        Onboarding.shared.decideICloud()
    }
}

/// The providers the wizard knows, as small labels.
private struct ProviderChips: View {
    @Environment(\.theme) private var theme
    private let names = ["Gmail", "Outlook / Microsoft 365", "iCloud", "Yahoo", "Fastmail", "IMAP", "POP3", "JMAP"]

    var body: some View {
        FlowRows(spacing: 6) {
            ForEach(names, id: \.self) { name in
                Text(verbatim: name)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(theme.text)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(theme.surface, in: Capsule())
                    .overlay(Capsule().stroke(theme.separator, lineWidth: 0.5))
            }
        }
        .environment(\.layoutDirection, .leftToRight)
    }
}

/// Lays out its children in rows, wrapping to the next row when one is full.
struct FlowRows: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                y += rowHeight + spacing
                x = 0
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                y += rowHeight + spacing
                x = bounds.minX
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - Settings › Help

/// The tour, the AI set-up guide and the terms, for later.
struct HelpRows: View {
    @Environment(\.theme) private var theme

    var body: some View {
        Button {
            Onboarding.shared.replayTour()
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Replay the tour").foregroundStyle(theme.text)
                    Text("Every part of the app, step by step")
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                }
            } icon: {
                Image(systemName: "play.circle").foregroundStyle(theme.accent)
            }
        }
        AISetupGuideLink()
        NavigationLink {
            TermsView()
        } label: {
            Label {
                Text(verbatim: TermsOfUse.title.text)
            } icon: {
                Image(systemName: "doc.text")
            }
        }
    }
}

/// Mac: Settings › Help as a page of its own.
struct HelpSettingsView: View {
    @Environment(\.theme) private var theme

    var body: some View {
        Form {
            Section {
                HelpRows()
            }
            .listRowBackground(theme.surface)

            Section {
                ForEach(PhoneTab.modules) { module in
                    Button { NotificationRouter.shared.helpModule = module } label: {
                        Label { Text(module.title).foregroundStyle(theme.text) } icon: { Image(systemName: module.icon) }
                    }
                }
            } header: {
                Text("Every part of Nameh")
            } footer: {
                Text("What each part does best, and the small things that are easy to miss. Also in the ••• menu of each part.")
            }
            .listRowBackground(theme.surface)
        }
        .themedList(theme)
        .navigationTitle("Help")
    }
}
