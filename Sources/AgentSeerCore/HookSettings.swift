import Foundation

/// The hook script and the settings.json edits that register it.
/// Pure JSON-in, JSON-out so it can be tested without touching ~/.claude.
public enum HookSettings {
    /// How our entries are recognised in settings.json (for update and removal).
    public static let marker = ".agenthands/hook.sh"
    /// The command Claude Code runs. Quoted so a home path with spaces works.
    public static let command = "\"$HOME/.agenthands/hook.sh\""
    /// Seconds before Claude Code gives up on the hook. It normally takes milliseconds.
    public static let timeoutSeconds = 5

    /// Adds our hook to every handled event, keeping everything else as it was.
    /// Running it twice gives the same result.
    public static func installing(into settings: [String: Any]) -> [String: Any] {
        var result = removing(from: settings)
        var hooks = result["hooks"] as? [String: Any] ?? [:]
        for event in SessionMachine.handledEvents {
            var groups = hooks[event] as? [Any] ?? []
            groups.append([
                "hooks": [[
                    "type": "command",
                    "command": command,
                    "timeout": timeoutSeconds,
                ] as [String: Any]],
            ] as [String: Any])
            hooks[event] = groups
        }
        result["hooks"] = hooks
        return result
    }

    /// Removes only our hook entries. Other hooks and settings are left alone.
    public static func removing(from settings: [String: Any]) -> [String: Any] {
        var result = settings
        guard var hooks = result["hooks"] as? [String: Any] else { return result }
        for (event, value) in hooks {
            guard let groups = value as? [Any] else { continue }
            let kept: [Any] = groups.compactMap { group in
                guard var dict = group as? [String: Any], let inner = dict["hooks"] as? [Any] else { return group }
                let remaining = inner.filter { !isOurs($0) }
                if remaining.isEmpty { return nil }
                dict["hooks"] = remaining
                return dict
            }
            hooks[event] = kept.isEmpty ? nil : kept
        }
        result["hooks"] = hooks.isEmpty ? nil : hooks
        return result
    }

    /// True if our hook is registered for every handled event.
    public static func isInstalled(in settings: [String: Any]) -> Bool {
        guard let hooks = settings["hooks"] as? [String: Any] else { return false }
        return SessionMachine.handledEvents.allSatisfy { event in
            let groups = hooks[event] as? [Any] ?? []
            return groups.contains { group in
                ((group as? [String: Any])?["hooks"] as? [Any] ?? []).contains(where: isOurs)
            }
        }
    }

    private static func isOurs(_ hook: Any) -> Bool {
        ((hook as? [String: Any])?["command"] as? String)?.contains(marker) == true
    }

    /// The script written to ~/.agenthands/hook.sh.
    /// Records which event fired in which session, never prompts or tool contents.
    /// Always exits 0 with no output, so it can never change what Claude does.
    public static let script = #"""
    #!/bin/bash
    # Agent Seer status hook. Installed by Agent Seer. To remove it, run:
    #   "/Applications/Agent Seer.app/Contents/MacOS/AgentSeer" --uninstall-hooks
    # Records WHICH event happened in a Claude Code session, never what was said.
    # Always exits 0 and prints nothing, so it can't change what Claude does.
    input=$(cat)
    field() { /usr/bin/plutil -extract "$1" raw -o - - <<<"$input" 2>/dev/null; }

    sid=$(field session_id)
    [[ "$sid" =~ ^[A-Za-z0-9_-]+$ ]] || exit 0
    event=$(field hook_event_name)
    [[ "$event" =~ ^[A-Za-z]+$ ]] || exit 0

    extra=""
    if [[ "$event" == "Notification" ]]; then
      type=$(field notification_type)
      [[ "$type" =~ ^[a-z_]+$ ]] && extra=",\"type\":\"$type\""
    fi
    # JSON-escape a value: backslashes, quotes, control characters.
    esc() { local v=${1//\\/\\\\}; v=${v//\"/\\\"}; tr -d '\000-\037' <<<"$v"; }
    cwd=$(esc "$(field cwd)")
    # The session's title (as shown in Claude / the terminal title), when the event has one.
    title=$(field session_title)
    [[ -n "$title" ]] && extra="$extra,\"title\":\"$(esc "$title")\""

    dir="$HOME/.agenthands/sessions"
    mkdir -p "$dir"
    printf '{"t":%s,"event":"%s","pid":%s,"cwd":"%s"%s}\n' \
      "$(/bin/date +%s)" "$event" "$PPID" "$cwd" "$extra" >> "$dir/$sid.jsonl"
    exit 0

    """#
}
