import SwiftUI
import UIKit

// MARK: - Language & region

enum AppLanguage: String, Codable, CaseIterable, Identifiable {
    case system, fa, en, de, fr, es
    var id: String { rawValue }

    var nativeName: String {
        switch self {
        case .system: "System"
        case .fa: "فارسی"
        case .en: "English"
        case .de: "Deutsch"
        case .fr: "Français"
        case .es: "Español"
        }
    }
    var localeIdentifier: String? {
        switch self {
        case .system: nil
        case .fa: "fa_IR"
        case .en: "en_US"
        case .de: "de_DE"
        case .fr: "fr_FR"
        case .es: "es_ES"
        }
    }
    var isRTL: Bool {
        switch self {
        case .fa: true
        case .system: AppStrings.isRTL(AppStrings.systemLanguage)
        default: false
        }
    }
}

enum CalendarSystem: String, Codable, CaseIterable, Identifiable {
    case automatic, gregorian, persian, islamic
    var id: String { rawValue }
    var identifier: Calendar.Identifier? {
        switch self {
        case .automatic: nil
        case .gregorian: .gregorian
        case .persian: .persian
        case .islamic: .islamicUmmAlQura
        }
    }
    var title: LocalizedStringKey {
        switch self {
        case .automatic: "Automatic"
        case .gregorian: "Gregorian"
        case .persian: "Persian (Solar Hijri)"
        case .islamic: "Islamic (Lunar Hijri)"
        }
    }
}

enum AppearanceMode: String, Codable, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
    var title: LocalizedStringKey {
        switch self {
        case .system: "Automatic"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}

/// How buttons in bars show themselves: icon only, words only, or both where there is room.
enum DetailStyle: String, Codable, CaseIterable, Identifiable {
    case icons, text, both
    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .icons: "Mostly icons"
        case .text: "Mostly titles"
        case .both: "Icon and title where possible"
        }
    }
}

/// Mac: the colour of the band at the top of the main window (with the search over everything).
enum MacBandColor: String, Codable, CaseIterable, Identifiable {
    // "blue" (until 15.0) was the theme colour of the default theme; it reads as the theme colour now.
    case accent, graphite, plain
    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .accent: "Theme colour"
        case .graphite: "Graphite"
        case .plain: "Like the window"
        }
    }
}

/// How the mail list shows the day of an e-mail.
enum ListDateStyle: String, Codable, CaseIterable, Identifiable {
    /// Today's time, then Yesterday and weekday names for the last week, then the date (like Apple Mail).
    case smart
    /// Today's time, day and month this year, the numeric date before that (like Gmail).
    case compact
    /// Always the numeric date: 12/03/2026.
    case numeric
    /// Always the date with the month's name: 12 Mar 2026.
    case medium
    /// Weekday and date: Fri, 12 Mar 2026.
    case weekday
    /// How long ago: 5 min. ago, yesterday, 3 days ago; then the date.
    case relative
    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .smart: "Smart (Today, Yesterday, weekday)"
        case .compact: "Short (day and month)"
        case .numeric: "Date (numbers)"
        case .medium: "Date (month name)"
        case .weekday: "Weekday and date"
        case .relative: "How long ago"
        }
    }
}

/// When the mail list shows the time of an e-mail.
enum ListTimeShown: String, Codable, CaseIterable, Identifiable {
    /// Only for today's e-mails, in place of the date.
    case today
    /// After the date of every e-mail.
    case always
    case never
    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .today: "Today's e-mails only"
        case .always: "Always, after the date"
        case .never: "Never"
        }
    }
}

/// 12- or 24-hour clock.
enum ClockStyle: String, Codable, CaseIterable, Identifiable {
    case system, h24, h12
    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .system: "Like the system"
        case .h24: "24-hour (14:30)"
        case .h12: "12-hour (2:30 PM)"
        }
    }
}

/// Where an open e-mail goes after it is deleted, archived or moved.
enum AfterRemoval: String, Codable, CaseIterable, Identifiable {
    case previous, next, list
    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .previous: "Previous e-mail"
        case .next: "Next e-mail"
        case .list: "Back to the list"
        }
    }
}

// MARK: - Reading

enum ReadingFont: String, Codable, CaseIterable, Identifiable {
    case system, rounded, serif, vazirmatn, atkinson, openDyslexic
    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .system: "System"
        case .rounded: "Rounded"
        case .serif: "Serif"
        case .vazirmatn: "Vazirmatn"
        case .atkinson: "Atkinson Hyperlegible"
        case .openDyslexic: "OpenDyslexic"
        }
    }
    private var regularName: String? {
        switch self {
        case .vazirmatn: "Vazirmatn-Regular"
        case .atkinson: "AtkinsonHyperlegible-Regular"
        case .openDyslexic: "OpenDyslexic-Regular"
        default: nil
        }
    }
    private var boldName: String? {
        switch self {
        case .vazirmatn: "Vazirmatn-Bold"
        case .atkinson: "AtkinsonHyperlegible-Bold"
        case .openDyslexic: "OpenDyslexic-Bold"
        default: nil
        }
    }
    /// Font file bundled in Resources/Fonts (used by the HTML renderer via @font-face).
    var fileName: String? {
        switch self {
        case .vazirmatn: "Vazirmatn-Regular.ttf"
        case .atkinson: "AtkinsonHyperlegible-Regular.ttf"
        case .openDyslexic: "OpenDyslexic-Regular.otf"
        default: nil
        }
    }
    var cssFamily: String {
        switch self {
        case .system: "-apple-system, system-ui, sans-serif"
        case .rounded: "ui-rounded, -apple-system, sans-serif"
        case .serif: "ui-serif, 'New York', Georgia, serif"
        case .vazirmatn: "'Vazirmatn', -apple-system, sans-serif"
        case .atkinson: "'Atkinson Hyperlegible', -apple-system, sans-serif"
        case .openDyslexic: "'OpenDyslexic', -apple-system, sans-serif"
        }
    }
    var isInstalled: Bool { regularName.map { UIFont(name: $0, size: 12) != nil } ?? true }

    func uiFont(size: CGFloat, bold: Bool = false) -> UIFont {
        let system = UIFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
        switch self {
        case .system:
            return system
        case .rounded, .serif:
            guard let d = system.fontDescriptor.withDesign(self == .rounded ? .rounded : .serif) else { return system }
            return UIFont(descriptor: d, size: size)
        default:
            let name = bold ? boldName : regularName
            return name.flatMap { UIFont(name: $0, size: size) } ?? system
        }
    }

    func font(_ style: Font.TextStyle, weight: Font.Weight) -> Font {
        switch self {
        case .system: return .system(style, weight: weight)
        case .rounded: return .system(style, design: .rounded, weight: weight)
        case .serif: return .system(style, design: .serif, weight: weight)
        default:
            let name = (weight == .bold || weight == .semibold || weight == .heavy) ? (boldName ?? regularName!) : regularName!
            return .custom(name, size: style.baseSize, relativeTo: style)
        }
    }
}

