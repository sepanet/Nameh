import Foundation
import MetricKit

/// Collects crash and hang reports that iOS hands to the app (MetricKit) on the next launch,
/// so they can be read and sent from Settings › Crash reports.
final class CrashReports: NSObject, MXMetricManagerSubscriber {
    static let shared = CrashReports()

    struct Report: Identifiable, Hashable {
        let url: URL
        let date: Date
        let kind: String
        let summary: String
        var id: URL { url }
    }

    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("CrashReports", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func start() {
        MXMetricManager.shared.add(self)
        // Reports delivered while the app was not listening.
        save(MXMetricManager.shared.pastDiagnosticPayloads)
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) { save(payloads) }

    private func save(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            let crashes = payload.crashDiagnostics?.count ?? 0
            let hangs = payload.hangDiagnostics?.count ?? 0
            guard crashes + hangs > 0 else { continue }
            let stamp = Int(payload.timeStampEnd.timeIntervalSince1970)
            let url = Self.directory.appendingPathComponent("report-\(stamp).json")
            try? payload.jsonRepresentation().write(to: url, options: .atomic)
        }
        DispatchQueue.main.async { NotificationCenter.default.post(name: .crashReportsChanged, object: nil) }
    }

    static func all() -> [Report] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap(read).sorted { $0.date > $1.date }
    }

    private static func read(_ url: URL) -> Report? {
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let stamp = Double(url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "report-", with: "")) ?? 0
        let crashes = json["crashDiagnostics"] as? [[String: Any]] ?? []
        let hangs = json["hangDiagnostics"] as? [[String: Any]] ?? []
        let kind = crashes.isEmpty ? "Hang" : "Crash"
        var summary = ""
        if let meta = crashes.first?["diagnosticMetaData"] as? [String: Any] {
            let parts = [meta["exceptionType"], meta["signal"], meta["terminationReason"], meta["appVersion"], meta["appBuildVersion"]]
                .compactMap { $0.map { "\($0)" } }
            summary = parts.joined(separator: " · ")
        } else if let meta = hangs.first?["diagnosticMetaData"] as? [String: Any] {
            summary = ["\(meta["hangDuration"] ?? "")", "\(meta["appVersion"] ?? "")"].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        return Report(url: url, date: Date(timeIntervalSince1970: stamp), kind: kind, summary: summary)
    }

    static func delete(_ report: Report) { try? FileManager.default.removeItem(at: report.url) }
    static func deleteAll() { all().forEach(delete) }
}

extension Notification.Name {
    static let crashReportsChanged = Notification.Name("CrashReportsChanged")
}
