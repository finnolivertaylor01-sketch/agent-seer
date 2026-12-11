import Foundation

/// Which sessions the front window is showing, so only their bubbles hide.
///
/// Claude's window title is the title of the Code session on screen (in Chat it's
/// just "Claude"), and Claude Code sets terminal titles to the session title too.
/// Pure.
public enum ViewedSession {
    /// - Parameters:
    ///   - windowTitle: title of the front window.
    ///   - hosted: sessions running inside the front app.
    /// - Returns: ids of the hosted sessions the window is showing. Empty when
    ///   unsure, so bubbles stay visible rather than risk hiding a change.
    public static func match(windowTitle: String?, hosted: [Session]) -> Set<String> {
        guard let windowTitle else { return [] }
        let window = normalize(windowTitle)
        guard !window.isEmpty else { return [] }
        let matches = hosted.filter { session in
            guard let title = session.title.map(normalize), title.count >= 3 else { return false }
            // Exact, or the title within a longer terminal title ("✳ agent build — 80×24").
            return window == title || window.contains(title)
        }
        return Set(matches.map(\.id))
    }

    /// Inside the Claude app: hide the bubble of the Code session you last opened,
    /// but only while it's calm (working or idle). If it finishes, needs input or
    /// fails, its bubble shows even then: Claude can't tell us whether you're on
    /// that session or in Chat, and those are the moments you mustn't miss.
    /// - Parameters:
    ///   - lastFocusedID: Claude's most recently opened Code session (hook session id).
    ///   - hosted: sessions running inside the front app.
    public static func lastOpened(_ lastFocusedID: String?, hosted: [Session]) -> Set<String> {
        guard let lastFocusedID,
              let session = hosted.first(where: { $0.id == lastFocusedID }),
              calmStates.contains(session.state)
        else { return [] }
        return [lastFocusedID]
    }

    /// States quiet enough to hide while you might be looking at that session.
    public static let calmStates: Set<AgentState> = [.working, .idle]

    /// Lowercase, without leading status symbols like "✳ " and outer spaces.
    static func normalize(_ text: String) -> String {
        let trimmed = text.drop { !$0.isLetter && !$0.isNumber }
        return String(trimmed).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