extension Font.TextStyle {
    var baseSize: CGFloat {
        switch self {
        case .largeTitle: 34
        case .title: 28
        case .title2: 22
        case .title3: 20
        case .headline, .body: 17
        case .callout: 16
        case .subheadline: 15
        case .footnote: 13
        case .caption: 12
        case .caption2: 11
        @unknown default: 17
        }
    }
}

struct ReadingSettings: Codable, Equatable {
    var font: ReadingFont = .system
    /// Multiplier applied on top of Dynamic Type.
    var textScale: Double = 1.0
    var lineSpacing: Double = 1.35
    /// em. Never applied to Persian/Arabic paragraphs: tracking breaks cursive joining.
    var letterSpacing: Double = 0
    /// em, added to every space.
    var wordSpacing: Double = 0
    /// em, space after each paragraph.
    var paragraphSpacing: Double = 0.5
    /// points; long lines are hard to track for dyslexic readers.
    var maxLineWidth: Double = 700
    var readingRuler = false
    var boldWordStarts = false
    var alwaysReadingMode = false
    var overrideEmailFonts = true
    var forceThemeColors = false
    /// Ignores the small font sizes many HTML e-mails set, so all text reads at the app's size.
    var evenTextSize = true

    static let standard = ReadingSettings()
    static let dyslexiaFriendly = ReadingSettings(font: .openDyslexic, textScale: 1.15, lineSpacing: 1.75,
                                                  letterSpacing: 0.05, wordSpacing: 0.3, paragraphSpacing: 1.0,
                                                  maxLineWidth: 560, readingRuler: true, boldWordStarts: false,
                                                  alwaysReadingMode: true, overrideEmailFonts: true, forceThemeColors: true)
    static let lowVision = ReadingSettings(font: .atkinson, textScale: 1.6, lineSpacing: 1.5,
                                           letterSpacing: 0.02, wordSpacing: 0.15, paragraphSpacing: 0.9,
                                           maxLineWidth: 900, readingRuler: false, boldWordStarts: false,
                                           alwaysReadingMode: true, overrideEmailFonts: true, forceThemeColors: true)
}

/// Reads whatever it can, so a new reading option never resets the others.
extension ReadingSettings {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var d = ReadingSettings()
        d.font = c.value(.font) ?? d.font
        d.textScale = c.value(.textScale) ?? d.textScale
        d.lineSpacing = c.value(.lineSpacing) ?? d.lineSpacing
        d.letterSpacing = c.value(.letterSpacing) ?? d.letterSpacing
        d.wordSpacing = c.value(.wordSpacing) ?? d.wordSpacing
        d.paragraphSpacing = c.value(.paragraphSpacing) ?? d.paragraphSpacing
        d.maxLineWidth = c.value(.maxLineWidth) ?? d.maxLineWidth
        d.readingRuler = c.value(.readingRuler) ?? d.readingRuler
        d.boldWordStarts = c.value(.boldWordStarts) ?? d.boldWordStarts
        d.alwaysReadingMode = c.value(.alwaysReadingMode) ?? d.alwaysReadingMode
        d.overrideEmailFonts = c.value(.overrideEmailFonts) ?? d.overrideEmailFonts
        d.forceThemeColors = c.value(.forceThemeColors) ?? d.forceThemeColors
        d.evenTextSize = c.value(.evenTextSize) ?? d.evenTextSize
        self = d
    }
}

// MARK: - Persisted settings

struct SettingsData: Codable, Equatable {
    var appLanguage: AppLanguage = .system
    var calendarSystem: CalendarSystem = .automatic
    var appearance: AppearanceMode = .system
    var lightThemeID: String = Theme.paper.id
    var darkThemeID: String = Theme.midnight.id
    var customThemes: [Theme] = []
    var reading = ReadingSettings()
    var useReadingFontInUI = false

    var translators: [TranslatorConfig] = TranslatorConfig.defaults
    var defaultTranslatorID: UUID?
    var translationTarget: String = "fa"
    var offerTranslation = true

    var aiProviders: [AIProviderConfig] = []
    var defaultAIProviderID: UUID?
    var mcpServers: [MCPServerConfig] = []
    var useMCPInAssistant = true

    var dictionarySources: [DictionarySource] = DictionarySource.defaults
    /// Default dictionaries already offered to this user, so new ones are added once and removed ones stay removed.
    var seenDictionaryDefaults: [String] = DictionarySource.defaults.map(\.urlTemplate)
    var listGroupBy: ListGrouping = .date
    var listConversations = true
    var listFilter: ListFilter = .all
    var listPreviewLines = 2
    /// Accounts and folders ("accountID|mailboxID") left out of lists, search and the assistant.
    var hiddenAccounts: [UUID] = []
    /// The day the week starts with: 1 Sunday … 7 Saturday, 0 as usual for the language.
    var firstWeekday = 0
    /// What "Recent e-mails" shows.
    var recentMail = RecentMailRules()
    /// Buttons at the top of an open e-mail, in order.
    var messageToolbar: [MessageAction] = [.readAloud, .readingMode, .flag, .comments, .task, .report]
    var hiddenMailboxes: [String] = []
    var loadRemoteImages = false
    var syncTasksToReminders = false
    var taskCategories: [String] = [
        String(app: "Work"), String(app: "Personal"), String(app: "Follow up"),
        String(app: "Waiting for"), String(app: "Read later"),
    ]
    var speechRate: Double = 0.48
    /// Persian, Arabic, Urdu and Pashto voices speak much slower, so they get their own rate.
    var speechRateRTL: Double = 0.65
    var speechEngine: SpeechEngine = .automatic
    /// "auto" or a language code that every text is read in.
    var speechLanguage = "auto"
    var azureSpeechRegion = ""

    var notifications = NotificationSettings()
    /// Calendars (CalDAV) and address books (CardDAV) added in Nameh.
    var davAccounts: [DavAccount] = []
    /// Push relay server for instant new-mail notifications (empty = off).
    var pushServerURL = ""
    var autoBackup: AutoBackupInterval = .weekly

