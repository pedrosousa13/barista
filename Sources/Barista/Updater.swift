import Foundation
import Sparkle

/// In-app updates through Sparkle. The feed is
/// https://barista.pedrosousa.me/appcast.xml (SUFeedURL in Info.plist), and
/// every update must be signed with the EdDSA key whose public half is
/// SUPublicEDKey. Homebrew installs update the same way; `brew upgrade` also
/// works, because each release bumps the cask.
@MainActor
final class Updater: ObservableObject {
    private let controller: SPUStandardUpdaterController
    @Published private(set) var automaticallyChecks: Bool

    init() {
        // Screenshot runs never check for updates.
        controller = SPUStandardUpdaterController(startingUpdater: !DemoMode.enabled, updaterDelegate: nil, userDriverDelegate: nil)
        automaticallyChecks = controller.updater.automaticallyChecksForUpdates
    }

    var canCheck: Bool { controller.updater.canCheckForUpdates }

    func checkForUpdates() {
        SettingsWindowController.activateApp()
        controller.checkForUpdates(nil)
    }

    func setAutomaticallyChecks(_ on: Bool) {
        controller.updater.automaticallyChecksForUpdates = on
        automaticallyChecks = on
    }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }
}
