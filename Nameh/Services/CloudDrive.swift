import Foundation
import UIKit

/// iCloud for Nameh: Apple's iCloud service, used straight from this device. Nameh has no server of its own;
/// what is synced or backed up goes only into the user's own iCloud account, and the user can turn it off
/// in Nameh's settings or in the Settings app › [name] › iCloud.
enum ICloud {
    static let containerID = "iCloud.app.nameh.ios"

    /// True only in builds signed with the iCloud entitlements (Info.plist NamehICloud = YES).
    /// Without them CloudKit stops the app, so nothing iCloud-related may run.
    static let builtIn: Bool = {
        let value = Bundle.main.object(forInfoDictionaryKey: "NamehICloud")
        if let b = value as? Bool { return b }
        return (value as? String)?.uppercased() == "YES"
    }()

    /// Signed in to iCloud with iCloud Drive on (a quick check that works on the main thread).
    static var signedIn: Bool { FileManager.default.ubiquityIdentityToken != nil }

    /// Opens the Settings app, where iCloud is turned on or off.
    @MainActor static func openSystemSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }
}

/// A backup file found somewhere Nameh keeps them.
struct BackupEntry: Identifiable, Hashable {
    enum Place: String, CaseIterable { case iCloud, device, folder }
    let url: URL
    let place: Place
    let date: Date?
    let size: Int64?
    /// In iCloud Drive but not downloaded to this device yet.
    var inCloudOnly = false
    var id: URL { url }
    var automatic: Bool { url.lastPathComponent.contains("-auto-") }
}

/// The app's folder in iCloud Drive (iCloud Drive › Nameh in the Files app), for backups.
@MainActor @Observable
final class CloudDrive {
    static let shared = CloudDrive()

    /// The app's iCloud container, once known; nil without iCloud Drive.
    private(set) var containerURL: URL?
    /// The container was looked up (it is slow, so it is done once in the background).
    private(set) var checked = false
    @ObservationIgnored private var observer: NSObjectProtocol?

    var available: Bool { containerURL != nil }
    /// iCloud Drive › Nameh › Backups. Only the Documents folder of the container shows in the Files app.
    var backupFolder: URL? { containerURL?.appendingPathComponent("Documents/Backups", isDirectory: true) }

    private init() {}

