import Foundation
import CloudKit
import SwiftData
import CryptoKit
import UIKit

/// Keeps tasks, notes, reports, running timers, notes on e-mails, accounts (without passwords), settings,
/// the AI memory and assistant chats the same on all of the user's devices.
///
/// This is Apple's iCloud service (CloudKit, the user's private database). Nameh has no server of its own: the data
/// goes from this device into the user's own iCloud account and from there to their other devices. The content is
/// kept in encrypted fields, which iCloud encrypts end to end. It can be turned off here (Settings › iCloud) and in
/// the Settings app › [name] › iCloud. Without iCloud the app works as before; nothing on the device is ever
/// deleted because of iCloud (signing out, switching accounts or data removed from iCloud).
///
/// One record type, "NamehItem", in the zone "Nameh": encrypted fields "kind" and "data" (JSON of the same records
/// as in backups), "asset" for large items, and "changedAt". The record name says what it is: task-<id>, note-<id>,
/// report-<id>, timer-<id>, comment-<id>, account-<id>, chat-<id>, settings, memory.
@MainActor @Observable
final class CloudSync {
    static let shared = CloudSync()

    enum Status: Equatable {
        /// Switched off in Nameh.
        case off
        /// This build of Nameh has no iCloud.
        case notInBuild
        /// No iCloud account on this device (or iCloud is restricted). Sync starts once one is signed in.
        case noAccount
        case starting
        case syncing
        case upToDate
        /// Waiting and trying again later (no internet, iCloud busy or full).
        case paused(String)
        case failed(String)
    }

    private(set) var status: Status = .off
    private(set) var lastSync: Date? = UserDefaults.standard.object(forKey: "icloud.lastSync") as? Date {
        didSet { UserDefaults.standard.set(lastSync, forKey: "icloud.lastSync") }
    }
    /// Shown once in Settings › iCloud after sync turned itself off (data removed from iCloud, another account).
    var notice: String?

    private static let enabledKey = "icloud.sync"
    private static let recordType = "NamehItem"
    private static let zoneID = CKRecordZone.ID(zoneName: "Nameh", ownerName: CKCurrentUserDefaultName)
    /// Items bigger than this go into an asset (a record holds at most 1 MB).
    private static let inlineLimit = 700_000

    @ObservationIgnored private var engine: CKSyncEngine?
    @ObservationIgnored private weak var context: ModelContext?
    @ObservationIgnored private weak var mail: MailStore?
    @ObservationIgnored private var booting = false
    /// A round of fetch and send is running; another request waits for it and then runs once more.
    @ObservationIgnored private var syncing = false
    @ObservationIgnored private var syncAgain = false
    @ObservationIgnored private var applying = false
    /// The kinds of data that may have changed on this device since they were last compared with iCloud.
    /// Only these are read and compared; e-mails never count.
    @ObservationIgnored private var dirty = Set(Kind.allCases)
    /// Signatures of what is on this device, per kind, from the last comparison.
    @ObservationIgnored private var known: [Kind: [String: String]] = [:]
    @ObservationIgnored private var scanning = false
    /// Counts changes that came in from iCloud: a comparison they interrupted starts again.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var metaSavePlanned = false
    @ObservationIgnored private var backgroundJob = UIBackgroundTaskIdentifier.invalid
    /// Files are written one after another, away from the main thread.
    private static let files = DispatchQueue(label: "app.nameh.icloud.files", qos: .utility)
    /// How often changes from the other devices are fetched while the app is in use.
    private static let pollSeconds: Double = 180
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    /// What was last in step with iCloud, per record.
    @ObservationIgnored private var meta: [String: Meta] = [:]
    @ObservationIgnored private var metaLoaded = false
    /// The signature each record had when it was handed to iCloud (it becomes `meta.sig` once saved).
    @ObservationIgnored private var sentSig: [String: String] = [:]
    /// Notes on e-mails that are not on this device (yet): kept until their e-mail arrives.
    @ObservationIgnored private var held: [String: CommentPayload] = [:]
    @ObservationIgnored private var lastReattach = Date.distantPast

    private var enabledVersion = 0
    var enabled: Bool {
        _ = enabledVersion
        return UserDefaults.standard.bool(forKey: Self.enabledKey)
    }

    /// Everything received from iCloud once since sync was turned on (local changes are sent only after that).
    private var initialFetchDone: Bool {
        get { UserDefaults.standard.bool(forKey: "icloud.initialFetch") }
        set {
            guard newValue != UserDefaults.standard.bool(forKey: "icloud.initialFetch") else { return }
            UserDefaults.standard.set(newValue, forKey: "icloud.initialFetch")
        }
    }

    private init() {}

    struct Meta: Codable {
        /// Signature of this device's copy when it was last in step with iCloud.
        var sig: String?
        /// The record's system fields from iCloud (needed to change it there).
        var system: Data?
        /// When a change on this device was first seen and not sent yet.
        var pendingSince: Date?
        /// Notes on e-mails: the note itself, kept in case its e-mail disappears from this device.
        var extra: Data?
    }

    /// A note on an e-mail, with what is needed to find the e-mail on another device.
    struct CommentPayload: Codable {
        var id: UUID
        var text: String
        var createdAt: Date
        var deletedAt: Date?
        var uid: String
        var accountID: UUID
        var messageID: String?
        var subject: String
        var from: String
        var date: Date
    }

    struct AccountPayload: Codable {
        var account: BackupFile.AccountRecord
        var createdAt: Date
    }

    enum Kind: String, CaseIterable {
        case account, settings, task, note, report, timer, comment, chat, memory
    }

    // MARK: Switching on and off

