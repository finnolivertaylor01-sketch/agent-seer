import ServiceManagement

/// Opening Agent Seer when you log in (System Settings > General > Login Items).
@MainActor
enum LoginItem {
    static var isOn: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            print("[login item]", error)
        }
    }

    /// On by default, once: after that it's whatever you chose in the menu.
    static func turnOnOnFirstLaunch() {
        let key = "loginItemOffered"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        set(true)
    }
}