    /// Ready-made signatures the user can insert while writing.
    var signatures: [Signature] = []
    /// Added automatically to new messages when the account has no signature of its own.
    var defaultSignatureID: UUID?
    var signatureInReplies = true
    /// Tags (labels) that can be put on e-mails; stored on the mail server.
    var mailTags: [MailTag] = MailTag.defaults
    /// Seconds to undo a delete, archive or move (0 = at once).
    var undoSeconds = 5
    /// Seconds a sent message waits so it can be taken back (0 = send at once).
    var sendDelay = 5
    /// Small floating bar inside an open e-mail.
    var floatingToolbar: [MessageAction] = [.previous, .translate, .readAloud, .next]
    var showFloatingToolbar = true
    /// Buttons at the bottom of an open e-mail (the ••• menu is always last).
    var bottomToolbar: [MessageAction] = [.reply, .translate, .ai]
    /// Senders whose e-mails always load remote images (lowercased addresses).
    var trustedImageSenders: [String] = []
    /// Message list.
    var showTagsInList = true
    var unreadMark: UnreadMark = .dot
    /// Gestures in an open e-mail or note.
    var swipeBetweenMessages = true
    var reverseSwipe = false
    var detailStyle: DetailStyle = .icons
    var afterRemoval: AfterRemoval = .previous
    var pullDownToClose = true
    /// iPhone: keep the app's tab bar visible while an e-mail is open.
    var tabBarInMessage = true

    // "About me" for the AI: who the user is and what matters to them.
    var profileAboutMe = ""
    var profileTasks = ""
    var profileSummaries = ""
    var profileWriting = ""
    /// Days a deleted note stays in Recently deleted.
    var noteTrashDays = 30
    /// Folders for notes, in the user's order.
    var noteFolders: [String] = []
    /// Mail sidebar: show the Tags section.
    var showTagsInSidebar = true
    /// Mail accounts whose e-mails the AI may not read.
    var aiBlockedAccounts: [UUID] = []

    /// Reports (journal).
    var journalCategories: [JournalCategory] = JournalCategory.defaults
    /// The tag new report entries get unless another is chosen (Settings › Reports); nil: the first.
    var journalDefaultCategory: UUID?
    /// 17.0 renamed the grey "Default" tag to "Other" once.
    var journalTags17 = false
    var journalAIInsights = true
    var journalAIParse = true

    /// AI memory: what the AI knows about the user, and task suggestions.
    var memoryEnabled = false
    /// Hours between reviews; 0 = only when the app opens.
    var memoryIntervalHours = 4
    var memoryNotify = true
    var memoryUseMail = true
    var memoryUseCalendar = true
    var memoryUseNotes = true
    var memoryUseTasks = true
    /// Task list: more important tasks larger and bold, less important ones smaller. 0 off, 1 long lists, 2 always.
    var tasksSizeByImportance = 0
    /// Tab bar (iPhone and iPad): the modules in their order, and those taken out of the bar (they stay under More).
    var tabBarOrder: [String] = PhoneTab.modules.map(\.rawValue)
    var tabBarHidden: [String] = []
    /// The module the app opens with (a PhoneTab raw value).
    var startModule = "mail"

    /// Floating bars in Tasks and Reports (ids of TaskBarAction / ReportBarAction).
    var tasksBar: [String] = ["add", "search", "suggest"]
    var showTasksBar = true
    var reportsBar: [String] = ["add", "timer", "search"]
    var showReportsBar = true
    /// Mac: the toolbar of an e-mail opened in a window of its own.
    var macMessageBar: [MessageAction] = [.reply, .replyAll, .forward, .archive, .delete, .move, .flag, .summarize, .ai, .translate, .task, .report]
    /// Mac: the modules in the side rail, in their order (the ones left out are not shown).
    var macRail: [String] = PhoneTab.modules.map(\.rawValue)
    /// Mac: the rail on the right side of the window instead of the left.
    var macRailOnRight = false
    /// Mac: the rail's buttons start at the bottom and go up.
    var macRailFromBottom = false
    /// Mac: titles under the rail's icons.
    var macRailTitles = true
    /// Version 10 put "Add to tasks" and "Add to report" into the e-mail bar once.
    var addedTaskReportButtons = true
    /// Buttons in the Mac window toolbar per module (ids, see MacToolbar), empty = the default set.
    var macToolbars: [String: [String]] = [:]
    /// A finished task is logged in Reports as well.
    var finishedTasksToReports = false
    /// AI per section.
    var aiInMail = true
    var aiInTasks = true
    var aiInReports = true
    var aiInCalendar = true
    var aiInNotes = true
    /// Language of AI summaries ("" = the app's language).
    var summaryLanguage = ""
    /// Language of the AI's word explanations in the dictionary ("" = the app's language).
    var dictionaryLanguage = ""
    /// Language of the AI's task suggestions and of the descriptions it writes for tasks and reports ("" = the app's language).
    var workLanguage = ""
    /// Calendars not shown in the calendar (like the Calendars list of Apple's Calendar): EventKit calendar ids, and
    /// "dav:account|name" for calendars added in Nameh.
    var hiddenCalendars: [String] = []
    /// Mac: the colour of the band at the top of the window.
    var macBandColor: MacBandColor = .accent
    /// The mail list's date and time (Settings › Language & region).
    var listDateStyle: ListDateStyle = .smart
    var listTimeShown: ListTimeShown = .today
    var clockStyle: ClockStyle = .system
    /// Microphone in text fields.
    var dictationEnabled = true
    /// Languages the iPhone cannot recognise are sent to an AI speech service.
    var dictationUseAI = true
    /// Every language goes to the AI speech service, also those the device recognises itself (better quality).
    var dictationAlwaysAI = false
    /// Accounts whose "password not accepted" window is not shown at start any more (the user ticked it off).
    var signInAlertMuted: [UUID] = []
    /// Notes (Settings › Notes): how text is written unless a note has a style of its own.
    var noteFont: ComposeFont = .system
    /// The font for Persian and Arabic letters in notes.
    var notePersianFont: ComposeFont = .vazirmatn
    var noteFontSize: Double = 17
    /// Line height as a multiple of the font's (1 = tight).
    var noteLineSpacing: Double = 1.2
    var noteDirection: NoteDirection = .automatic
    /// Notes: the ready-made looks above the formatting bar, in the user's order.
    var noteTemplates: [NoteTemplate] = NoteTemplate.defaults
    /// Contacts: sources that are not shown ("device", "mail", "dav.<account id>"); shown in Contacts and in suggestions.
    var hiddenContactSources: [String] = []
    /// The Contacts module (15.0) was put into the side rail once.
    var contactsInRail = false
    /// Locked notes: the salt and a check value of the notes password (the password itself is never stored here).
    var noteLockSalt = ""
    var noteLockCheck = ""
    /// Open locked notes with Face ID or Touch ID on this device.
    var noteLockBiometrics = true
    /// New e-mails are sent from this account (its ID); "ask" asks every time; empty: the first account.
    var defaultSendAccount = ""
    /// Accepted invitations go into this calendar (EventKit identifier); empty: asks every time.
    var invitationCalendarID = ""
    /// Folder list: the combined mailboxes taken out of Favourites ("allInboxes", "recent", "flagged").
    var sidebarHiddenSmart: [String] = []
    /// Folder list: folders put into Favourites, as "account ID|folder ID", in the user's order.
    var sidebarFavorites: [String] = []

