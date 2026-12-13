# Nameh – notes for Claude

## Versioning (requested by the owner)
- `MARKETING_VERSION` in `project.yml` is `MAJOR.MINOR`.
- Big updates (new areas of the app, several large features at once): bump MAJOR, reset MINOR (2.3 → 3.0).
- Every other user-visible update: bump MINOR (2.0 → 2.1). Pure fixes to the previous update in the same session do not bump again.
- Add an entry to `CHANGELOG.md` (newest first) with every bump.
- The build number (`CFBundleVersion`) is set automatically from `git rev-list --count HEAD`; never edit it.
- A change of `MARKETING_VERSION` pushed to main uploads to TestFlight automatically (`testflight.yml`); minor bumps included.

## Conventions
- Reply to the owner in Persian.
- UI strings: English keys, translations appended to `Nameh/Resources/{fa,de,fr,es}.lproj/Localizable.strings`.
- New `SettingsData` fields must also be added to its tolerant `init(from:)`.
- CI (`.github/workflows/build.yml`) must stay green; it builds unsigned.
- Backup (requested by the owner): everything the user makes must be in the backup. When a feature stores something new
  (a SwiftData model or field, a JSON file, a UserDefaults list), add it to `BackupFile`, `makeFile` and `restore`
  in `Nameh/Services/Backup.swift`, and show it in the restore sheet (`BackupSettings.swift`). Restoring only adds and
  updates; it never deletes what is on the device.
- iCloud sync (requested by the owner): everything the user makes is also kept in step through iCloud
  (`Nameh/Services/CloudSync.swift`, CKSyncEngine, record type `NamehItem`). When a feature stores something new,
  add it there too: a `Kind`, `localSignatures`, `localPayload`, `applyRecord` and `removeLocal`, and call
  `CloudSync.shared.noteLocalChange()` where it is saved outside SwiftData. E-mails themselves are never synced.
  The app must keep working fully without iCloud.
- Wording about iCloud (requested by the owner): wherever sync or iCloud backups are mentioned (UI, terms, help),
  say that it is Apple's iCloud service, that Nameh has no server of its own and stores no data on any server, and that
  it can be turned on or off in Settings › iCloud and in the system Settings › [name] › iCloud.
- Signed builds get the iCloud entitlements only when the repository variable `ENABLE_ICLOUD` is `true`
  (`testflight.yml`); without them `ICloud.builtIn` is false and every iCloud feature stays hidden.
