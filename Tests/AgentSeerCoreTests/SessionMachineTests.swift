import Foundation
import Testing
@testable import AgentSeerCore

@Suite struct SessionMachineTests {
    private func run(_ events: [HookEvent]) -> Session {
        SessionMachine.replay(id: "s1", events: events)
    }

    @Test func fullHappyPath() {
        var s = Session(id: "s1")
        s = SessionMachine.apply(HookEvent(event: "SessionStart", cwd: "/tmp/proj"), to: s)
        #expect(s.state == .idle && !s.ended)
        s = SessionMachine.apply(HookEvent(event: "UserPromptSubmit"), to: s)
        #expect(s.state == .working)
        s = SessionMachine.apply(HookEvent(event: "PreToolUse"), to: s)
        #expect(s.state == .working)
        s = SessionMachine.apply(HookEvent(event: "PermissionRequest"), to: s)
        #expect(s.state == .needsInput)
        s = SessionMachine.apply(HookEvent(event: "PostToolUse"), to: s)
        #expect(s.state == .working)
        s = SessionMachine.apply(HookEvent(event: "Stop"), to: s)
        #expect(s.state == .finished)
        s = SessionMachine.apply(HookEvent(event: "SessionEnd"), to: s)
        #expect(s.ended)
        #expect(s.folderName == "proj")
    }

    @Test(arguments: ["permission_prompt", "elicitation_dialog", "elicitation_url_dialog", "agent_needs_input"])
    func blockingNotificationsNeedInput(type: String) {
        let s = run([HookEvent(event: "PreToolUse"), HookEvent(event: "Notification", type: type)])
        #expect(s.state == .needsInput)
    }

    @Test func otherNotificationsChangeNothing() {
        for type in ["auth_success", "agent_completed", "plugin_notification", "something_new"] {
            let s = run([HookEvent(event: "PreToolUse"), HookEvent(event: "Notification", type: type)])
            #expect(s.state == .working)
        }
    }

    @Test func idlePromptAfterFinishedStaysFinished() {
        let s = run([HookEvent(event: "Stop"), HookEvent(event: "Notification", type: "idle_prompt")])
        #expect(s.state == .finished)
    }

    @Test func idlePromptAfterInterruptCountsAsFinished() {
        // Esc: no Stop hook, Claude just sits at the prompt.
        let s = run([HookEvent(event: "PreToolUse"), HookEvent(event: "Notification", type: "idle_prompt")])
        #expect(s.state == .finished)
    }

    @Test func apiFailureIsError() {
        let s = run([HookEvent(event: "UserPromptSubmit"), HookEvent(event: "StopFailure")])
        #expect(s.state == .error)
    }

    @Test func toolFailureIsStillWorking() {
        let s = run([HookEvent(event: "PreToolUse"), HookEvent(event: "PostToolUseFailure")])
        #expect(s.state == .working)
    }

    @Test func newPromptClearsErrorAndFinished() {
        #expect(run([HookEvent(event: "StopFailure"), HookEvent(event: "UserPromptSubmit")]).state == .working)
        #expect(run([HookEvent(event: "Stop"), HookEvent(event: "UserPromptSubmit")]).state == .working)
    }

    @Test func activityAfterEndReopens() {
        let s = run([HookEvent(event: "SessionEnd"), HookEvent(event: "SessionStart")])
        #expect(!s.ended)
    }

    @Test func remembersPidAndIgnoresLaunchd() {
        let s = run([HookEvent(event: "PreToolUse", pid: 4242), HookEvent(event: "Stop", pid: 1)])
        #expect(s.pid == 4242)
    }

    @Test func parsesJsonlSkippingJunk() {
        let text = """
        {"t":1,"event":"SessionStart","pid":10,"cwd":"/a b/c"}
        not json
        {"t":2,"event":"Notification","pid":10,"cwd":"","type":"permission_prompt"}

        """
        let events = SessionMachine.parse(jsonl: text)
        #expect(events.count == 2)
        #expect(events[0].cwd == "/a b/c")
        #expect(events[1].type == "permission_prompt")
    }
}

@Suite struct HookSettingsTests {
    private let existing: [String: Any] = [
        "hooks": [
            "Stop": [["hooks": [["type": "command", "command": "osascript -e done"]]]],
        ],
        "enabledPlugins": ["x": true],
    ]

    @Test func installKeepsOtherHooksAndSettings() throws {
        let result = HookSettings.installing(into: existing)
        #expect(HookSettings.isInstalled(in: result))
        let hooks = try #require(result["hooks"] as? [String: Any])
        #expect(Set(hooks.keys) == Set(SessionMachine.handledEvents))
        let stop = try #require(hooks["Stop"] as? [[String: Any]])
        #expect(stop.count == 2)
        #expect(((stop[0]["hooks"] as? [[String: Any]])?.first?["command"] as? String) == "osascript -e done")
        #expect((result["enabledPlugins"] as? [String: Bool]) == ["x": true])
    }

    @Test func installIsIdempotent() throws {
        let once = HookSettings.installing(into: existing)
        let twice = HookSettings.installing(into: once)
        let a = try JSONSerialization.data(withJSONObject: once, options: .sortedKeys)
        let b = try JSONSerialization.data(withJSONObject: twice, options: .sortedKeys)
        #expect(a == b)
    }

    @Test func removeRestoresOriginal() throws {
        let removed = HookSettings.removing(from: HookSettings.installing(into: existing))
        #expect(!HookSettings.isInstalled(in: removed))
        let a = try JSONSerialization.data(withJSONObject: removed, options: .sortedKeys)
        let b = try JSONSerialization.data(withJSONObject: existing, options: .sortedKeys)
        #expect(a == b)
    }