    var googleClientID = ""
    var microsoftClientID = ""
    var microsoftRedirectURI = "nameh://oauth"
}

/// Reads whatever it can, so adding a setting in a new version never resets the user's settings.
extension SettingsData {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var d = SettingsData()
        d.appLanguage = c.value(.appLanguage) ?? d.appLanguage
        d.calendarSystem = c.value(.calendarSystem) ?? d.calendarSystem
        d.appearance = c.value(.appearance) ?? d.appearance
        d.lightThemeID = c.value(.lightThemeID) ?? d.lightThemeID
        d.darkThemeID = c.value(.darkThemeID) ?? d.darkThemeID
        d.customThemes = c.value(.customThemes) ?? d.customThemes
        d.reading = c.value(.reading) ?? d.reading
        d.useReadingFontInUI = c.value(.useReadingFontInUI) ?? d.useReadingFontInUI
        d.translators = c.value(.translators) ?? d.translators
        d.defaultTranslatorID = c.value(.defaultTranslatorID) ?? d.defaultTranslatorID
        d.translationTarget = c.value(.translationTarget) ?? d.translationTarget
        d.offerTranslation = c.value(.offerTranslation) ?? d.offerTranslation
        d.aiProviders = c.value(.aiProviders) ?? d.aiProviders
        d.defaultAIProviderID = c.value(.defaultAIProviderID) ?? d.defaultAIProviderID
        d.mcpServers = c.value(.mcpServers) ?? d.mcpServers
        d.useMCPInAssistant = c.value(.useMCPInAssistant) ?? d.useMCPInAssistant
        d.dictionarySources = c.value(.dictionarySources) ?? d.dictionarySources
        d.seenDictionaryDefaults = c.value(.seenDictionaryDefaults)
            ?? DictionarySource.defaults.map(\.urlTemplate).filter { !DictionarySource.addedLater.contains($0) }
        DictionarySource.addNewDefaults(to: &d.dictionarySources, seen: &d.seenDictionaryDefaults)
        d.listGroupBy = c.value(.listGroupBy) ?? d.listGroupBy
        d.listConversations = c.value(.listConversations) ?? d.listConversations
        d.listFilter = c.value(.listFilter) ?? d.listFilter
        d.listPreviewLines = c.value(.listPreviewLines) ?? d.listPreviewLines
        d.hiddenAccounts = c.value(.hiddenAccounts) ?? d.hiddenAccounts
        d.messageToolbar = c.value(.messageToolbar) ?? d.messageToolbar
        d.hiddenMailboxes = c.value(.hiddenMailboxes) ?? d.hiddenMailboxes
        d.loadRemoteImages = c.value(.loadRemoteImages) ?? d.loadRemoteImages
        d.syncTasksToReminders = c.value(.syncTasksToReminders) ?? d.syncTasksToReminders
        d.taskCategories = c.value(.taskCategories) ?? d.taskCategories
        d.speechRate = c.value(.speechRate) ?? d.speechRate
        d.speechRateRTL = c.value(.speechRateRTL) ?? min(1.4, d.speechRate + 0.17)
        d.speechEngine = c.value(.speechEngine) ?? d.speechEngine
        d.speechLanguage = c.value(.speechLanguage) ?? d.speechLanguage
        d.azureSpeechRegion = c.value(.azureSpeechRegion) ?? d.azureSpeechRegion
        d.notifications = c.value(.notifications) ?? d.notifications
        d.davAccounts = c.value(.davAccounts) ?? d.davAccounts
        d.pushServerURL = c.value(.pushServerURL) ?? d.pushServerURL
        d.autoBackup = c.value(.autoBackup) ?? d.autoBackup
        d.signatures = c.value(.signatures) ?? d.signatures
        d.defaultSignatureID = c.value(.defaultSignatureID) ?? d.defaultSignatureID
        d.signatureInReplies = c.value(.signatureInReplies) ?? d.signatureInReplies
        d.mailTags = c.value(.mailTags) ?? d.mailTags
        d.undoSeconds = c.value(.undoSeconds) ?? d.undoSeconds
        d.sendDelay = c.value(.sendDelay) ?? d.sendDelay
        d.floatingToolbar = c.value(.floatingToolbar) ?? d.floatingToolbar
        d.showFloatingToolbar = c.value(.showFloatingToolbar) ?? d.showFloatingToolbar
        d.bottomToolbar = c.value(.bottomToolbar) ?? d.bottomToolbar
        d.trustedImageSenders = c.value(.trustedImageSenders) ?? d.trustedImageSenders
        d.showTagsInList = c.value(.showTagsInList) ?? d.showTagsInList
        d.unreadMark = c.value(.unreadMark) ?? d.unreadMark
        d.swipeBetweenMessages = c.value(.swipeBetweenMessages) ?? d.swipeBetweenMessages
        d.reverseSwipe = c.value(.reverseSwipe) ?? d.reverseSwipe
        d.detailStyle = c.value(.detailStyle) ?? d.detailStyle
        d.afterRemoval = c.value(.afterRemoval) ?? d.afterRemoval
        d.pullDownToClose = c.value(.pullDownToClose) ?? d.pullDownToClose
        d.tabBarInMessage = c.value(.tabBarInMessage) ?? d.tabBarInMessage
        d.profileAboutMe = c.value(.profileAboutMe) ?? d.profileAboutMe
        d.profileTasks = c.value(.profileTasks) ?? d.profileTasks
        d.profileSummaries = c.value(.profileSummaries) ?? d.profileSummaries
        d.profileWriting = c.value(.profileWriting) ?? d.profileWriting
        d.noteTrashDays = c.value(.noteTrashDays) ?? d.noteTrashDays
        d.aiBlockedAccounts = c.value(.aiBlockedAccounts) ?? d.aiBlockedAccounts
        d.noteFolders = c.value(.noteFolders) ?? d.noteFolders
        d.showTagsInSidebar = c.value(.showTagsInSidebar) ?? d.showTagsInSidebar
        d.journalCategories = c.value(.journalCategories) ?? d.journalCategories
        d.journalDefaultCategory = c.value(.journalDefaultCategory) ?? d.journalDefaultCategory
        d.journalTags17 = c.value(.journalTags17) ?? d.journalTags17
        if !d.journalTags17 {
            // Three tags for a start: Work, Personal and Other. The old grey "Default" is "Other" now (same tag,
            // so entries keep it), and Work becomes the one new entries get.
            for i in d.journalCategories.indices where d.journalCategories[i].kind == .other
                && d.journalCategories[i].name == String(app: "Default") {
                d.journalCategories[i].name = String(app: "Other")
            }
            if d.journalDefaultCategory == nil {
                d.journalDefaultCategory = d.journalCategories.first { $0.kind == .work }?.id
            }
            d.journalTags17 = true
        }
        d.journalAIInsights = c.value(.journalAIInsights) ?? d.journalAIInsights
        d.journalAIParse = c.value(.journalAIParse) ?? d.journalAIParse
        d.memoryEnabled = c.value(.memoryEnabled) ?? d.memoryEnabled
        d.memoryIntervalHours = c.value(.memoryIntervalHours) ?? d.memoryIntervalHours
        d.memoryNotify = c.value(.memoryNotify) ?? d.memoryNotify
        d.memoryUseMail = c.value(.memoryUseMail) ?? d.memoryUseMail
        d.memoryUseCalendar = c.value(.memoryUseCalendar) ?? d.memoryUseCalendar
        d.memoryUseNotes = c.value(.memoryUseNotes) ?? d.memoryUseNotes
        d.memoryUseTasks = c.value(.memoryUseTasks) ?? d.memoryUseTasks
        d.tasksSizeByImportance = c.value(.tasksSizeByImportance) ?? d.tasksSizeByImportance
        d.tabBarOrder = c.value(.tabBarOrder) ?? d.tabBarOrder
        d.tabBarHidden = c.value(.tabBarHidden) ?? d.tabBarHidden
        d.startModule = c.value(.startModule) ?? d.startModule
        d.tasksBar = c.value(.tasksBar) ?? d.tasksBar
        d.showTasksBar = c.value(.showTasksBar) ?? d.showTasksBar
        d.reportsBar = c.value(.reportsBar) ?? d.reportsBar
        d.showReportsBar = c.value(.showReportsBar) ?? d.showReportsBar
        d.macMessageBar = c.value(.macMessageBar) ?? d.macMessageBar
        d.macToolbars = c.value(.macToolbars) ?? d.macToolbars
        d.macRail = c.value(.macRail) ?? d.macRail
        d.macRailOnRight = c.value(.macRailOnRight) ?? d.macRailOnRight
        d.macRailFromBottom = c.value(.macRailFromBottom) ?? d.macRailFromBottom
        d.macRailTitles = c.value(.macRailTitles) ?? d.macRailTitles
        d.addedTaskReportButtons = c.value(.addedTaskReportButtons) ?? false
        if !d.addedTaskReportButtons {
            for action in [MessageAction.task, .report] where !d.messageToolbar.contains(action) { d.messageToolbar.append(action) }
            d.addedTaskReportButtons = true
        }
        d.finishedTasksToReports = c.value(.finishedTasksToReports) ?? d.finishedTasksToReports
        d.aiInMail = c.value(.aiInMail) ?? d.aiInMail
        d.aiInTasks = c.value(.aiInTasks) ?? d.aiInTasks
        d.aiInReports = c.value(.aiInReports) ?? d.aiInReports
        d.aiInCalendar = c.value(.aiInCalendar) ?? d.aiInCalendar
        d.aiInNotes = c.value(.aiInNotes) ?? d.aiInNotes
        d.summaryLanguage = c.value(.summaryLanguage) ?? d.summaryLanguage
        d.dictionaryLanguage = c.value(.dictionaryLanguage) ?? d.dictionaryLanguage
        d.workLanguage = c.value(.workLanguage) ?? d.workLanguage
        d.hiddenCalendars = c.value(.hiddenCalendars) ?? d.hiddenCalendars
        d.macBandColor = c.value(.macBandColor) ?? d.macBandColor
        d.listDateStyle = c.value(.listDateStyle) ?? d.listDateStyle
        d.listTimeShown = c.value(.listTimeShown) ?? d.listTimeShown
        d.clockStyle = c.value(.clockStyle) ?? d.clockStyle
        d.dictationEnabled = c.value(.dictationEnabled) ?? d.dictationEnabled
        d.dictationUseAI = c.value(.dictationUseAI) ?? d.dictationUseAI
        d.dictationAlwaysAI = c.value(.dictationAlwaysAI) ?? d.dictationAlwaysAI
        d.signInAlertMuted = c.value(.signInAlertMuted) ?? d.signInAlertMuted
        d.noteFont = c.value(.noteFont) ?? d.noteFont
        d.notePersianFont = c.value(.notePersianFont) ?? d.notePersianFont
        d.noteFontSize = c.value(.noteFontSize) ?? d.noteFontSize
        d.noteLineSpacing = c.value(.noteLineSpacing) ?? d.noteLineSpacing
        d.noteDirection = c.value(.noteDirection) ?? d.noteDirection
        d.noteTemplates = c.value(.noteTemplates) ?? d.noteTemplates
        d.noteLockSalt = c.value(.noteLockSalt) ?? d.noteLockSalt
        d.noteLockCheck = c.value(.noteLockCheck) ?? d.noteLockCheck
        d.noteLockBiometrics = c.value(.noteLockBiometrics) ?? d.noteLockBiometrics
        d.defaultSendAccount = c.value(.defaultSendAccount) ?? d.defaultSendAccount
        d.recentMail = c.value(.recentMail) ?? d.recentMail
        d.firstWeekday = c.value(.firstWeekday).map { (0...7).contains($0) ? $0 : 0 } ?? d.firstWeekday
        d.invitationCalendarID = c.value(.invitationCalendarID) ?? d.invitationCalendarID
        d.sidebarHiddenSmart = c.value(.sidebarHiddenSmart) ?? d.sidebarHiddenSmart
        d.sidebarFavorites = c.value(.sidebarFavorites) ?? d.sidebarFavorites
        d.hiddenContactSources = c.value(.hiddenContactSources) ?? d.hiddenContactSources
        d.contactsInRail = c.value(.contactsInRail) ?? d.contactsInRail
        // Contacts came in 15.0: it joins the side rail once, after the calendar (it can be taken out again).
        if !d.contactsInRail {
            if !d.macRail.contains(PhoneTab.contacts.rawValue) {
                let at = d.macRail.firstIndex(of: PhoneTab.calendar.rawValue).map { $0 + 1 } ?? min(1, d.macRail.count)
                d.macRail.insert(PhoneTab.contacts.rawValue, at: at)
            }
            d.contactsInRail = true
        }
        d.googleClientID = c.value(.googleClientID) ?? d.googleClientID
        d.microsoftClientID = c.value(.microsoftClientID) ?? d.microsoftClientID
        d.microsoftRedirectURI = c.value(.microsoftRedirectURI) ?? d.microsoftRedirectURI
        self = d
    }
}

