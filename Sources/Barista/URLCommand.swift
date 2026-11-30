import Foundation

/// `barista://` links, so scripts and agents can drive holds:
///
///     open -g "barista://hold?minutes=60"   # hold for an hour
///     open -g "barista://hold"              # hold until released
///     open -g "barista://release"           # end the hold
///     open -g "barista://pause?minutes=30"  # pause; no minutes = until resume
///     open -g "barista://resume"
///     open -g "barista://screen?on=1"       # keep the screen on too (on=0 to stop)
///     open "barista://settings"             # open the settings window
///     open "barista://open"                 # open the popover
///     open -g "barista://test-notification" # send a sample notification
enum URLCommand: Equatable {
    case hold(minutes: Int?)
    case release
    case pause(minutes: Int?)
    case resume
    case screen(on: Bool)
    case settings
    case open
    case testNotification

    init?(_ url: URL) {
        guard url.scheme?.lowercased() == "barista",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        // barista://hold puts "hold" in the host; barista:hold puts it in the path.
        let verb = (components.host ?? components.path).lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        func value(_ name: String) -> String? {
            components.queryItems?.first { $0.name == name }?.value
        }
        let minutes: Int?? = value("minutes").map { Int($0).flatMap { $0 > 0 ? $0 : nil } }
        if case .some(.none) = minutes { return nil }   // minutes given but not a positive number
        switch verb {
        case "hold": self = .hold(minutes: minutes ?? nil)
        case "release": self = .release
        case "pause": self = .pause(minutes: minutes ?? nil)
        case "resume": self = .resume
        case "settings": self = .settings
        case "open": self = .open
        case "test-notification": self = .testNotification
        case "screen":
            guard let on = value("on") else { return nil }
            self = .screen(on: ["1", "true", "on", "yes"].contains(on.lowercased()))
        default: return nil
        }
    }
}

extension AppModel {
    func perform(_ command: URLCommand) {
        switch command {
        case .hold(let minutes): pin(minutes: minutes)
        case .release: clearPin()
        case .pause(let minutes): rest(minutes: minutes)
        case .resume: resume()
        case .screen(let on): setScreenOn(on)
        case .settings: NotificationCenter.default.post(name: .baristaOpenSettings, object: nil)
        case .open: NotificationCenter.default.post(name: .baristaOpenPopover, object: nil)
        case .testNotification: sendTestNotification()
        }
    }
}

extension Notification.Name {
    /// Opens the settings window (AppDelegate listens), from the popover's
    /// gear button and from `barista://settings`.
    static let baristaOpenSettings = Notification.Name("BaristaOpenSettings")
    static let baristaOpenPopover = Notification.Name("BaristaOpenPopover")
    /// The popover's content changed height on its own ("N more").
    static let baristaPopoverLayoutChanged = Notification.Name("BaristaPopoverLayoutChanged")
}
