# Nameh – notes for Claude

Nameh (نامه) is a mail and organiser app (mail, calendar, contacts, tasks, notes, work reports, AI assistant) written in
SwiftUI + SwiftData. One code base for iPhone, iPad and Mac (Mac Catalyst, Mac interface), bundle ID `app.nameh.ios`,
iOS 17 / macOS 14 and later. Languages: fa, en, de, fr, es. The owner tests through TestFlight on iPhone (Persian UI),
iPad and Mac.

## When to act (the owner's most important rules)
- **A question is only a question.** Answer it and nothing else: do not treat it as an order, change no file, push
  nothing, start no build. Reading the code to answer correctly is fine.
- **Change code and compile only when the owner explicitly asks for a version** ("یه ورژن بده"). Bug reports, wishes and
  feature lists without that request are not an order to start: answer them, say what you would change, and wait.
- A direct request for something else (for example editing this file) is done as asked, without building the app.
  Put `[skip ci]` in the message of a commit that touches no code.
- **Work only on `main`.** Never create a branch on GitHub.

## Working with the owner
- Reply in Persian. Keep progress notes short.
- Check the code before stating what the app does.
- Say what was not tested. There is no device here: a green build, screenshots and the simulator in CI are not a device
  test.
- Report a release as ready only when both the iOS and the Mac build are in TestFlight, and list what was added,
  changed and removed. Name anything that was asked for and left out.
- **This repository is public.** Never put the owner's name, e-mail addresses or anything from their screenshots into
  code, commits, demo data or CI.
- Never ask for keys in chat; secrets go into GitHub Secrets, entered by the owner.

## Layout
- `Nameh/App` – entry point, tab bar (`PhoneTab`), Mac shell and toolbars, `DemoRun` (screenshot walk), `DemoSpeed`
  (2,500 sample e-mails and the speed measurement)
- `Nameh/Models` – SwiftData models, `Settings.swift` (`SettingsData`), themes
- `Nameh/Mail` – IMAP, POP3, JMAP, MIME, S/MIME, OAuth, `MailStore`
- `Nameh/Services` – AI, sync, backup, DAV, speech, dictation, outbox, note lock, `PreparedMail` (an e-mail's HTML worked
  out off the main thread) …
- `Nameh/Views` – screens; `ReadingViews.swift` has the e-mail page with its scripts, `HelpContent.swift` the in-app help
  (all five languages inline)
- `NamehLive` – iOS widget and Live Activity extension; `Shared` – code used by app and extension
- `server` – optional push server (Go); `Config` – xcconfig and entitlements
- `project.yml` – XcodeGen; there is no committed `.xcodeproj`

## Build and check
**GitHub Actions is the only compiler for the app.** The cloud container has none; the Linux toolchain from the Docker Hub
image `swift` (3.5 GB, outside the repository) helps with two things only: a syntax check before a push
(`swiftc -frontend -parse -swift-version 5 -D NAMEH_DEMO $(find Nameh -name '*.swift')`) and running code that needs
nothing but Foundation. The e-mail page's scripts can be tried in Chromium, better in WebKitGTK. Push to `main` and watch:
- `build.yml` – runs on every push: iOS, Mac Catalyst (both unsigned) and the push server. It must stay green.
  Errors: `gh api repos/sepanet/Nameh/actions/jobs/<job-id>/logs | grep "error:"`.
- "The job was not acquired by Runner", or a job cancelled after 15 minutes in the queue, means GitHub had no Mac free,
  not a code error:
  `gh api -X POST repos/sepanet/Nameh/actions/runs/<id>/rerun-failed-jobs`.
- `macui.yml` – `gh workflow run macui.yml --ref main` builds with `NAMEH_DEMO`, walks through the screens and
  pushes screenshots to `macui-shots` (Mac) and `macui-shots-phone` (iPhone). Look at them before a release; add a step
  to `DemoRun.swift` for a new screen. Demo data only. `-f only=phone` or `-f only=ui` runs one half and spares the
  queue. Each run overwrites the screenshots of the one before. `-f only=language` changes the language many times on the
  iPhone and counts the screens that are alive (`DemoProbe`): the log must say `swap result: 0 of 15`.
- `voice.yml` – `gh workflow run voice.yml --ref main` compiles `EdgeTTS.swift` and asks Microsoft's free voice for a few
  sentences. It tells whether that service still answers; it is not made for other apps and changes without notice.
- The phone half also measures speed: `DEMO speed …` lines in the job log (scrolling, a sync while scrolling, opening
  e-mails). Compare them before and after a change to the mail list or the reader. Checks that print a result, such as
  `DEMO notes round`, count more than a screenshot.
- `testflight.yml` – signs and uploads iOS and Mac in parallel (about 10 minutes each, plus the runner queue).
- Releasing: first push the code **without** touching `MARKETING_VERSION` and wait until `build.yml` is green (and the
  screenshots look right); only then push the version bump and `CHANGELOG.md` entry, which starts TestFlight.

## Versioning (requested by the owner)
- `MARKETING_VERSION` in `project.yml` is `MAJOR.MINOR`.
- Big updates (new areas of the app, several large features at once): bump MAJOR, reset MINOR (2.3 → 3.0).
- Every other user-visible update: bump MINOR (2.0 → 2.1). Pure fixes to the previous update in the same session do not
  bump again.
- Add an entry to `CHANGELOG.md` (newest first) with every bump.
- The build number (`CFBundleVersion`) is `git rev-list --count HEAD`; never edit it.
- A change of `MARKETING_VERSION` pushed to main uploads to TestFlight automatically; minor bumps included. A new build
  of the same version: `gh workflow run testflight.yml --ref main`.