extension KeyedDecodingContainer {
    func value<T: Decodable>(_ key: Key) -> T? {
        (try? decodeIfPresent(T.self, forKey: key)) ?? nil
    }
}

@Observable
final class SettingsStore {
    static let shared = SettingsStore()
    private static let storageKey = "nameh.settings.v1"

    var data: SettingsData {
        didSet { save() }
    }

    private init() {
        if let raw = UserDefaults.standard.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode(SettingsData.self, from: raw) {
            data = decoded
        } else {
            data = SettingsData()
        }
        applyBundleLanguage()
    }

    private func save() {
        if let raw = try? JSONEncoder().encode(data) {
            UserDefaults.standard.set(raw, forKey: Self.storageKey)
        }
        applyBundleLanguage()
        Task { @MainActor in CloudSync.shared.noteLocalChange([.settings]) }
    }

    /// The app was started with a pinned language: the system's own locale is that language's until the next launch.
    @ObservationIgnored private let startedPinned = AppStrings.atLaunch.pinned

    /// The language the app's texts are in (`uiLanguageCode` can be one the app has no texts for).
    private var textLanguage: String {
        data.appLanguage == .system ? AppStrings.systemLanguage : data.appLanguage.rawValue
    }

    /// The texts made in code change at once (`String(app:)`). Pinning AppleLanguages makes the system's own texts (the
    /// edit menu, the event editor, permission questions) follow from the next launch on.
    func applyBundleLanguage() {
        let key = "AppleLanguages"
        if data.appLanguage == .system {
            if UserDefaults.standard.object(forKey: "nameh.pinnedLanguage") != nil {
                UserDefaults.standard.removeObject(forKey: key)
                UserDefaults.standard.removeObject(forKey: "nameh.pinnedLanguage")
            }
        } else if UserDefaults.standard.string(forKey: "nameh.pinnedLanguage") != data.appLanguage.rawValue {
            UserDefaults.standard.set([data.appLanguage.rawValue], forKey: key)
            UserDefaults.standard.set(data.appLanguage.rawValue, forKey: "nameh.pinnedLanguage")
        }
        let (old, new) = (AppStrings.language, textLanguage)
        let locale = self.locale
        guard old != new || AppStrings.now.locale != locale else { return }
        AppStrings.use(new, locale: locale)
        guard old != new, Thread.isMainThread else { return }
        MainActor.assumeIsolated { NamehApp.styleNavigationTitles(language: new) }
        // Not at the start: only a change of the language renames what came with the app.
        if !old.isEmpty { Task { @MainActor in self.renameDefaults(from: old, to: new) } }
    }