    @Test func removeFromEmptyDropsHooksKey() {
        let removed = HookSettings.removing(from: HookSettings.installing(into: [:]))
        #expect(removed.isEmpty)
    }
}

/// Runs the real hook script against a throwaway HOME.
@Suite struct HookScriptTests {
    private func runHook(_ json: String, home: URL) throws -> (status: Int32, stdout: String) {
        let script = home.appendingPathComponent("hook.sh")
        try HookSettings.script.write(to: script, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [script.path]
        process.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin"]
        let stdin = Pipe(), stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        try process.run()
        stdin.fileHandleForWriting.write(Data(json.utf8))
        try stdin.fileHandleForWriting.close()
        process.waitUntilExit()
        let out = String(decoding: stdout.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return (process.terminationStatus, out)
    }

    private func tempHome() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ah-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func writesOneSafeLinePerEvent() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }

        let r1 = try runHook(#"{"session_id":"abc-123","hook_event_name":"PreToolUse","cwd":"/Users/me/My \"Proj\"","tool_input":{"command":"secret stuff"}}"#, home: home)
        let r2 = try runHook(#"{"session_id":"abc-123","hook_event_name":"Notification","notification_type":"permission_prompt","message":"hi","cwd":"/x","session_title":"My \"quoted\" title"}"#, home: home)
        #expect(r1 == (0, "") && r2 == (0, ""))

        let file = home.appendingPathComponent(".agenthands/sessions/abc-123.jsonl")
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(!text.contains("secret"))
        #expect(!text.contains("hi"))
        let events = SessionMachine.parse(jsonl: text)
        #expect(events.map(\.event) == ["PreToolUse", "Notification"])
        #expect(events[0].cwd == #"/Users/me/My "Proj""#)
        #expect(events[1].type == "permission_prompt")
        #expect(events[1].title == #"My "quoted" title"#)
        #expect(events[0].title == nil)
        #expect((events[0].pid ?? 0) > 1)
        #expect(SessionMachine.replay(id: "abc-123", events: events).state == .needsInput)
    }

    @Test func rejectsUnsafeSessionIds() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let r = try runHook(#"{"session_id":"../../evil","hook_event_name":"Stop"}"#, home: home)
        #expect(r == (0, ""))
        let dir = home.appendingPathComponent(".agenthands/sessions")
        #expect(!FileManager.default.fileExists(atPath: dir.path))
    }

    @Test func survivesGarbageInput() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(try runHook("not json at all", home: home) == (0, ""))
    }
}

@Suite struct ViewedSessionTests {
    private func s(_ id: String, _ title: String?) -> Session {
        var session = Session(id: id)
        session.title = title
        return session
    }

    @Test func claudeWindowTitleIsTheSessionOnScreen() {
        let hosted = [s("a", "agent build"), s("b", "Liquid metal editor")]
        #expect(ViewedSession.match(windowTitle: "agent build", hosted: hosted) == ["a"])
        #expect(ViewedSession.match(windowTitle: "Liquid Metal Editor", hosted: hosted) == ["b"])
    }

    @Test func chatOrUnknownTitleHidesNothing() {
        let hosted = [s("a", "agent build"), s("b", nil)]
        #expect(ViewedSession.match(windowTitle: "Claude", hosted: hosted).isEmpty)
        #expect(ViewedSession.match(windowTitle: nil, hosted: hosted).isEmpty)
        #expect(ViewedSession.match(windowTitle: "", hosted: hosted).isEmpty)
    }

    @Test func terminalTitlesWithSymbolsAndExtras() {
        let hosted = [s("a", "agent build"), s("b", "fix login bug")]
        #expect(ViewedSession.match(windowTitle: "✳ Agent build", hosted: hosted) == ["a"])
        #expect(ViewedSession.match(windowTitle: "⠂ fix login bug — claude — 80×24", hosted: hosted) == ["b"])
    }

    @Test func tooShortTitlesNeverMatch() {
        #expect(ViewedSession.match(windowTitle: "a b", hosted: [s("a", "a")]).isEmpty)
    }

    @Test func titleIsRememberedFromEvents() {
        let session = SessionMachine.replay(id: "x", events: [
            HookEvent(event: "SessionStart"),
            HookEvent(event: "UserPromptSubmit", title: "agent build"),
            HookEvent(event: "PreToolUse"),
        ])
        #expect(session.title == "agent build")
    }
}

@Suite struct LastOpenedTests {
    private func s(_ id: String, _ state: AgentState) -> Session {
        var session = Session(id: id)
        session.state = state
        return session
    }

    @Test(arguments: [AgentState.working, .idle])
    func calmLastOpenedSessionHides(state: AgentState) {
        let hosted = [s("a", state), s("b", .working)]
        #expect(ViewedSession.lastOpened("a", hosted: hosted) == ["a"])
    }

    @Test(arguments: [AgentState.finished, .needsInput, .error])
    func importantMomentsAlwaysShow(state: AgentState) {
        #expect(ViewedSession.lastOpened("a", hosted: [s("a", state)]).isEmpty)
    }

    @Test func onlySessionsHostedByTheFrontApp() {
        // Last opened in Claude, but you're in a terminal (or it isn't running here).
        #expect(ViewedSession.lastOpened("a", hosted: [s("b", .working)]).isEmpty)
        #expect(ViewedSession.lastOpened(nil, hosted: [s("a", .working)]).isEmpty)
    }
}