    /// Called when the app becomes active: starts sync when it is on, and catches up with iCloud.
    func start(context: ModelContext, mail: MailStore) {
        self.context = context
        self.mail = mail
        guard ICloud.builtIn else { status = .notInBuild; return }
        observe()
        guard enabled else { status = .off; return }
        if engine == nil {
            Task { await boot() }
        } else if Date.now.timeIntervalSince(lastSync ?? .distantPast) > 60 {
            // Back after a while: everything is compared once. (On the Mac the app becomes active with every
            // click into its window: that alone starts nothing.)
            dirty = Set(Kind.allCases)
            requestSync()
        }
        // Without push notifications from iCloud, changes from the other devices are fetched every three minutes
        // while the app is in use. What changes here is sent a few seconds after the change.
        pollTask?.cancel()
        pollTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.pollSeconds))
                guard !Task.isCancelled else { return }
                await self.syncNow()
            }
        }
    }

    /// The app goes to the background: what changed here is sent now.
    func pause() {
        pollTask?.cancel()
        pollTask = nil
        guard let engine else { return }
        scanTask?.cancel()
        // iOS gives the app a moment to finish this.
        endBackgroundJob()
        backgroundJob = UIApplication.shared.beginBackgroundTask(withName: "icloud") {
            MainActor.assumeIsolated { CloudSync.shared.endBackgroundJob() }
        }
        Task {
            await self.scan()
            if !engine.state.pendingRecordZoneChanges.isEmpty { try? await engine.sendChanges() }
            self.endBackgroundJob()
        }
    }

    private func endBackgroundJob() {
        guard backgroundJob != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundJob)
        backgroundJob = .invalid
    }

    /// Opening a note, for example: fetches now, unless that was done a moment ago.
    func catchUp() {
        guard engine != nil, Date.now.timeIntervalSince(lastSync ?? .distantPast) > 60 else { return }
        requestSync()
    }

    func setEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        enabledVersion += 1
        notice = nil
        if on {
            guard ICloud.builtIn else { status = .notInBuild; return }
            Task { await boot() }
        } else {
            stop(resetState: true)
            status = .off
        }
    }

    /// Stops syncing. Nothing on this device is deleted.
    private func stop(resetState: Bool) {
        engine = nil
        scanTask?.cancel()
        pollTask?.cancel()
        pollTask = nil
        if resetState {
            meta = [:]
            sentSig = [:]
            dirty = Set(Kind.allCases)
            initialFetchDone = false
            let url = Self.stateURL
            Self.files.async { try? FileManager.default.removeItem(at: url) }
            saveMeta()
        }
    }

    private func observe() {
        guard observers.isEmpty else { return }
        observers.append(NotificationCenter.default.addObserver(forName: .CKAccountChanged, object: nil, queue: .main) { _ in
            Task { @MainActor in
                let sync = CloudSync.shared
                if sync.enabled, sync.engine == nil { await sync.boot() }
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { note in
            // Most saves are e-mails (new mail, read, downloaded text): iCloud has nothing to do with them.
            let kinds = Self.kinds(in: note)
            guard !kinds.isEmpty else { return }
            MainActor.assumeIsolated { CloudSync.shared.noteLocalChange(kinds) }
        })
    }

    /// The synced kinds of data a save touched (all of them when it does not say).
    nonisolated static func kinds(in note: Notification) -> Set<Kind> {
        var names = Set<String>()
        var told = false
        for value in (note.userInfo ?? [:]).values {
            if let ids = value as? Set<PersistentIdentifier> {
                told = true
                for id in ids { names.insert(id.entityName) }
            } else if let ids = value as? [PersistentIdentifier] {
                told = true
                for id in ids { names.insert(id.entityName) }
            }
        }
        guard told else { return [.account, .task, .note, .report, .comment] }
        let entities: [String: Kind] = ["MailAccount": .account, "TaskItem": .task, "Note": .note,
                                        "JournalEntry": .report, "MailComment": .comment]
        return Set(names.compactMap { entities[$0] })
    }

    private func boot() async {
        guard ICloud.builtIn, enabled, engine == nil, !booting else { return }
        booting = true
        defer { booting = false }
        status = .starting
        let container = CKContainer(identifier: ICloud.containerID)
        let account: CKAccountStatus
        do { account = try await container.accountStatus() } catch {
            status = .paused(Self.describe(error))
            return
        }
        guard account == .available else { status = .noAccount; return }
        guard enabled, engine == nil else { return }
        loadMeta()
        var config = CKSyncEngine.Configuration(database: container.privateCloudDatabase, stateSerialization: loadState(), delegate: self)
        config.automaticallySync = true
        let engine = CKSyncEngine(config)
        self.engine = engine
        if !initialFetchDone || meta.isEmpty {
            engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: Self.zoneID))])
        }
        await syncNow()
    }

    /// Fetches what changed in iCloud, then sends what changed here.
    ///
    /// Never call this (or `fetchChanges` / `sendChanges`) from inside a CKSyncEngine delegate callback or a
    /// `Task` started there: the engine stops the app on purpose when it is called back into from its own
    /// callback ("cannot guarantee serial delegate callbacks if you recurse") – that made turning on iCloud
    /// crash in 12.0–12.2. Use `requestSync()` instead.
    func syncNow() async {
        guard enabled else { return }
        guard let engine else { await boot(); return }
        if syncing { syncAgain = true; return }
        syncing = true
        defer { syncing = false }
        repeat {
            syncAgain = false
            status = .syncing
            do {
                try await engine.fetchChanges()
                initialFetchDone = true
                await scan()
                if !engine.state.pendingRecordZoneChanges.isEmpty || !engine.state.pendingDatabaseChanges.isEmpty {
                    try await engine.sendChanges()
                }
                lastSync = .now
                if case .paused = status {} else if case .failed = status {} else { status = .upToDate }
            } catch {
                report(error)
                syncAgain = false
            }
        } while syncAgain && enabled && self.engine === engine
    }

    /// Starts a sync outside of whatever task is running now (a detached task carries nothing of the
    /// CKSyncEngine callback it may have been asked from).
    nonisolated func requestSync() {
        Task.detached(priority: .utility) {
            await CloudSync.shared.syncNow()
        }
    }

    /// Deletes Nameh's data from iCloud (all devices stop syncing). Nothing on any device is deleted.
    func deleteDataInICloud() async {
        guard let engine else { return }
        status = .syncing
        engine.state.add(pendingDatabaseChanges: [.deleteZone(Self.zoneID)])
        do {
            try await engine.sendChanges()
            UserDefaults.standard.set(false, forKey: Self.enabledKey)
            enabledVersion += 1
            stop(resetState: true)
            status = .off
        } catch {
            report(error)
        }
    }

    private func report(_ error: Error) {
        guard let ck = error as? CKError else { status = .failed(error.localizedDescription); return }
        switch ck.code {
        case .notAuthenticated:
            status = .noAccount
        case .quotaExceeded:
            status = .paused(String(localized: "Your iCloud storage is full. Sync continues when there is space again."))
        case .networkUnavailable, .networkFailure:
            status = .paused(String(localized: "No internet connection. Sync continues when you are online."))
        case .serviceUnavailable, .requestRateLimited, .zoneBusy:
            status = .paused(String(localized: "iCloud is busy. Sync tries again in a moment."))
        default:
            status = .failed(Self.describe(error))
        }
    }

    private static func describe(_ error: Error) -> String {
        let text = (error as NSError).localizedDescription
        if text.localizedCaseInsensitiveContains("schema") || text.localizedCaseInsensitiveContains("record type") {
            return String(localized: "iCloud is not set up for Nameh yet. Everything stays on this device; sync starts with a later update.")
        }
        return text
    }

    // MARK: Local changes

    /// Something changed on this device: a few seconds after the last change it is compared and sent.
    /// Nothing is fetched for it; the other devices' changes come with the regular fetch.
    func noteLocalChange(_ kinds: Set<Kind> = Set(Kind.allCases)) {
        dirty.formUnion(kinds)
        guard engine != nil, !applying else { return }
        scanTask?.cancel()
        scanTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            Task.detached(priority: .utility) { await CloudSync.shared.sendLocalChanges() }
        }
    }

    /// Never call this from inside a CKSyncEngine callback (see `syncNow`).
    private func sendLocalChanges() async {
        guard enabled, let engine, initialFetchDone else { return }
        await scan()
        guard self.engine === engine, !engine.state.pendingRecordZoneChanges.isEmpty else { return }
        do { try await engine.sendChanges() } catch { report(error) }
    }

    /// Compares what may have changed on this device with what was last in step with iCloud and queues the differences.
    /// The rows are read in small steps on the main thread; encoding and hashing them happens in the background.
    private func scan() async {
        guard engine != nil, let context, initialFetchDone else { return }
        while scanning { try? await Task.sleep(for: .milliseconds(100)) }
        scanning = true
        defer { scanning = false }
        reattachHeld(context)
        var scanned: Set<Kind> = []
        var rounds = 0
        while let kind = Kind.allCases.first(where: { dirty.contains($0) }), rounds < 40 {
            rounds += 1
            let before = generation
            dirty.remove(kind)
            let work = signatureWork(kind, context)
            let found = await Task.detached(priority: .utility) { work() }.value
            guard engine != nil else { return }
            if generation != before {
                // Something arrived from iCloud meanwhile: this kind is read again.
                dirty.insert(kind)
                continue
            }
            known[kind] = found
            scanned.insert(kind)
            await Task.yield()
        }
        queueDifferences(scanned, context)
    }

    private func queueDifferences(_ kinds: Set<Kind>, _ context: ModelContext) {
        guard let engine, !kinds.isEmpty, !applying else { return }
        var saves: [CKSyncEngine.PendingRecordZoneChange] = []
        var deletes: [CKSyncEngine.PendingRecordZoneChange] = []
        var changedMeta = false

        for kind in kinds {
            for (name, sig) in known[kind] ?? [:] where meta[name]?.sig != sig {
                if meta[name]?.pendingSince == nil {
                    meta[name, default: Meta()].pendingSince = .now
                    changedMeta = true
                }
                saves.append(.saveRecord(Self.recordID(name)))
            }
        }

        // Gone from this device since the last sync.
        var gone = meta.keys.filter { name in
            guard let kind = Self.parse(name)?.0, kinds.contains(kind) else { return false }
            return known[kind]?[name] == nil
        }
        // An emptied list (a database that did not open, say) never empties iCloud.
        for kind in [Kind.task, .note, .report, .chat] where kinds.contains(kind) {
            let removed = gone.filter { Self.parse($0)?.0 == kind }
            if removed.count > 10, known[kind]?.isEmpty ?? true { gone.removeAll { Self.parse($0)?.0 == kind } }
        }
        for name in gone {
            // Looked at once more, one by one, before anything is removed from iCloud.
            guard let m = meta[name], localSignature(name) == nil else { continue }
            if name.hasPrefix(Kind.comment.rawValue + "-"), let extra = m.extra,
               let payload = try? Self.decoder.decode(CommentPayload.self, from: extra), !messageExists(payload, context) {
                // The e-mail left this device (deleted, moved, account removed): the note stays in iCloud.
                held[name] = payload
                known[.comment]?[name] = Self.commentSignature(text: payload.text, deletedAt: payload.deletedAt)
                saveHeld()
                continue
            }
            if m.system == nil {
                // Never reached iCloud.
                meta[name] = nil
                changedMeta = true
                engine.state.remove(pendingRecordZoneChanges: [.saveRecord(Self.recordID(name))])
            } else {
                deletes.append(.deleteRecord(Self.recordID(name)))
            }
        }
        if changedMeta { saveMeta() }
        guard !saves.isEmpty || !deletes.isEmpty else { return }
        engine.state.remove(pendingRecordZoneChanges: saves.compactMap {
            if case .saveRecord(let id) = $0 { return .deleteRecord(id) }
            return nil
        })
        engine.state.add(pendingRecordZoneChanges: saves + deletes)
    }

    private func messageExists(_ p: CommentPayload, _ context: ModelContext) -> Bool {
        let uid = p.uid
        return ((try? context.fetchCount(FetchDescriptor<MailMessage>(predicate: #Predicate<MailMessage> { $0.uid == uid }))) ?? 0) > 0
    }

    /// Copies everything of one kind on this device (no large content is read) and returns the work that turns the
    /// copies into signatures, which runs anywhere.
    private func signatureWork(_ kind: Kind, _ context: ModelContext) -> @Sendable () -> [String: String] {
        func signed<T: Encodable>(_ items: [(String, T)]) -> @Sendable () -> [String: String] {
            { Dictionary(items.map { ($0.0, Self.hash(Self.encode($0.1))) }, uniquingKeysWith: { a, _ in a }) }
        }
        switch kind {
        case .account:
            let all = (try? context.fetch(FetchDescriptor<MailAccount>())) ?? []
            return signed(all.map { (Self.name(.account, $0.id), Self.accountPayload($0)) })
        case .settings:
            return signed([("settings", Self.normalized(SettingsStore.shared.data))])
        case .task:
            let all = (try? context.fetch(FetchDescriptor<TaskItem>())) ?? []
            return signed(all.map { (Self.name(.task, $0.id), Self.taskRecord($0)) })
        case .note:
            let all = (try? context.fetch(FetchDescriptor<Note>())) ?? []
            let items = all.map { (Self.name(.note, $0.id), Self.noteText($0)) }
            return { Dictionary(items.map { ($0.0, Self.hash(Data($0.1.utf8))) }, uniquingKeysWith: { a, _ in a }) }
        case .report:
            let all = (try? context.fetch(FetchDescriptor<JournalEntry>())) ?? []
            return signed(all.map { (Self.name(.report, $0.id), Self.journalRecord($0)) })
        case .timer:
            return signed(ReportTimers.shared.running.map { (Self.name(.timer, $0.id), $0) })
        case .comment:
            let all = (try? context.fetch(FetchDescriptor<MailComment>())) ?? []
            var items = all.filter { $0.message != nil }.map { (Self.name(.comment, $0.id), $0.text, $0.deletedAt) }
            let here = Set(items.map(\.0))
            items += held.filter { !here.contains($0.key) }.map { ($0.key, $0.value.text, $0.value.deletedAt) }
            return { Dictionary(items.map { ($0.0, Self.commentSignature(text: $0.1, deletedAt: $0.2)) }, uniquingKeysWith: { a, _ in a }) }
        case .chat:
            let items = ChatArchive.shared.chats.map { (Self.name(.chat, $0.id), Self.chatText($0)) }
            return { Dictionary(items.map { ($0.0, Self.hash(Data($0.1.utf8))) }, uniquingKeysWith: { a, _ in a }) }
        case .memory:
            return signed([("memory", Self.normalized(MemoryService.shared.state))])
        }
    }

    /// The signature of one record as it is on this device now (nil: it is not here).
    private func localSignature(_ name: String) -> String? {
        guard let context, let (kind, id) = Self.parse(name) else { return nil }
        if kind == .note {
            guard let id, let n = fetch(Note.self, context, #Predicate<Note> { $0.id == id }) else { return nil }
            return Self.noteSignature(n)
        }
        return localPayload(name)?.sig
    }

    /// The content of one record as it is on this device, with its signature.
    private func localPayload(_ name: String) -> (data: Data, sig: String)? {
        guard let context, let (kind, id) = Self.parse(name) else { return nil }
        switch kind {
        case .settings:
            let data = Self.encode(Self.normalized(SettingsStore.shared.data))
            return (data, Self.hash(data))
        case .memory:
            let state = Self.normalized(MemoryService.shared.state)
            return (Self.encode(state), Self.hash(Self.encode(state)))
        case .account:
            guard let id, let a = fetch(MailAccount.self, context, #Predicate<MailAccount> { $0.id == id }) else { return nil }
            let data = Self.encode(Self.accountPayload(a))
            return (data, Self.hash(data))
        case .task:
            guard let id, let t = fetch(TaskItem.self, context, #Predicate<TaskItem> { $0.id == id }) else { return nil }
            let data = Self.encode(Self.taskRecord(t))
            return (data, Self.hash(data))
        case .note:
            guard let id, let n = fetch(Note.self, context, #Predicate<Note> { $0.id == id }) else { return nil }
            let record = BackupFile.NoteRecord(id: n.id, title: n.title, plainText: n.plainText, content: n.content,
                                               createdAt: n.createdAt, updatedAt: n.updatedAt, pinned: n.pinned,
                                               folder: n.folder.isEmpty ? nil : n.folder, deletedAt: n.deletedAt,
                                               style: n.styleRaw.isEmpty ? nil : n.styleRaw, locked: n.locked ? true : nil)
            return (Self.encode(record), Self.noteSignature(n))
        case .report:
            guard let id, let e = fetch(JournalEntry.self, context, #Predicate<JournalEntry> { $0.id == id }) else { return nil }
            let data = Self.encode(Self.journalRecord(e))
            return (data, Self.hash(data))
        case .timer:
            guard let t = ReportTimers.shared.running.first(where: { $0.id == id }) else { return nil }
            let data = Self.encode(t)
            return (data, Self.hash(data))
        case .comment:
            if let id, let c = fetch(MailComment.self, context, #Predicate<MailComment> { $0.id == id }), let m = c.message {
                let p = CommentPayload(id: c.id, text: c.text, createdAt: c.createdAt, deletedAt: c.deletedAt,
                                       uid: m.uid, accountID: m.accountID, messageID: m.messageIDHeader,
                                       subject: m.subject, from: m.fromAddress, date: m.date)
                return (Self.encode(p), Self.commentSignature(text: p.text, deletedAt: p.deletedAt))
            }
            guard let p = held[name] else { return nil }
            return (Self.encode(p), Self.commentSignature(text: p.text, deletedAt: p.deletedAt))
        case .chat:
            guard let chat = ChatArchive.shared.chats.first(where: { $0.id == id }) else { return nil }
            return (Self.encode(chat), Self.hash(Data(Self.chatText(chat).utf8)))
        }
    }

    private func fetch<T: PersistentModel>(_ type: T.Type, _ context: ModelContext, _ predicate: Predicate<T>) -> T? {
        var d = FetchDescriptor<T>(predicate: predicate)
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }

    // MARK: Records

    private func buildRecord(_ id: CKRecord.ID) -> CKRecord? {
        let name = id.recordName
        guard let (data, sig) = localPayload(name), let (kind, _) = Self.parse(name) else { return nil }
        let record = meta[name]?.system.flatMap(Self.decodeRecord) ?? CKRecord(recordType: Self.recordType, recordID: id)
        record.encryptedValues.setObject(kind.rawValue as NSString, forKey: "kind")
        if data.count > Self.inlineLimit {
            let url = Self.assetFolder.appendingPathComponent(name + ".json")
            guard (try? data.write(to: url, options: .atomic)) != nil else { return nil }
            record.setObject(CKAsset(fileURL: url), forKey: "asset")
            record.encryptedValues.setObject(nil, forKey: "data")
        } else {
            record.encryptedValues.setObject(data as NSData, forKey: "data")
            record.setObject(nil, forKey: "asset")
        }
        record.setObject(Date() as NSDate, forKey: "changedAt")
        sentSig[name] = sig
        if kind == .comment { meta[name, default: Meta()].extra = data }
        return record
    }

    /// The content of a record from iCloud.
    private static func payload(of record: CKRecord) -> Data? {
        if let asset = record.object(forKey: "asset") as? CKAsset, let url = asset.fileURL, let data = try? Data(contentsOf: url) {
            return data
        }
        return record.encryptedValues.object(forKey: "data") as? Data
    }

    private static func recordID(_ name: String) -> CKRecord.ID { CKRecord.ID(recordName: name, zoneID: zoneID) }
    private static func name(_ kind: Kind, _ id: UUID) -> String { "\(kind.rawValue)-\(id.uuidString)" }

    private static func parse(_ name: String) -> (Kind, UUID?)? {
        if let k = Kind(rawValue: name), k == .settings || k == .memory { return (k, nil) }
        guard let dash = name.firstIndex(of: "-"), let k = Kind(rawValue: String(name[..<dash])),
              let id = UUID(uuidString: String(name[name.index(after: dash)...])) else { return nil }
        return (k, id)
    }

    private static func encodeSystemFields(_ record: CKRecord) -> Data {
        let coder = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: coder)
        coder.finishEncoding()
        return coder.encodedData
    }

    private static func decodeRecord(_ data: Data) -> CKRecord? {
        guard let coder = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
        coder.requiresSecureCoding = true
        defer { coder.finishDecoding() }
        return CKRecord(coder: coder)
    }

    // MARK: Changes from iCloud

    private func apply(_ event: CKSyncEngine.Event.FetchedRecordZoneChanges) {
        guard let context else { return }
        applying = true
        generation += 1
        var addedAccounts = false
        var changed = false
        // Accounts and settings first: notes on e-mails and the rest may refer to them.
        func rank(_ record: CKRecord) -> Int {
            guard let kind = Self.parse(record.recordID.recordName)?.0 else { return 99 }
            return Kind.allCases.firstIndex(of: kind) ?? 99
        }
        let records = event.modifications.map(\.record).filter { $0.recordID.zoneID == Self.zoneID }.sorted { rank($0) < rank($1) }
        for record in records {
            let name = record.recordID.recordName
            guard let (kind, id) = Self.parse(name), let data = Self.payload(of: record) else { continue }
            let local = localPayload(name)
            if let local, local.data == data {
                // The same as here (often this device's own change coming back): nothing is written, nothing redrawn.
                meta[name, default: Meta()].system = Self.encodeSystemFields(record)
                meta[name]?.sig = local.sig
                meta[name]?.pendingSince = nil
                if kind == .comment { meta[name]?.extra = data }
                continue
            }
            let changedHere = local != nil && local?.sig != meta[name]?.sig
            let remoteTime = record.object(forKey: "changedAt") as? Date ?? record.modificationDate ?? .distantPast
            let keepLocal = changedHere && keepsLocal(kind, name: name, data: data, remoteTime: remoteTime, context: context)
            meta[name, default: Meta()].system = Self.encodeSystemFields(record)
            if keepLocal {
                // This device's newer change goes to iCloud on top of the record just received.
                if meta[name]?.pendingSince == nil { meta[name]?.pendingSince = .now }
                engine?.state.add(pendingRecordZoneChanges: [.saveRecord(record.recordID)])
                continue
            }
            if applyRecord(kind, id: id, name: name, data: data, context: context) == .accountAdded { addedAccounts = true }
            changed = true
            meta[name]?.pendingSince = nil
            if kind == .comment { meta[name]?.extra = data }
            // What this device has now is in step with iCloud.
            if let sig = localSignature(name) {
                meta[name]?.sig = sig
                known[kind]?[name] = sig
            }
        }
        for deletion in event.deletions where deletion.recordID.zoneID == Self.zoneID {
            let name = deletion.recordID.recordName
            if let (kind, id) = Self.parse(name) {
                removeLocal(kind, id: id, name: name, context: context)
                known[kind]?[name] = nil
                changed = true
            }
            meta[name] = nil
        }
        if changed { try? context.save() }
        applying = false
        saveMeta()
        if changed { saveHeld() }
        if addedAccounts, let mail { Task { await mail.refreshAll() } }
    }

    /// Both sides changed the same item: true when this device's copy is the newer one.
    private func keepsLocal(_ kind: Kind, name: String, data: Data, remoteTime: Date, context: ModelContext) -> Bool {
        switch kind {
        case .note:
            guard let r = try? Self.decoder.decode(BackupFile.NoteRecord.self, from: data) else { return false }
            let rid = r.id
            guard let n = fetch(Note.self, context, #Predicate<Note> { $0.id == rid }) else { return false }
            return n.updatedAt > r.updatedAt
        case .chat:
            guard let r = try? Self.decoder.decode(SavedChat.self, from: data),
                  let mine = ChatArchive.shared.chats.first(where: { $0.id == r.id }) else { return false }
            return mine.updated > r.updated
        case .settings:
            // A device that never synced takes the settings it finds in iCloud.
            guard meta[name]?.sig != nil else { return false }
            return (meta[name]?.pendingSince ?? .distantPast) > remoteTime
        case .memory:
            // Merged: nothing is lost on either side.
            if let r = try? Self.decoder.decode(MemoryState.self, from: data) { MemoryService.shared.merge(r) }
            return true
        default:
            guard meta[name]?.sig != nil else { return false }
            return (meta[name]?.pendingSince ?? .distantPast) > remoteTime
        }
    }

    private enum Applied { case done, accountAdded, skipped }

    private func applyRecord(_ kind: Kind, id: UUID?, name: String, data: Data, context: ModelContext) -> Applied {
        let d = Self.decoder
        switch kind {
        case .settings:
            guard var s = try? d.decode(SettingsData.self, from: data) else { return .skipped }
            s.syncTasksToReminders = SettingsStore.shared.data.syncTasksToReminders
            if s != SettingsStore.shared.data { SettingsStore.shared.data = s }
        case .memory:
            guard let s = try? d.decode(MemoryState.self, from: data) else { return .skipped }
            if meta[name]?.sig == nil { MemoryService.shared.merge(s) } else { MemoryService.shared.replace(s) }
        case .account:
            guard let p = try? d.decode(AccountPayload.self, from: data) else { return .skipped }
            return applyAccount(p, context: context)
        case .task:
            guard let r = try? d.decode(BackupFile.TaskRecord.self, from: data) else { return .skipped }
            let rid = r.id
            let t = fetch(TaskItem.self, context, #Predicate<TaskItem> { $0.id == rid }) ?? {
                let t = TaskItem(title: r.title)
                t.id = r.id
                context.insert(t)
                return t
            }()
            t.title = r.title; t.notes = r.notes; t.dueDate = r.dueDate; t.isDone = r.isDone; t.priority = r.priority
            t.createdAt = r.createdAt; t.sourceMessageUID = r.sourceMessageUID; t.sourceSubject = r.sourceSubject
            t.category = r.category; t.isCancelled = r.isCancelled ?? false; t.importance = r.importance
            t.completedAt = r.completedAt; t.deletedAt = r.deletedAt; t.remindAt = r.remindAt
        case .note:
            guard let r = try? d.decode(BackupFile.NoteRecord.self, from: data) else { return .skipped }
            let rid = r.id
            let n = fetch(Note.self, context, #Predicate<Note> { $0.id == rid }) ?? {
                let n = Note()
                n.id = r.id
                context.insert(n)
                return n
            }()
            n.title = r.title; n.plainText = r.plainText; n.content = r.content
            n.createdAt = r.createdAt; n.updatedAt = r.updatedAt; n.pinned = r.pinned; n.folder = r.folder ?? ""
            n.deletedAt = r.deletedAt
            n.styleRaw = r.style ?? ""; n.locked = r.locked ?? false
        case .report:
            guard let r = try? d.decode(BackupFile.JournalRecord.self, from: data) else { return .skipped }
            let rid = r.id
            let e = fetch(JournalEntry.self, context, #Predicate<JournalEntry> { $0.id == rid }) ?? {
                let e = JournalEntry(start: r.start, end: r.end, title: r.title)
                e.id = r.id
                context.insert(e)
                return e
            }()
            e.start = r.start; e.end = r.end; e.title = r.title; e.note = r.note; e.categoryID = r.categoryID
            e.linksJSON = r.links ?? ""
            e.moreTags = r.moreTags ?? []
            if let created = r.createdAt { e.createdAt = created }
        case .timer:
            guard let t = try? d.decode(ReportTimer.self, from: data) else { return .skipped }
            if ReportTimers.shared.running.contains(where: { $0.id == t.id }) {
                ReportTimers.shared.update(t)
            } else {
                ReportTimers.shared.restore(t, colorHex: SettingsStore.shared.journalCategory(t.categoryID).colorHex)
            }
        case .comment:
            guard let p = try? d.decode(CommentPayload.self, from: data) else { return .skipped }
            let cid = p.id
            if let c = fetch(MailComment.self, context, #Predicate<MailComment> { $0.id == cid }) {
                c.text = p.text
                c.deletedAt = p.deletedAt
            } else if let m = message(for: p, context: context) {
                attach(p, to: m, context: context)
                held[name] = nil
            } else {
                held[name] = p
            }
        case .chat:
            guard let chat = try? d.decode(SavedChat.self, from: data) else { return .skipped }
            ChatArchive.shared.merge(chat)
        }
        return .done
    }

    /// One account per login on all devices: the one added first (earliest) wins, everywhere the same way.
    private func applyAccount(_ p: AccountPayload, context: ModelContext) -> Applied {
        let r = p.account
        let id = r.id
        let all = (try? context.fetch(FetchDescriptor<MailAccount>())) ?? []
        var added = false
        let a: MailAccount
        if let same = all.first(where: { $0.id == id }) {
            a = same
        } else if let twin = all.first(where: { $0.kindRaw == r.kind && $0.email.lowercased() == r.email.lowercased()
                                                && $0.username.lowercased() == r.username.lowercased() }) {
            let theirsFirst = p.createdAt < twin.createdAt || (p.createdAt == twin.createdAt && id.uuidString < twin.id.uuidString)
            guard theirsFirst else {
                // This device's account stays; the other copy is removed from iCloud (and from the other device).
                engine?.state.add(pendingRecordZoneChanges: [.deleteRecord(Self.recordID(Self.name(.account, id)))])
                return .skipped
            }
            // The other device's account stays: it takes this device's password, then replaces this copy.
            if Keychain.get(AccountSnapshot.secretKey(for: id)) == nil, let secret = Keychain.get(twin.secretKey) {
                Keychain.set(secret, for: AccountSnapshot.secretKey(for: id))
            }
            mail?.removeAccount(twin)
            a = MailAccount(id: id, displayName: r.displayName, email: r.email, kind: .imap)
            context.insert(a)
            added = true
        } else {
            a = MailAccount(id: id, displayName: r.displayName, email: r.email, kind: .imap)
            context.insert(a)
            added = true
        }
        a.displayName = r.displayName; a.email = r.email; a.username = r.username; a.kindRaw = r.kind
        a.incomingHost = r.incomingHost; a.incomingPort = r.incomingPort; a.incomingSecurityRaw = r.incomingSecurity
        a.outgoingHost = r.outgoingHost; a.outgoingPort = r.outgoingPort; a.outgoingSecurityRaw = r.outgoingSecurity
        a.jmapSessionURL = r.jmapSessionURL; a.signature = r.signature; a.colorHex = r.colorHex; a.sortOrder = r.sortOrder
        a.createdAt = p.createdAt
        if !added { mail?.resetProvider(a.id) }
        return added ? .accountAdded : .done
    }

    /// Removed on another device.
    private func removeLocal(_ kind: Kind, id: UUID?, name: String, context: ModelContext) {
        switch kind {
        case .settings, .memory:
            break
        case .account:
            guard let id, let a = fetch(MailAccount.self, context, #Predicate<MailAccount> { $0.id == id }) else { return }
            mail?.removeAccount(a)
        case .task:
            if let id, let t = fetch(TaskItem.self, context, #Predicate<TaskItem> { $0.id == id }) { context.delete(t) }
        case .note:
            if let id, let n = fetch(Note.self, context, #Predicate<Note> { $0.id == id }) { context.delete(n) }
        case .report:
            if let id, let e = fetch(JournalEntry.self, context, #Predicate<JournalEntry> { $0.id == id }) { context.delete(e) }
        case .timer:
            // Finished or discarded on the other device (a finished one arrives as a report entry).
            if let id { ReportTimers.shared.discard(id) }
        case .comment:
            held[name] = nil
            if let id, let c = fetch(MailComment.self, context, #Predicate<MailComment> { $0.id == id }) { context.delete(c) }
        case .chat:
            if let id { ChatArchive.shared.delete([id]) }
        }
    }

    // MARK: Notes on e-mails that are not on this device

    private func message(for p: CommentPayload, context: ModelContext) -> MailMessage? {
        let uid = p.uid
        if let m = fetch(MailMessage.self, context, #Predicate<MailMessage> { $0.uid == uid }) { return m }
        guard let messageID = p.messageID, !messageID.isEmpty else { return nil }
        let subject = p.subject
        let candidates = (try? context.fetch(FetchDescriptor<MailMessage>(predicate: #Predicate<MailMessage> { $0.subject == subject }))) ?? []
        return candidates.first { $0.messageIDHeader == messageID && $0.mailboxRole != "trash" } ?? candidates.first { $0.messageIDHeader == messageID }
    }

    private func attach(_ p: CommentPayload, to m: MailMessage, context: ModelContext) {
        let c = MailComment(text: p.text, message: m)
        c.id = p.id
        c.createdAt = p.createdAt
        c.deletedAt = p.deletedAt
        context.insert(c)
    }

    /// Gives held notes to their e-mails once these are on this device (at most twice a minute).
    private func reattachHeld(_ context: ModelContext) {
        guard !held.isEmpty, Date.now.timeIntervalSince(lastReattach) > 30 else { return }
        lastReattach = .now
        var changed = false
        applying = true
        for (name, p) in held {
            let cid = p.id
            if fetch(MailComment.self, context, #Predicate<MailComment> { $0.id == cid }) != nil {
                held[name] = nil
                changed = true
            } else if let m = message(for: p, context: context) {
                attach(p, to: m, context: context)
                held[name] = nil
                changed = true
            }
        }
        if changed { try? context.save() }
        applying = false
        if changed { saveHeld() }
    }

    // MARK: Record contents

    private static func accountPayload(_ a: MailAccount) -> AccountPayload {
        AccountPayload(account: .init(id: a.id, displayName: a.displayName, email: a.email, username: a.username, kind: a.kindRaw,
                                      incomingHost: a.incomingHost, incomingPort: a.incomingPort, incomingSecurity: a.incomingSecurityRaw,
                                      outgoingHost: a.outgoingHost, outgoingPort: a.outgoingPort, outgoingSecurity: a.outgoingSecurityRaw,
                                      jmapSessionURL: a.jmapSessionURL, signature: a.signature, colorHex: a.colorHex, sortOrder: a.sortOrder),
                       createdAt: a.createdAt)
    }

    private static func taskRecord(_ t: TaskItem) -> BackupFile.TaskRecord {
        .init(id: t.id, title: t.title, notes: t.notes, dueDate: t.dueDate, isDone: t.isDone, priority: t.priority,
              createdAt: t.createdAt, sourceMessageUID: t.sourceMessageUID, sourceSubject: t.sourceSubject, category: t.category,
              isCancelled: t.isCancelled ? true : nil, importance: t.importance, completedAt: t.completedAt, deletedAt: t.deletedAt, remindAt: t.remindAt)
    }

    private static func journalRecord(_ e: JournalEntry) -> BackupFile.JournalRecord {
        .init(id: e.id, start: e.start, end: e.end, title: e.title, note: e.note, categoryID: e.categoryID,
              links: e.linksJSON.isEmpty ? nil : e.linksJSON, createdAt: e.createdAt,
              moreTags: e.moreTagsRaw.isEmpty ? nil : e.moreTags)
    }

    private static func noteText(_ n: Note) -> String {
        "\(n.updatedAt.timeIntervalSinceReferenceDate)|\(n.pinned)|\(n.folder)|\(n.deletedAt?.timeIntervalSinceReferenceDate ?? 0)|\(n.title)|\(n.plainText.count)|\(n.locked)|\(n.styleRaw)"
    }

    private static func noteSignature(_ n: Note) -> String { hash(Data(noteText(n).utf8)) }

    private static func chatText(_ chat: SavedChat) -> String {
        "\(chat.updated.timeIntervalSinceReferenceDate)|\(chat.entries.count)|\(chat.title)|\(chat.messageUID ?? "")"
    }

    nonisolated private static func commentSignature(text: String, deletedAt: Date?) -> String {
        hash(Data("\(text)|\(deletedAt?.timeIntervalSinceReferenceDate ?? 0)".utf8))
    }

    /// Settings that belong to this device only are left out (Reminders: one device adds them, iCloud brings them to the others).
    private static func normalized(_ s: SettingsData) -> SettingsData {
        var s = s
        s.syncTasksToReminders = false
        return s
    }

    private static func normalized(_ m: MemoryState) -> MemoryState {
        var m = m
        m.lastError = nil
        return m
    }

    nonisolated private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return e
    }()
    private static let decoder = JSONDecoder()

    nonisolated private static func encode<T: Encodable>(_ value: T) -> Data { (try? encoder.encode(value)) ?? Data() }

    nonisolated private static func hash(_ data: Data) -> String {
        let digits = Array("0123456789abcdef".utf8)
        var out: [UInt8] = []
        out.reserveCapacity(32)
        for byte in SHA256.hash(data: data).prefix(16) {
            out.append(digits[Int(byte >> 4)])
            out.append(digits[Int(byte & 15)])
        }
        return String(decoding: out, as: UTF8.self)
    }

    // MARK: Files

    private static var folder: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("CloudSync", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    private static var stateURL: URL { folder.appendingPathComponent("engine-state.json") }
    private static var metaURL: URL { folder.appendingPathComponent("records.json") }
    private static var heldURL: URL { folder.appendingPathComponent("held-notes.json") }
    private static var assetFolder: URL {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("CloudSync", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func loadState() -> CKSyncEngine.State.Serialization? {
        guard let data = try? Data(contentsOf: Self.stateURL) else { return nil }
        return try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: data)
    }

    private func saveState(_ state: CKSyncEngine.State.Serialization) {
        let url = Self.stateURL
        Self.files.async {
            if let data = try? JSONEncoder().encode(state) { try? data.write(to: url, options: .atomic) }
        }
    }

    private func loadMeta() {
        guard !metaLoaded else { return }
        metaLoaded = true
        if let data = try? Data(contentsOf: Self.metaURL), let m = try? JSONDecoder().decode([String: Meta].self, from: data) { meta = m }
        if let data = try? Data(contentsOf: Self.heldURL), let h = try? JSONDecoder().decode([String: CommentPayload].self, from: data) { held = h }
    }

    private func saveMeta() {
        guard !metaSavePlanned else { return }
        metaSavePlanned = true
        // Many small changes come at once: one file for all of them, a moment later.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            MainActor.assumeIsolated {
                self.metaSavePlanned = false
                Self.write(self.meta, to: Self.metaURL)
            }
        }
    }

    private func saveHeld() { Self.write(held, to: Self.heldURL) }

    private static func write<T: Encodable>(_ value: T, to url: URL) {
        files.async {
            if let data = try? JSONEncoder().encode(value) {
                try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
        }
    }
}

// MARK: - The sync engine's questions and news

extension CloudSync: CKSyncEngineDelegate {
    func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        guard syncEngine === engine else { return }
        switch event {
        case .stateUpdate(let e):
            saveState(e.stateSerialization)
        case .accountChange(let e):
            switch e.changeType {
            case .signIn:
                // Signed in (again): everything on this device goes up after what iCloud has came down.
                meta = [:]
                dirty = Set(Kind.allCases)
                initialFetchDone = false
                saveMeta()
                syncEngine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: Self.zoneID))])
                // Not from inside this callback: the engine would stop the app.
                requestSync()
            case .signOut:
                stop(resetState: true)
                status = .noAccount
            case .switchAccounts:
                // Another person's iCloud: nothing is mixed. Sync stays off until it is turned on again.
                UserDefaults.standard.set(false, forKey: Self.enabledKey)
                enabledVersion += 1
                stop(resetState: true)
                status = .off
                notice = String(localized: "The iCloud account on this device changed, so sync was turned off. Everything on this device was kept. Turn sync on again to use the new account.")
            @unknown default:
                break
            }
        case .fetchedDatabaseChanges(let e):
            for deletion in e.deletions where deletion.zoneID == Self.zoneID {
                if deletion.reason == .encryptedDataReset {
                    // iCloud's encryption keys were reset: everything on this device is uploaded again.
                    meta = [:]
                    saveMeta()
                    syncEngine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: Self.zoneID))])
                    noteLocalChange()
                } else {
                    // Nameh's data was removed from iCloud (in the Settings app or on another device).
                    UserDefaults.standard.set(false, forKey: Self.enabledKey)
                    enabledVersion += 1
                    stop(resetState: true)
                    status = .off
                    notice = String(localized: "Nameh's data was removed from iCloud, so sync was turned off. Everything on this device was kept. Turn sync on again to upload it.")
                }
            }
        case .fetchedRecordZoneChanges(let e):
            apply(e)
        case .sentDatabaseChanges(let e):
            for failure in e.failedZoneSaves {
                status = .failed(Self.describe(failure.error))
            }
        case .sentRecordZoneChanges(let e):
            sent(e, syncEngine: syncEngine)
        case .willFetchChanges, .willSendChanges:
            status = .syncing
        case .didFetchChanges:
            // Only after the very first fetch: what is on this device goes up. Doing this after every fetch started
            // the next one two seconds later, again and again (17.0).
            let first = !initialFetchDone
            initialFetchDone = true
            lastSync = .now
            settle()
            if first { noteLocalChange() }
        case .didSendChanges:
            lastSync = .now
            settle()
        case .willFetchRecordZoneChanges, .didFetchRecordZoneChanges:
            break
        @unknown default:
            break
        }
    }

    private func settle() {
        switch status {
        case .syncing, .starting: status = .upToDate
        default: break
        }
    }

    private func sent(_ e: CKSyncEngine.Event.SentRecordZoneChanges, syncEngine: CKSyncEngine) {
        for record in e.savedRecords {
            let name = record.recordID.recordName
            meta[name, default: Meta()].system = Self.encodeSystemFields(record)
            if let sig = sentSig.removeValue(forKey: name) { meta[name]?.sig = sig }
            meta[name]?.pendingSince = nil
            try? FileManager.default.removeItem(at: Self.assetFolder.appendingPathComponent(name + ".json"))
        }
        var retry: [CKSyncEngine.PendingRecordZoneChange] = []
        var zoneMissing = false
        for failure in e.failedRecordSaves {
            let record = failure.record
            let name = record.recordID.recordName
            sentSig[name] = nil
            switch failure.error.code {
            case .serverRecordChanged:
                // Changed in iCloud meanwhile: decide between the two like for a change that came in.
                guard let server = failure.error.serverRecord else { retry.append(.saveRecord(record.recordID)); continue }
                meta[name, default: Meta()].system = Self.encodeSystemFields(server)
                if let context, let (kind, id) = Self.parse(name), let data = Self.payload(of: server),
                   !keepsLocal(kind, name: name, data: data, remoteTime: server.object(forKey: "changedAt") as? Date ?? .distantPast, context: context) {
                    applying = true
                    _ = applyRecord(kind, id: id, name: name, data: data, context: context)
                    try? context.save()
                    applying = false
                    generation += 1
                    let sig = localSignature(name)
                    meta[name]?.sig = sig
                    known[kind]?[name] = sig
                    meta[name]?.pendingSince = nil
                } else {
                    retry.append(.saveRecord(record.recordID))
                }
            case .zoneNotFound:
                zoneMissing = true
                retry.append(.saveRecord(record.recordID))
            case .unknownItem:
                // Gone from iCloud: save it again as a new record.
                meta[name]?.system = nil
                retry.append(.saveRecord(record.recordID))
            case .quotaExceeded:
                status = .paused(String(localized: "Your iCloud storage is full. Sync continues when there is space again."))
            case .networkFailure, .networkUnavailable, .serviceUnavailable, .requestRateLimited, .zoneBusy, .batchRequestFailed:
                // The engine tries these again by itself; the next look at this device's changes queues anything left.
                break
            default:
                status = .failed(Self.describe(failure.error))
            }
        }
        for id in e.deletedRecordIDs { meta[id.recordName] = nil }
        for (id, error) in e.failedRecordDeletes where error.code == .unknownItem { meta[id.recordName] = nil }
        if zoneMissing { syncEngine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: Self.zoneID))]) }
        if !retry.isEmpty { syncEngine.state.add(pendingRecordZoneChanges: retry) }
        saveMeta()
    }

    func nextRecordZoneChangeBatch(_ context: CKSyncEngine.SendChangesContext, syncEngine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
        guard syncEngine === engine else { return nil }
        let pending = syncEngine.state.pendingRecordZoneChanges.filter { context.options.scope.contains($0) }
        var saves: [CKRecord] = []
        var deletes: [CKRecord.ID] = []
        var bytes = 0
        var dropped: [CKSyncEngine.PendingRecordZoneChange] = []
        for change in pending {
            if saves.count + deletes.count >= 150 || bytes > 2_500_000 { break }
            switch change {
            case .saveRecord(let id):
                if let record = buildRecord(id) {
                    saves.append(record)
                    bytes += (record.encryptedValues.object(forKey: "data") as? Data)?.count ?? 1000
                } else {
                    // No longer on this device.
                    dropped.append(change)
                }
            case .deleteRecord(let id):
                deletes.append(id)
            @unknown default:
                break
            }
        }
        if !dropped.isEmpty { syncEngine.state.remove(pendingRecordZoneChanges: dropped) }
        saveMeta()
        guard !saves.isEmpty || !deletes.isEmpty else { return nil }
        return CKSyncEngine.RecordZoneChangeBatch(recordsToSave: saves, recordIDsToDelete: deletes, atomicByZone: false)
    }
}
