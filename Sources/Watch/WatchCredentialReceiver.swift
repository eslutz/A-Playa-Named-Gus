#if canImport(WatchConnectivity)
    import Foundation
    import Observation
    import OSLog
    import WatchConnectivity

    @MainActor @Observable
    final class WatchCredentialReceiver: NSObject, WCSessionDelegate {
        static let shared = WatchCredentialReceiver()

        private let logger = Logger(subsystem: Logger.subsystem, category: "WatchRelay")
        private(set) var offer: WatchLinkOffer?

        func activate() {
            guard WCSession.isSupported() else { return }
            WCSession.default.delegate = self
            WCSession.default.activate()
        }

        func send(_ request: WatchLinkRequest) -> Bool {
            guard WCSession.isSupported(), WCSession.default.activationState == .activated,
                  WCSession.default.isCompanionAppInstalled,
                  let data = try? JSONEncoder().encode(request) else { return false }
            let session = WCSession.default
            if session.isReachable {
                session.sendMessage([WatchLinkRequest.contextKey: data], replyHandler: nil) { _ in
                    Task { @MainActor in
                        let session = WCSession.default
                        guard session.activationState == .activated, session.isCompanionAppInstalled else { return }
                        session.transferUserInfo([WatchLinkRequest.contextKey: data])
                    }
                }
            } else {
                session.transferUserInfo([WatchLinkRequest.contextKey: data])
            }
            return true
        }

        nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: (any Error)?) {
            Task { @MainActor [weak self] in self?.readOffer() }
        }

        nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
            Task { @MainActor [weak self] in self?.readOffer() }
        }

        /// Each direction has its own latest application context.
        nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
            guard userInfo["requestDiagnostics"] as? Bool == true else { return }
            Task { @MainActor [weak self] in self?.replyWithDiagnostics() }
        }

        private func readOffer() {
            let session = WCSession.default
            guard session.activationState == .activated, session.isCompanionAppInstalled,
                  let data = session.receivedApplicationContext[WatchLinkOffer.contextKey] as? Data
            else {
                offer = nil
                return
            }
            offer = try? JSONDecoder().decode(WatchLinkOffer.self, from: data)
        }

        private func replyWithDiagnostics() {
            guard let data = try? WatchDiagnosticSnapshot.capture().encoded() else { return }
            do {
                try WCSession.default.updateApplicationContext(["diagnosticSnapshot": data])
            } catch {
                logger.error("Watch diagnostic snapshot could not be queued")
            }
        }
    }
#endif