## Speed (the owner's top priority)
- Scrolling the mail list and opening an e-mail must be as fast as possible; nothing may make the app pause.
- Work on HTML, MIME, files and sync comparisons stays off the main thread. The list draws from `MailListCache` in pages
  (`listPage`), the reader from `PreparedMails`, and `MailWebViews` keeps a web view ready.
- A sync writes only what differs: every SwiftData write redraws the views that watch it.
- iCloud is fetched every three minutes (`pollSeconds`), never more often, and a fetch must not start the next one.

## The mail list's view (requested by the owner)
- Two taps on Mail go through all inboxes, each account that is shown, and Recent e-mails (`MailStore.nextInbox`). They
  never open the folders; the menu button does.
- The view stays as it was left, also after a restart (`MailStore.selection` is remembered). Code that only shows a
  message or folder in passing uses `visit(_:)`, which is not remembered.
- Beside the folder's name stands, small, whose list it is.

## Reading an e-mail on the iPhone (requested by the owner)
- Wide e-mails are laid out again for the screen (`fitScript`) and keep the reader's text size. Shrinking is the last
  resort. "Original view" shows the sender's layout.
- No sideways scrolling: that gesture opens the next e-mail. So nothing may stick out at the edge; it would be cut off.
- Pictures used in the text (`cid:`) are not listed as attachments; one that could not be placed stays in the list.

## Rules for every feature
- **Strings:** English keys, translations appended to `Nameh/Resources/{fa,de,fr,es}.lproj/Localizable.strings`
  (de uses "du", es "tú", fr "vous"; "AI" stays "AI" in fa, is "KI" in de, "IA" in fr and es). A text made in code is
  `String(app: "…")` (`Support/AppStrings.swift`), never `String(localized:)`: that one stays in the language the app was
  started in when the user picks another. Dates are formatted with the locale of the settings (`settings.locale`).
  Another language builds the whole window anew (`LanguageDirectionModifier`), without animation: animated, the old
  screens stay alive under the new ones and answer to commands too.
- **Language-neutral:** no fixed Persian (or any one language) in the UI, previews or samples; follow the app language.
- **Text direction:** use `String.isRTL` / `htmlDirection` (decided from the whole paragraph), never the first letter
  alone. In notes a paragraph's direction is set once and does not change while typing.
- **Settings:** a new `SettingsData` field also goes into its tolerant `init(from:)`.
- **Help:** a feature the user can see is described in `HelpContent.swift`; keep it true when a feature is removed.
- **Backup (requested by the owner):** everything the user makes is in the backup. Something new that is stored (model,
  field, JSON file, UserDefaults list) goes into `BackupFile`, `makeFile` and `restore` in `Services/Backup.swift` and
  into the restore sheet (`BackupSettings.swift`). Restoring only adds and updates; it never deletes.
- **iCloud sync (requested by the owner):** the same things are synced (`Services/CloudSync.swift`, CKSyncEngine, record
  type `NamehItem`): a `Kind`, `localSignatures`, `localPayload`, `applyRecord`, `removeLocal`, and
  `CloudSync.shared.noteLocalChange()` where it is saved outside SwiftData. E-mails are never synced. The app must work
  fully without iCloud.
- **iCloud wording (requested by the owner):** wherever sync or iCloud backups are mentioned (UI, terms, help), say that
  it is Apple's iCloud service, that Nameh has no server of its own and stores no data on any server, and that it can be
  turned on or off in Settings › iCloud and in the system Settings › [name] › iCloud.

## Signing
- iCloud entitlements only when the repository variable `ENABLE_ICLOUD` is `true`; without them `ICloud.builtIn` is
  false and every iCloud feature stays hidden.
- App and widget share data through the keychain group `TEAMID.app.nameh.shared` (no App Group: Apple's signing
  refused it). Keep `app.nameh.ios` first in the app's keychain groups, or stored passwords are lost.

## Traps that have already bitten
- Mac: a sheet may not inherit the environment; hand it the objects (`.appObjects()` or `.environment(...)`), or it
  crashes.
- A SwiftData object can be deleted while a view still holds it: check `isLive` before reading it.
- Never call `CKSyncEngine` fetch or send from inside its own delegate callbacks (crash); use `requestSync()`.
- Mouse users cannot swipe: every swipe action on the Mac also needs a context menu or button.
- Switching modules on the Mac rebuilds the view: state that must survive (open note, open e-mail) is kept outside it.
- A button that is removed goes into `MessageAction.retired`, so saved toolbars drop it.
- iPhone: `.task` of a page pushed onto a `NavigationStack` can be cancelled while it slides in, and does not start
  again. A download or anything else that must finish runs in a `Task` of its own (`MailStore.loadBody`).
- What is open belongs in the navigation path, not in a second variable that `onAppear` sets: the two drift apart and
  taps do nothing (Notes in 17.0).
- SwiftUI garbles a long Persian text that is cut by `lineLimit`: cut the string first (`Note.previewText`).
- WebKit does not draw letters below a minimum size, so a strongly shrunk page can still be wider than the screen.
- IMAP servers may have two folders for sent mail, or none: `RemoteMailbox.organize` picks one and marks the other
  `alsoSent`; `appendToSent` creates a missing one. Only Gmail and Outlook file sent mail themselves.
- After editing Swift with a script, check that backslashes survived in string literals (JavaScript in Swift needs
  `\\`).
