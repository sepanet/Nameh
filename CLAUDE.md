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