    /// The report categories and e-mail tags that came with the app were named in the language of that day. Those the
    /// user did not rename get their name in the new language.
    @MainActor private func renameDefaults(from old: String, to new: String) {
        let (before, after) = (AppStrings.bundle(old), AppStrings.bundle(new))
        func names(_ keys: [String]) -> [String: String] {
            Dictionary(keys.map { (before.localizedString(forKey: $0, value: $0, table: nil),
                                   after.localizedString(forKey: $0, value: $0, table: nil)) }, uniquingKeysWith: { a, _ in a })
        }
        var d = data
        let categories = names(["Work", "Personal", "Other"])
        for i in d.journalCategories.indices {
            if let name = categories[d.journalCategories[i].name] { d.journalCategories[i].name = name }
        }
        // With Gmail and Outlook a tag's name is the label on the server: it stays.
        let byName = AppObjects.mail?.accounts().contains { [.gmail, .microsoft].contains($0.kind) } ?? true
        if !byName {
            let tags = names(["Important", "Work", "Personal", "To do", "Later"])
            for i in d.mailTags.indices where d.mailTags[i].keyword.hasPrefix("$label") {
                if let name = tags[d.mailTags[i].name] { d.mailTags[i].name = name }
            }
        }
        if d.journalCategories != data.journalCategories || d.mailTags != data.mailTags { data = d }
    }

    // MARK: Derived values

    var allThemes: [Theme] { Theme.builtIns + data.customThemes }

    func theme(for scheme: ColorScheme) -> Theme {
        let id = scheme == .dark ? data.darkThemeID : data.lightThemeID
        return allThemes.first { $0.id == id } ?? (scheme == .dark ? .midnight : .paper)
    }

    var locale: Locale { localeAndCalendar().locale }

    var calendar: Calendar { localeAndCalendar().calendar }

    /// The size of a file in the app's language ("120 KB").
    func sizeText(_ bytes: Int) -> String { Int64(bytes).formatted(.byteCount(style: .file).locale(locale)) }

    /// Building a Locale is slow and every date in every list needs one: it is built once per language and calendar.
    @ObservationIgnored private var cachedLocale: (key: String, locale: Locale, calendar: Calendar)?
    private let localeLock = NSLock()

    private func localeAndCalendar() -> (locale: Locale, calendar: Calendar) {
        let language = data.appLanguage
        let system = data.calendarSystem
        let first = data.firstWeekday
        let key = "\(language.rawValue)|\(system.rawValue)|\(first)"
        localeLock.lock()
        defer { localeLock.unlock() }
        if let cached = cachedLocale, cached.key == key { return (cached.locale, cached.calendar) }
        var locale = languageLocale
        if system.identifier != nil || first > 0 {
            var components = Locale.Components(locale: locale)
            if let calendarID = system.identifier { components.calendar = calendarID }
            // The system's own date pickers read it from the locale.
            if let day = Self.weekdays[first] { components.firstDayOfWeek = day }
            locale = Locale(components: components)
        }
        var cal = locale.calendar
        cal.locale = locale
        if first > 0 { cal.firstWeekday = first }
        cachedLocale = (key, locale, cal)
        return (locale, cal)
    }

    private static let weekdays: [Int: Locale.Weekday] = [1: .sunday, 2: .monday, 3: .tuesday, 4: .wednesday, 5: .thursday,
                                                          6: .friday, 7: .saturday]

    /// The day the week starts with when the user leaves it to the language (Persian: Saturday).
    var automaticFirstWeekday: Int { languageLocale.calendar.firstWeekday }

