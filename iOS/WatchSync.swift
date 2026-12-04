import Foundation
import WatchConnectivity

/// Hands the feed URL and token to the watch app, so nobody types a URL on a watch. The latest pair waits until a
/// paired watch with the app is there, then goes as the application context (the watch gets the newest on launch).
final class WatchSync: NSObject, WCSessionDelegate {
    static let shared = WatchSync()

    private var pending: [String: Any]?

    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(url: String, token: String) {
        pending = ["feedURL": url, "feedToken": token]
        push()
    }

    private func push() {
        let session = WCSession.default
        guard let context = pending, session.activationState == .activated, session.isPaired,
              session.isWatchAppInstalled else { return }
        do {
            try session.updateApplicationContext(context)
        } catch {
            NSLog("FactoryBar: sending the feed to the watch: \(error.localizedDescription)")
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        push()
    }

    func sessionWatchStateDidChange(_ session: WCSession) {
        push()
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    /// After a switch to another watch, activate again for the new one.
    func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }
}
