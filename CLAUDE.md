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
- Say what was not tested. There is no device or simulator here: a green build and screenshots are not a device test.
- Report a release as ready only when both the iOS and the Mac build are in TestFlight, and list what was added,
  changed and removed. Name anything that was asked for and left out.
- **This repository is public.** Never put the owner's name, e-mail addresses or anything from their screenshots into
  code, commits, demo data or CI.
- Never ask for keys in chat; secrets go into GitHub Secrets, entered by the owner.

## Layout
- `Nameh/App` – entry point, tab bar (`PhoneTab`), Mac shell and toolbars, `DemoRun` (screenshot walk)
- `Nameh/Models` – SwiftData models, `Settings.swift` (`SettingsData`), themes
- `Nameh/Mail` – IMAP, POP3, JMAP, MIME, S/MIME, OAuth, `MailStore`
- `Nameh/Services` – AI, sync, backup, DAV, speech, dictation, outbox, note lock …
- `Nameh/Views` – screens; `HelpContent.swift` holds the in-app help (all five languages inline)
- `NamehLive` – iOS widget and Live Activity extension; `Shared` – code used by app and extension
- `server` – optional push server (Go); `Config` – xcconfig and entitlements
- `project.yml` – XcodeGen; there is no committed `.xcodeproj`

## Build and check
There is no Swift compiler in the cloud container; **GitHub Actions is the only compiler**. Push to `main` and watch:
- `build.yml` – runs on every push: iOS, Mac Catalyst (both unsigned) and the push server. It must stay green.
  Errors: `gh api repos/sepanet/Nameh/actions/jobs/<job-id>/logs | grep "error:"`.
- "The job was not acquired by Runner" means GitHub had no Mac runner, not a code error:
  `gh api -X POST repos/sepanet/Nameh/actions/runs/<id>/rerun-failed-jobs`.
- `macui.yml` – `gh workflow run macui.yml --ref main` builds with `NAMEH_DEMO`, walks through the screens and
  pushes screenshots to `macui-shots` (Mac) and `macui-shots-phone` (iPhone). Look at them before a release; add a step
  to `DemoRun.swift` for a new screen. Demo data only.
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

## Rules for every feature
- **Strings:** English keys, translations appended to `Nameh/Resources/{fa,de,fr,es}.lproj/Localizable.strings`
  (de uses "du", es "tú", fr "vous"; "AI" stays "AI" in fa, is "KI" in de, "IA" in fr and es).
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
- After editing Swift with a script, check that backslashes survived in string literals (JavaScript in Swift needs
  `\\`).