    /// Looks the container up, now and whenever the iCloud account of the device changes.
    func start() {
        guard ICloud.builtIn else { checked = true; return }
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName: .NSUbiquityIdentityDidChange, object: nil, queue: .main) { _ in
                Task { @MainActor in await CloudDrive.shared.resolve() }
            }
        }
        Task { await resolve() }
    }

    func resolve() async {
        guard ICloud.builtIn else { checked = true; return }
        let id = ICloud.containerID
        let url = await Task.detached(priority: .utility) { () -> URL? in
            guard let url = FileManager.default.url(forUbiquityContainerIdentifier: id) else { return nil }
            try? FileManager.default.createDirectory(at: url.appendingPathComponent("Documents/Backups", isDirectory: true),
                                                     withIntermediateDirectories: true)
            return url
        }.value
        containerURL = url
        checked = true
    }

    /// The backups in iCloud Drive, including those not downloaded to this device yet.
    nonisolated static func list(_ folder: URL) -> [BackupEntry] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .ubiquitousItemDownloadingStatusKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
        return urls.compactMap { url -> BackupEntry? in
            var name = url.lastPathComponent
            var placeholder = false
            // Not downloaded yet: iOS shows ".Name.nameh.icloud" in its place.
            if name.hasPrefix("."), name.hasSuffix(".icloud") {
                name = String(name.dropFirst().dropLast(".icloud".count))
                placeholder = true
            }
            guard name.hasSuffix("." + BackupService.fileExtension) else { return nil }
            let real = folder.appendingPathComponent(name)
            let values = try? url.resourceValues(forKeys: Set(keys))
            let status = values?.ubiquitousItemDownloadingStatus
            return BackupEntry(url: real, place: .iCloud, date: values?.contentModificationDate ?? Self.dateFromName(name),
                               size: values?.fileSize.map { Int64($0) }, inCloudOnly: placeholder || (status != nil && status != .current))
        }
    }

    /// "Nameh-backup-2026-12-13_10-00-00.nameh" → its date (for files whose details are not downloaded yet).
    nonisolated static func dateFromName(_ name: String) -> Date? {
        guard let r = name.range(of: #"\d{4}-\d{2}-\d{2}_\d{2}-\d{2}-\d{2}"#, options: .regularExpression) else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return f.date(from: String(name[r]))
    }

    /// Finds the backups in iCloud Drive on a device that has not downloaded anything yet (a new device or a new
    /// installation): the iCloud Drive index knows them before their files are here. Waits at most `timeout` seconds.
    func searchBackups(timeout: TimeInterval = 10) async -> [BackupEntry] {
        guard ICloud.builtIn, ICloud.signedIn else { return [] }
        if !checked { await resolve() }
        var found: [BackupEntry] = []
        if let folder = backupFolder {
            found = await Task.detached(priority: .utility) { CloudDrive.list(folder) }.value
        }
        let query = NSMetadataQuery()
        query.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope]
        query.predicate = NSPredicate(format: "%K LIKE %@", NSMetadataItemFSNameKey, "*." + BackupService.fileExtension)
        let results: [BackupEntry] = await withCheckedContinuation { continuation in
            var finished = false
            var token: NSObjectProtocol?
            func finish() {
                guard !finished else { return }
                finished = true
                query.disableUpdates()
                let items = (query.results as? [NSMetadataItem]) ?? []
                let list = items.compactMap { item -> BackupEntry? in
                    guard let url = item.value(forAttribute: NSMetadataItemURLKey) as? URL else { return nil }
                    let status = item.value(forAttribute: NSMetadataUbiquitousItemDownloadingStatusKey) as? String
                    return BackupEntry(url: url, place: .iCloud,
                                       date: item.value(forAttribute: NSMetadataItemFSContentChangeDateKey) as? Date
                                           ?? CloudDrive.dateFromName(url.lastPathComponent),
                                       size: (item.value(forAttribute: NSMetadataItemFSSizeKey) as? NSNumber)?.int64Value,
                                       inCloudOnly: status != nil && status != NSMetadataUbiquitousItemDownloadingStatusCurrent)
                }
                query.stop()
                if let token { NotificationCenter.default.removeObserver(token) }
                continuation.resume(returning: list)
            }
            token = NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: query, queue: .main) { _ in
                MainActor.assumeIsolated { finish() }
            }
            if !query.start() { finish(); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { MainActor.assumeIsolated { finish() } }
        }
        // Both lists: the folder knows downloaded files at once, the index knows the others.
        var byName: [String: BackupEntry] = [:]
        for e in found + results { if byName[e.url.lastPathComponent] == nil || !e.inCloudOnly { byName[e.url.lastPathComponent] = e } }
        return byName.values.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    // MARK: Files in iCloud Drive

    /// Reads a file with file coordination, which first downloads it from iCloud Drive when it is not here yet.
    nonisolated static func read(_ url: URL) throws -> Data {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        var data: Data?
        var readError: Error?
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { u in
            do { data = try Data(contentsOf: u) } catch { readError = error }
        }
        if let error = coordinationError ?? readError { throw error }
        return data ?? Data()
    }

    nonisolated static func write(_ data: Data, to url: URL) throws {
        var writeError: Error?
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { u in
            do { try data.write(to: u, options: .atomic) } catch { writeError = error }
        }
        if let error = coordinationError ?? writeError { throw error }
    }

    nonisolated static func remove(_ url: URL) throws {
        var removeError: Error?
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting, error: &coordinationError) { u in
            do { try FileManager.default.removeItem(at: u) } catch { removeError = error }
        }
        if let error = coordinationError ?? removeError { throw error }
    }
}

// MARK: - A folder the user chose (Files app: iCloud Drive, Google Drive, Dropbox, OneDrive, a USB drive …)

enum BackupFolder {
    private static let key = "backup.folderBookmark"

    #if targetEnvironment(macCatalyst)
    private static let createOptions: URL.BookmarkCreationOptions = [.withSecurityScope]
    private static let resolveOptions: URL.BookmarkResolutionOptions = [.withSecurityScope]
    #else
    private static let createOptions: URL.BookmarkCreationOptions = []
    private static let resolveOptions: URL.BookmarkResolutionOptions = []
    #endif

    /// Keeps access to a folder picked in the Files app across launches.
    static func remember(_ url: URL) -> Bool {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? url.bookmarkData(options: createOptions, includingResourceValuesForKeys: nil, relativeTo: nil) else { return false }
        UserDefaults.standard.set(data, forKey: key)
        return true
    }

    static func forget() { UserDefaults.standard.removeObject(forKey: key) }

    static var isSet: Bool { UserDefaults.standard.data(forKey: key) != nil }

    /// The chosen folder, or nil when none was chosen or it cannot be reached any more.
    static var url: URL? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: resolveOptions, relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        if stale { _ = remember(url) }
        return url
    }

    /// The folder's name as the Files app shows it.
    static var name: String? { url?.lastPathComponent }

    /// Runs `body` with access to the folder.
    static func access<T>(_ body: (URL) throws -> T) throws -> T {
        guard let url else { throw CocoaError(.fileNoSuchFile) }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        return try body(url)
    }

    static func list() -> [BackupEntry] {
        (try? access { folder -> [BackupEntry] in
            let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
            let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
            return urls.filter { $0.pathExtension == BackupService.fileExtension }.map { url in
                let v = try? url.resourceValues(forKeys: Set(keys))
                return BackupEntry(url: url, place: .folder, date: v?.contentModificationDate, size: v?.fileSize.map { Int64($0) })
            }
        }) ?? []
    }
}
