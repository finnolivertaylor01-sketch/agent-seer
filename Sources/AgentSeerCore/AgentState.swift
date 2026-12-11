/// What one agent (one Claude Code session) is doing.
public enum AgentState: String, CaseIterable, Sendable, Codable {
    case idle
    case working
    case finished
    case needsInput
    case error

    /// Higher = needs me more: needs input (orange) > finished (green) >
    /// error (red) > working > idle.
    public var priority: Int {
        switch self {
        case .needsInput: 4
        case .finished: 3
        case .error: 2
        case .working: 1
        case .idle: 0
        }
    }

}