    /// The locale of the language, without the calendar and the first weekday chosen in the settings.
    private var languageLocale: Locale {
        data.appLanguage.localeIdentifier.map(Locale.init(identifier:))
            ?? (startedPinned ? Locale(identifier: Locale.preferredLanguages.first ?? "en") : .autoupdatingCurrent)
    }

    /// Two-letter code of the UI language – used to ask AI models to answer in the user's language.
    func isHidden(_ m: MailMessage) -> Bool {
        data.hiddenAccounts.contains(m.accountID) || (!data.hiddenMailboxes.isEmpty && data.hiddenMailboxes.contains("\(m.accountID.uuidString)|\(m.mailbox)"))
    }

    func isHidden(account: UUID) -> Bool { data.hiddenAccounts.contains(account) }

    /// Whether the AI may read e-mails of this account.
    func aiAllowed(_ account: UUID) -> Bool { !data.aiBlockedAccounts.contains(account) }

    func isHidden(account: UUID, mailbox: String) -> Bool {
        data.hiddenAccounts.contains(account) || data.hiddenMailboxes.contains("\(account.uuidString)|\(mailbox)")
    }

    func setHidden(account: UUID, _ hidden: Bool) {
        data.hiddenAccounts.removeAll { $0 == account }
        if hidden { data.hiddenAccounts.append(account) }
    }

    func setHidden(account: UUID, mailbox: String, _ hidden: Bool) {
        let key = "\(account.uuidString)|\(mailbox)"
        data.hiddenMailboxes.removeAll { $0 == key }
        if hidden { data.hiddenMailboxes.append(key) }
    }

    var uiLanguageCode: String {
        if data.appLanguage != .system { return data.appLanguage.rawValue }
        return String((Locale.preferredLanguages.first ?? "en").prefix(2))
    }

    /// Language AI summaries are written in.
    var summaryLanguageCode: String { data.summaryLanguage.isEmpty ? uiLanguageCode : data.summaryLanguage }
    var dictionaryLanguageCode: String { data.dictionaryLanguage.isEmpty ? uiLanguageCode : data.dictionaryLanguage }
    var workLanguageCode: String { data.workLanguage.isEmpty ? uiLanguageCode : data.workLanguage }

    /// Whether an event's calendar was hidden in the Calendars list.
    func isHidden(calendarID: String?) -> Bool {
        guard let calendarID, !data.hiddenCalendars.isEmpty else { return false }
        return data.hiddenCalendars.contains(calendarID)
    }

    func toggleCalendar(_ id: String) {
        if let i = data.hiddenCalendars.firstIndex(of: id) {
            data.hiddenCalendars.remove(at: i)
        } else {
            data.hiddenCalendars.append(id)
        }
    }

    var defaultAIProvider: AIProviderConfig? {
        data.aiProviders.first { $0.id == data.defaultAIProviderID } ?? data.aiProviders.first
    }

    func format(_ date: Date, date dateStyle: Date.FormatStyle.DateStyle = .abbreviated,
                time: Date.FormatStyle.TimeStyle = .shortened) -> String {
        date.formatted(Date.FormatStyle(date: dateStyle, time: time, locale: locale, calendar: calendar))
    }

    /// The day (and time) of an e-mail, note or search hit in a list, as chosen in Settings › Language & region.
    func listDate(_ date: Date) -> String {
        date.mailListLabel(locale: locale, calendar: calendar, style: data.listDateStyle,
                           time: data.listTimeShown, clock: data.clockStyle)
    }

    func languageName(_ code: String) -> String {
        locale.localizedString(forLanguageCode: code) ?? code
    }
}

/// Languages offered for translation.
let translationLanguages = ["fa", "en", "de", "fr", "es", "ar", "tr", "it", "ru", "zh", "ja"]

// MARK: - Message list views

enum ListGrouping: String, Codable, CaseIterable, Identifiable {
    case none, date, sender
    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .none: "No grouping"
        case .date: "Date"
        case .sender: "Sender"
        }
    }
}

enum ListFilter: String, Codable, CaseIterable, Identifiable {
    case all, unread, flagged, withNotes, translated
    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .all: "All messages"
        case .unread: "Unread"
        case .flagged: "Flagged"
        case .withNotes: "With notes"
        case .translated: "Translated"
        }
    }
    var titleText: String {
        switch self {
        case .all: String(app: "All messages")
        case .unread: String(app: "Unread")
        case .flagged: String(app: "Flagged")
        case .withNotes: String(app: "With notes")
        case .translated: String(app: "Translated")
        }
    }
    var icon: String {
        switch self {
        case .all: "tray"
        case .unread: "envelope.badge"
        case .flagged: "flag"
        case .withNotes: "square.and.pencil"
        case .translated: "translate"
        }
    }
}


/// Actions that can be placed at the top of an open e-mail.
enum MessageAction: String, Codable, CaseIterable, Identifiable {
    case readAloud, readingMode, translate, summarize, flag, comments, markUnread, archive, delete, move, task, replyAll, forward
    case reply, ai, previous, next, tags, calendar, print
    case readingStyle, essence, conversation, defaultView, report
    var id: String { rawValue }

    /// Buttons that are no longer offered (17.0: "Just the point" and "Reading mode"); saved lists drop them.
    static let retired: Set<MessageAction> = [.essence, .readingMode]

