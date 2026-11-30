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
enum URLCommand: Equatable {
    case hold(minutes: Int?)
    case release
    case pause(minutes: Int?)
    case resume
    case screen(on: Bool)
    case settings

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
        }
    }
}

extension Notification.Name {
    /// Asks the always-present menu bar label to open the settings window,
    /// for callers without SwiftUI's openWindow (the URL handler).
    static let baristaOpenSettings = Notification.Name("BaristaOpenSettings")
}
