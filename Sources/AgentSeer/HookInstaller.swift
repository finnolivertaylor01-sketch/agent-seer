import AgentSeerCore
import Foundation

/// Writes ~/.agenthands/hook.sh and registers it in ~/.claude/settings.json.
/// Keeps every other setting and hook. Backs settings.json up before each change.
enum HookInstaller {
    enum Failure: Error, CustomStringConvertible {
        case unreadableSettings(String)
        var description: String {
            switch self {
            case .unreadableSettings(let why): "Couldn't read ~/.claude/settings.json: \(why). Nothing was changed."
            }
        }
    }

    private static let home = FileManager.default.homeDirectoryForCurrentUser
    static let settingsURL = home.appendingPathComponent(".claude/settings.json")
    static let backupURL = home.appendingPathComponent(".claude/settings.json.agenthands-backup")
    static let scriptURL = home.appendingPathComponent(".agenthands/hook.sh")

    static func isInstalled() -> Bool {
        guard let settings = try? readSettings() else { return false }
        return HookSettings.isInstalled(in: settings)
            && FileManager.default.isExecutableFile(atPath: scriptURL.path)
    }

    static func install() throws {
        let settings = try readSettings()
        let fm = FileManager.default
        try fm.createDirectory(at: scriptURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try HookSettings.script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
        try writeSettings(HookSettings.installing(into: settings))
    }

    /// Removes our hook entries and the script. Session files are left for the app to clear.
    static func uninstall() throws {
        let settings = try readSettings()
        try writeSettings(HookSettings.removing(from: settings))
        try? FileManager.default.removeItem(at: scriptURL)
    }

    private static func readSettings() throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: settingsURL.path) else { return [:] }
        do {
            let data = try Data(contentsOf: settingsURL)
            if data.isEmpty { return [:] }
            guard let dict = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw Failure.unreadableSettings("it isn't a JSON object")
            }
            return dict
        } catch let failure as Failure {
            throw failure
        } catch {
            throw Failure.unreadableSettings(error.localizedDescription)
        }
    }

    private static func writeSettings(_ settings: [String: Any]) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: settingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: settingsURL.path) {
            try? fm.removeItem(at: backupURL)
            try fm.copyItem(at: settingsURL, to: backupURL)
        }
        let data = try JSONSerialization.data(
            withJSONObject: settings,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        try data.write(to: settingsURL, options: .atomic)
    }
}