    /// Tolerant: a button saved by a newer version is dropped instead of resetting the whole list.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = MessageAction(rawValue: raw) ?? .readAloud
    }

    var title: LocalizedStringKey {
        switch self {
        case .readAloud: "Read aloud"
        case .readingMode: "Reading mode"
        case .translate: "Translate"
        case .summarize: "Summarize"
        case .flag: "Flag"
        case .comments: "Comments"
        case .markUnread: "Mark as unread"
        case .archive: "Archive"
        case .delete: "Delete"
        case .move: "Move to…"
        case .task: "Add to tasks"
        case .report: "Add to report"
        case .replyAll: "Reply all"
        case .forward: "Forward"
        case .reply: "Reply"
        case .ai: "AI"
        case .previous: "Previous e-mail"
        case .next: "Next e-mail"
        case .tags: "Tags"
        case .calendar: "Add to calendar"
        case .print: "Print"
        case .readingStyle: "Switch reading style"
        case .essence: "Just the point"
        case .conversation: "Conversation view"
        case .defaultView: "Default view"
        }
    }

    /// The title as plain text (Mac toolbar).
    var titleText: String {
        switch self {
        case .readAloud: String(app: "Read aloud")
        case .readingMode: String(app: "Reading mode")
        case .translate: String(app: "Translate")
        case .summarize: String(app: "Summarize")
        case .flag: String(app: "Flag")
        case .comments: String(app: "Comments")
        case .markUnread: String(app: "Mark as unread")
        case .archive: String(app: "Archive")
        case .delete: String(app: "Delete")
        case .move: String(app: "Move to…")
        case .task: String(app: "Add to tasks")
        case .report: String(app: "Add to report")
        case .replyAll: String(app: "Reply all")
        case .forward: String(app: "Forward")
        case .reply: String(app: "Reply")
        case .ai: String(app: "AI")
        case .previous: String(app: "Previous e-mail")
        case .next: String(app: "Next e-mail")
        case .tags: String(app: "Tags")
        case .calendar: String(app: "Add to calendar")
        case .print: String(app: "Print")
        case .readingStyle: String(app: "Switch reading style")
        case .essence: String(app: "Just the point")
        case .conversation: String(app: "Conversation view")
        case .defaultView: String(app: "Default view")
        }
    }

    /// One short word under a button of the Mac toolbar, so the buttons stay evenly spaced
    /// (the toolbar makes each button as wide as its label). The full name is the tooltip.
    var shortLabel: String {
        switch self {
        case .readAloud: String(app: "Listen")
        case .readingMode: String(app: "Reading")
        case .markUnread: String(app: "Unread")
        case .move: String(app: "Move")
        case .task: String(app: "Task")
        case .report: String(app: "Report")
        case .previous: String(app: "Previous")
        case .next: String(app: "Next")
        case .calendar: String(app: "Calendar")
        case .readingStyle: String(app: "Style")
        case .essence: String(app: "Gist")
        case .conversation: String(app: "Thread")
        case .defaultView: String(app: "Default")
        case .replyAll: String(app: "Reply all")
        case .summarize: String(app: "Summary")
        default: titleText
        }
    }

    var icon: String {
        switch self {
        case .readAloud: "speaker.wave.2"
        case .readingMode: "text.magnifyingglass"
        case .translate: "translate"
        case .summarize: "text.badge.star"
        case .flag: "flag"
        case .comments: "square.and.pencil"
        case .markUnread: "envelope.badge"
        case .archive: "archivebox"
        case .delete: "trash"
        case .move: "folder"
        case .task: "checkmark.circle"
        case .report: "chart.pie"
        case .replyAll: "arrowshape.turn.up.left.2"
        case .forward: "arrowshape.turn.up.right"
        case .reply: "arrowshape.turn.up.left"
        case .ai: "sparkles"
        case .previous: "chevron.up"
        case .next: "chevron.down"
        case .tags: "tag"
        case .calendar: "calendar.badge.plus"
        case .print: "printer"
        case .readingStyle: "textformat.size"
        case .essence: "scope"
        case .conversation: "bubble.left.and.bubble.right"
        case .defaultView: "arrow.counterclockwise"
        }
    }
}

/// Ready-made reading styles the "Switch reading style" button steps through; after the last it returns to the user's own.
enum ReadingStyle: Int, CaseIterable {
    case mine, comfortable, focus, dyslexia, largePrint

    var title: String {
        switch self {
        case .mine: String(app: "Your reading settings")
        case .comfortable: String(app: "Comfortable")
        case .focus: String(app: "Focus")
        case .dyslexia: String(app: "Dyslexia-friendly")
        case .largePrint: String(app: "Large print")
        }
    }

    func apply(to base: ReadingSettings) -> ReadingSettings {
        var r = base
        switch self {
        case .mine: return base
        case .comfortable:
            r.textScale = max(base.textScale, 1.1); r.lineSpacing = 1.6; r.paragraphSpacing = 1.0
            r.maxLineWidth = 640; r.overrideEmailFonts = true
        case .focus:
            r.textScale = max(base.textScale, 1.2); r.lineSpacing = 1.75; r.paragraphSpacing = 1.1
            r.maxLineWidth = 520; r.readingRuler = true; r.overrideEmailFonts = true; r.forceThemeColors = true
        case .dyslexia: r = .dyslexiaFriendly
        case .largePrint: r = .lowVision
        }
        r.evenTextSize = true
        return r
    }

    var next: ReadingStyle { ReadingStyle(rawValue: rawValue + 1) ?? .mine }
}

/// How unread messages are marked in the list.
enum UnreadMark: String, Codable, CaseIterable, Identifiable {
    case dot, envelope, both
    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .dot: "Dot on the picture"
        case .envelope: "Closed envelope before the name"
        case .both: "Both"
        }
    }
}

// MARK: - Signatures and tags

struct Signature: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    /// Plain text (preview, plain-text e-mails).
    var text: String
    /// Formatted version with pictures (RTFD), when the signature was made in the formatted editor.
    var rich: Data? = nil
}

/// A coloured tag on e-mails. `keyword` is what the server stores (IMAP keyword, Gmail label, Outlook category).
struct MailTag: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var keyword: String
    var colorHex: String

    var color: Color { Color(hex: colorHex) }

    /// Same keywords as Thunderbird, so tags show up there too.
    static let defaults: [MailTag] = [
        MailTag(name: String(app: "Important"), keyword: "$label1", colorHex: "#E03131"),
        MailTag(name: String(app: "Work"), keyword: "$label2", colorHex: "#F08C00"),
        MailTag(name: String(app: "Personal"), keyword: "$label3", colorHex: "#2F9E44"),
        MailTag(name: String(app: "To do"), keyword: "$label4", colorHex: "#1971C2"),
        MailTag(name: String(app: "Later"), keyword: "$label5", colorHex: "#9C36B5"),
    ]

    /// Turns a tag name into a valid IMAP keyword (atom characters only).
    static func keyword(for name: String) -> String {
        let cleaned = name.unicodeScalars.map { $0.isASCII && CharacterSet.alphanumerics.contains($0) ? String($0) : "_" }.joined()
        let ascii = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        return ascii.isEmpty ? "tag_" + String(UUID().uuidString.prefix(6)) : ascii
    }
}

/// A category for report entries: a name, a colour and what kind of time it is.
struct JournalCategory: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var colorHex: String
    var kind: Kind

    enum Kind: String, Codable, CaseIterable, Identifiable {
        case other, work, personal, leisure
        var id: String { rawValue }
        var title: LocalizedStringKey {
            switch self {
            case .other: "Other"
            case .work: "Work"
            case .personal: "Personal life"
            case .leisure: "Fun & rest"
            }
        }
    }

    static var defaults: [JournalCategory] {
        [JournalCategory(name: String(app: "Work"), colorHex: "#3B5BDB", kind: .work),
         JournalCategory(name: String(app: "Personal"), colorHex: "#2F9E44", kind: .personal),
         JournalCategory(name: String(app: "Other"), colorHex: "#868E96", kind: .other)]
    }
}
