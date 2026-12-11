import AgentSeerCore
import CoreServices
import Foundation

/// Live list of Claude Code sessions, read from ~/.agenthands/sessions/*.jsonl.
/// Re-reads when FSEvents reports a change. Never polls for state.
@MainActor
@Observable
final class SessionStore {
    static let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".agenthands/sessions", isDirectory: true)

    private(set) var sessions: [Session] = []

    @ObservationIgnored private var watcher: FolderWatcher?
    @ObservationIgnored private var deadCheckTimer: Timer?

    func start() {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        reload()
        watcher = FolderWatcher(url: Self.folder) { [weak self] in self?.reload() }
        // A process can die without SessionEnd (terminal closed, crash). That makes
        // no file change, so check now and then. This only clears dead sessions;
        // it never guesses state.
        deadCheckTimer = Timer.scheduledTimer(withTimeInterval: Config.deadSessionCheckSeconds, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    /// Per file: how far it's been read, and the session so far. A change
    /// reads only the new lines (files only ever grow), not the whole history.
    @ObservationIgnored private var read: [String: (offset: UInt64, session: Session)] = [:]

    func reload() {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? []
        var live: [Session] = []
        var seen: Set<String> = []
        for file in files where file.pathExtension == "jsonl" {
            let id = file.deletingPathExtension().lastPathComponent
            guard let session = Self.advance(file: file, id: id, from: read[id]) else { continue }
            if session.session.ended || !Self.isAlive(session.session.pid) {
                try? fm.removeItem(at: file)
                read[id] = nil
                continue
            }
            read[id] = session
            seen.insert(id)
            live.append(session.session)
        }
        read = read.filter { seen.contains($0.key) }
        live.sort { ($0.lastEventTime ?? 0) > ($1.lastEventTime ?? 0) }
        if live != sessions {
            sessions = live
            #if DEBUG
            print("[sessions]", live.map { "\($0.folderName)=\($0.state.rawValue)" }.joined(separator: " "))
            #endif
        }
    }

    /// Reads a session file's lines added since `previous` (whole lines only;
    /// a half-written last line waits for next time). Starts over if the file
    /// got shorter (replaced).
    private static func advance(file: URL, id: String, from previous: (offset: UInt64, session: Session)?)
        -> (offset: UInt64, session: Session)? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        var start = previous?.offset ?? 0
        var session = previous?.session ?? Session(id: id)
        if size < start { start = 0; session = Session(id: id) }
        guard size > start else { return (start, session) }
        try? handle.seek(toOffset: start)
        guard let data = try? handle.readToEnd(), let lastNewline = data.lastIndex(of: UInt8(ascii: "\n")) else {
            return (start, session)
        }
        let whole = data[data.startIndex...lastNewline]
        for event in SessionMachine.parse(jsonl: String(decoding: whole, as: UTF8.self)) {
            session = SessionMachine.apply(event, to: session)
        }
        return (start + UInt64(whole.count), session)
    }

    /// Unknown pid counts as alive: only remove a session when we're sure it's gone.
    private static func isAlive(_ pid: Int32?) -> Bool {
        guard let pid, pid > 1 else { return true }
        return kill(pid, 0) == 0 || errno == EPERM
    }
}

/// Thin FSEvents wrapper: calls `onChange` on the main thread when anything
/// inside the folder is created, modified or removed.
@MainActor
final class FolderWatcher {
    private var stream: FSEventStreamRef?
    private let onChange: @MainActor () -> Void

    init(url: URL, onChange: @escaping @MainActor () -> Void) {
        self.onChange = onChange
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated { watcher.onChange() }
        }
        stream = FSEventStreamCreate(
            nil,
            callback,
            &context,
            [url.path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            Config.watcherLatencySeconds,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        )
        if let stream {
            FSEventStreamSetDispatchQueue(stream, .main)
            FSEventStreamStart(stream)
        }
    }

    isolated deinit {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }
}
