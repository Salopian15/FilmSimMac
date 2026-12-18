import Foundation
import Sparkle

/// Checks the GitHub releases feed (SUFeedURL in Info.plist) for new versions.
/// Only runs inside a built FilmSim.app, not from `swift run`.
@MainActor
final class Updater {
    static let shared = Updater()
    let controller: SPUStandardUpdaterController?

    private init() {
        let hasFeed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil
        controller = hasFeed ? SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil) : nil
    }

    var available: Bool { controller != nil }
    func checkForUpdates() { controller?.checkForUpdates(nil) }
}
