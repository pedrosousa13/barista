import AppKit
import UserNotifications
import BaristaCore

protocol AgentNotifying {
    func agentFinished(_ session: AgentSession)
    /// Asks macOS for permission; `allowed` reports the answer on the main queue.
    func requestPermission(_ allowed: @escaping (Bool) -> Void)
    func sendTest(_ allowed: @escaping (Bool) -> Void)
}

/// Posts "waiting for you" notifications through Notification Center.
/// Clicking one brings forward the app the session runs in.
final class SystemNotifier: NSObject, AgentNotifying, UNUserNotificationCenterDelegate {
    private lazy var center: UNUserNotificationCenter = {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        return center
    }()

    /// Notification Center needs a real app bundle; `swift test` and
    /// `swift run` have none and would crash on first use.
    private var available: Bool { Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app" }

    func requestPermission(_ allowed: @escaping (Bool) -> Void) {
        guard available else { return }
        center.requestAuthorization(options: [.alert, .sound]) { granted, error in
            if let error { NSLog("Barista: notification permission failed: \(error)") }
            DispatchQueue.main.async { allowed(granted) }
        }
    }

    /// A sample, so people can see notifications reach them.
    func sendTest(_ allowed: @escaping (Bool) -> Void) {
        guard available else { return }
        center.requestAuthorization(options: [.alert, .sound]) { [weak self] granted, error in
            if let error { NSLog("Barista: notification permission failed: \(error)") }
            DispatchQueue.main.async { allowed(granted) }
            guard granted, let self else { return }
            let content = UNMutableNotificationContent()
            content.title = "Claude Code is waiting for you"
            content.body = "This is a test from Barista. Real ones name the session and its app."
            content.sound = .default
            self.center.add(UNNotificationRequest(identifier: "test.\(UUID().uuidString)", content: content, trigger: nil))
        }
    }

    func agentFinished(_ session: AgentSession) {
        guard available else { return }
        let content = UNMutableNotificationContent()
        content.title = "\(session.displayName) is waiting for you"
        let name = session.title?.isEmpty == false ? session.title! : session.folderLabel
        content.body = [name, session.host].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · ")
        content.sound = .default
        content.threadIdentifier = session.ruleID
        var info: [String: String] = [:]
        if let path = session.hostBundlePath { info["hostBundlePath"] = path }
        if !session.folder.isEmpty { info["folder"] = session.folder }
        content.userInfo = info
        let request = UNNotificationRequest(identifier: "finished.\(session.pid)", content: content, trigger: nil)
        center.add(request) { error in
            if let error { NSLog("Barista: notification failed: \(error)") }
        }
    }

    // Show the banner even while the popover makes Barista the active app.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        DispatchQueue.main.async {
            SessionOpener.open(hostBundlePath: info["hostBundlePath"] as? String,
                               folder: info["folder"] as? String ?? "")
        }
        completionHandler()
    }
}

enum SessionOpener {
    /// Bring forward the app a session runs in, else show its folder.
    static func open(hostBundlePath: String?, folder: String) {
        if let path = hostBundlePath {
            let url = URL(fileURLWithPath: path)
            if let running = NSWorkspace.shared.runningApplications.first(where: { $0.bundleURL == url }) {
                running.activate()
            } else {
                NSWorkspace.shared.openApplication(at: url, configuration: .init())
            }
        } else if !folder.isEmpty {
            NSWorkspace.shared.open(URL(fileURLWithPath: folder, isDirectory: true))
        }
    }
}
