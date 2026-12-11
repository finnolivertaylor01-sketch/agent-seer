import AgentSeerCore
import AppKit
import SwiftUI

/// Who makes an agent: the expanded view groups runs by it. Only Claude Code
/// reports to Agent Seer today, so every real run is Claude; test agents
/// cycle through the others to show the grouping.
enum AgentCompany: CaseIterable {
    case claude, chatGPT, gemini

    var title: String {
        switch self {
        case .claude: "Claude"
        case .chatGPT: "ChatGPT"
        case .gemini: "Gemini"
        }
    }
}

/// What sort of agent a run is, shown as an icon in its small bubble.
enum AgentKind: CaseIterable {
    case code, chat, design

    var title: String {
        switch self {
        case .code: "Claude Code"
        case .chat: "Chat"
        case .design: "Design"
        }
    }

    var symbol: String {
        switch self {
        case .code: "chevron.left.forwardslash.chevron.right"
        case .chat: "bubble.left.and.text.bubble.right"
        case .design: "paintbrush.pointed"
        }
    }
}
