import AgentSeerCore
import Foundation

/// Which Code session you last opened in the Claude app.
///
/// Claude keeps a small record per Code session in
/// ~/Library/Application Support/Claude/claude-code-sessions. Only these fields are
/// read: `cliSessionId` (the id the hooks see), `lastFocusedAt`, `isArchived`,
/// `title` (the session's name, so renames in Claude show here) and
/// `forkedFromSessionId` (the session a branch was made from). Nothing
/// else (no conversation) is read or kept. This is Claude's internal
/// format: if it changes, this finds nothing and every bubble simply stays visible.
@MainActor
@Observable
final class ClaudeFocus {
    static let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Claude/claude-code-sessions", isDirectory: true)

    /// Hook session id of the Code session you opened most recently in Claude.
    private(set) var lastFocusedSessionID: String?

    /// Claude's own id for a Code session (its record's file name, "local_…"),
    /// by hook session id: used to open that session from a click.
    @ObservationIgnored private(set) var desktopIDs: [String: String] = [:]

    private struct Record {
        var modified: Date
        var sessionID: String?
        var focusedAt: Double
        /// The name you see in Claude (it follows renames).
        var title: String?
        /// A branch: the Claude id ("local_…") of the session it came from.
        var forkedFrom: String? = nil
    }

    /// A branch's original run, by hook session id (both ways hook ids).
    private(set) var parents: [String: String] = [:]

    /// Each Code session's name as Claude shows it, by hook session id.
    private(set) var titles: [String: String] = [:]

    @ObservationIgnored private var records: [URL: Record] = [:]
    @ObservationIgnored private var watcher: FolderWatcher?

    func start() {
        guard FileManager.default.fileExists(atPath: Self.folder.path) else { return }
        reload()
        watcher = FolderWatcher(url: Self.folder) { [weak self] in self?.reload() }
    }

    func reload() {
        let fm = FileManager.default
        guard let walker = fm.enumerator(at: Self.folder, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        var seen: [URL: Record] = [:]
        for case let url as URL in walker where url.lastPathComponent.hasPrefix("local_") && url.pathExtension == "json" {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            // Re-read only records that changed.
            if let cached = records[url], cached.modified == modified {
                seen[url] = cached
            } else if let record = Self.read(url, modified: modified) {
                seen[url] = record
            }
        }
        records = seen
        var ids: [String: String] = [:]
        for (url, record) in seen {
            if let sid = record.sessionID { ids[sid] = url.deletingPathExtension().lastPathComponent }
        }
        desktopIDs = ids
        var names: [String: String] = [:]
        for record in seen.values { if let sid = record.sessionID, let t = record.title { names[sid] = t } }
        if names != titles { titles = names }
        let cliByDesktop = Dictionary(ids.map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        var branches: [String: String] = [:]
        for record in seen.values {
            if let sid = record.sessionID, let from = record.forkedFrom, let parent = cliByDesktop[from], parent != sid {
                branches[sid] = parent
            }
        }
        if branches != parents { parents = branches }
        let latest = seen.values.filter { $0.sessionID != nil }.max { $0.focusedAt < $1.focusedAt }
        if latest?.sessionID != lastFocusedSessionID {
            lastFocusedSessionID = latest?.sessionID
        }
    }

    private static func read(_ url: URL, modified: Date) -> Record? {
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        if json["isArchived"] as? Bool == true {
            return Record(modified: modified, sessionID: nil, focusedAt: 0)
        }
        return Record(
            modified: modified,
            sessionID: json["cliSessionId"] as? String,
            focusedAt: (json["lastFocusedAt"] as? NSNumber)?.doubleValue ?? 0,
            title: (json["title"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            forkedFrom: json["forkedFromSessionId"] as? String
        )
    }
}
