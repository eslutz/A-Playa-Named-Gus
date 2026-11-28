#if (os(iOS) || os(watchOS)) && canImport(WatchConnectivity)
    import Foundation

    /// An offer identifies the account the phone can approve. Authentication secrets
    /// stay between the Watch and Jellyfin.
    struct WatchLinkOffer: Codable, Equatable, Sendable {
        static let contextKey = "watchLinkOffer"

        let id: UUID
        let server: ServerConnection
        let userID: String
    }

    struct WatchLinkRequest: Codable, Equatable, Sendable {
        static let contextKey = "watchLinkRequest"
        static let lifetime: TimeInterval = 5 * 60

        let id: UUID
        let offerID: UUID
        let code: String
        let createdAt: Date
        var isCancelled = false

        func isValid(at now: Date) -> Bool {
            let age = now.timeIntervalSince(createdAt)
            return !isCancelled && age >= -30 && age <= Self.lifetime
                && code.utf8.count == 6 && code.utf8.allSatisfy { (48 ... 57).contains($0) }
        }
    }
#endif

#if os(iOS) && canImport(WatchConnectivity)
    import Observation
    import OSLog
    import SwiftUI
    import WatchConnectivity

    @MainActor @Observable
    final class WatchSessionRelay: NSObject, WCSessionDelegate {
        static let shared = WatchSessionRelay()

        private let logger = Logger(subsystem: Logger.subsystem, category: "WatchRelay")
        private var offer: WatchLinkOffer?
        private weak var offeredSession: SessionStore?
        private var lastRequest: WatchLinkRequest?
        private var expiryTask: Task<Void, Never>?
        private var approvalTask: Task<Void, Never>?

        private(set) var pendingRequest: WatchLinkRequest?
        private(set) var approvalFailed = false

        func activate() {
            guard WCSession.isSupported() else { return }
            WCSession.default.delegate = self
            WCSession.default.activate()
        }

        func publishOffer(for session: SessionStore) {
            guard WCSession.isSupported(), session.isActive else { return }
            if offeredSession !== session {
                discardOffer()
                offeredSession = session
                offer = WatchLinkOffer(id: UUID(), server: session.server, userID: session.user.id)
                session.onInvalidation(of: self) { [weak session] relay in
                    if relay.offeredSession === session {
                        relay.discardOffer()
                    }
                }
            }
            if WCSession.default.activationState == .activated {
                sendOffer()
            } else if WCSession.default.activationState == .notActivated {
                activate()
            }
        }

        func cancelApproval(server: ServerConnection, user: StoredUser) {
            guard offer?.server.id == server.id, offer?.userID == user.id else { return }
            discardOffer()
        }

        func decline() {
            pendingRequest = nil
            expiryTask?.cancel()
            expiryTask = nil
        }

        func dismissFailure() {
            approvalFailed = false
        }

        func approve(_ request: WatchLinkRequest) {
            guard let session = offeredSession, isCurrent(request, session: session) else {
                decline()
                return
            }
            decline()
            approvalTask = Task { [weak self, weak session] in
                guard let self, let session else { return }
                await session.profile.refreshQuickConnectAvailability()
                guard isCurrent(request, session: session) else { return }
                let result = await session.profile.authorizeQuickConnect(code: request.code)
                guard isCurrent(request, session: session) else { return }
                approvalFailed = result != .authorized
            }
        }

        private func isCurrent(_ request: WatchLinkRequest, session: SessionStore) -> Bool {
            !Task.isCancelled && offeredSession === session && session.isActive
                && lastRequest == request && offer?.id == request.offerID && request.isValid(at: Date())
        }

        private func receive(_ request: WatchLinkRequest) {
            guard let offer, offeredSession?.isActive == true, request.offerID == offer.id else { return }
            if request.isCancelled {
                guard lastRequest.map({ $0.id == request.id || $0.createdAt < request.createdAt }) ?? true else { return }
                lastRequest = request
                decline()
                approvalTask?.cancel()
                return
            }
            guard request.isValid(at: Date()),
                  lastRequest.map({ $0.id != request.id && $0.createdAt < request.createdAt }) ?? true else { return }
            lastRequest = request
            approvalTask?.cancel()
            approvalFailed = false
            decline()
            pendingRequest = request
            let remaining = max(0, WatchLinkRequest.lifetime - Date().timeIntervalSince(request.createdAt))
            expiryTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(remaining))
                guard !Task.isCancelled, self?.pendingRequest?.id == request.id else { return }
                self?.decline()
            }
        }

        private func discardOffer() {
            decline()
            approvalTask?.cancel()
            approvalTask = nil
            approvalFailed = false
            lastRequest = nil
            offer = nil
            offeredSession = nil
            sendOffer()
        }

        private func sendOffer() {
            guard WCSession.isSupported(), WCSession.default.activationState == .activated,
                  WCSession.default.isPaired, WCSession.default.isWatchAppInstalled else { return }
            let data = offer.flatMap { try? JSONEncoder().encode($0) }
            let payload: [String: Any] = data.map { [WatchLinkOffer.contextKey: $0] } ?? [:]
            do {
                try WCSession.default.updateApplicationContext(payload)
            } catch {
                logger.info("Watch setup availability could not be sent")
            }
        }

        /// Explicit user request only. WatchConnectivity queues it for reconnection.
        @discardableResult
        func requestDiagnostics() -> Bool {
            guard WCSession.isSupported(), WCSession.default.activationState == .activated,
                  WCSession.default.isPaired, WCSession.default.isWatchAppInstalled else { return false }
            let session = WCSession.default
            for transfer in session.outstandingUserInfoTransfers where transfer.userInfo["requestDiagnostics"] as? Bool == true {
                transfer.cancel()
            }
            session.transferUserInfo(["requestDiagnostics": true])
            return true
        }

        nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
            guard let data = applicationContext["diagnosticSnapshot"] as? Data else { return }
            WatchDiagnosticSnapshotStore.shared.receive(data)
        }

        nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
            receiveRequestEnvelope(message)
        }

        nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
            receiveRequestEnvelope(userInfo)
        }

        private nonisolated func receiveRequestEnvelope(_ payload: [String: Any]) {
            guard let data = payload[WatchLinkRequest.contextKey] as? Data,
                  let request = try? JSONDecoder().decode(WatchLinkRequest.self, from: data) else { return }
            Task { @MainActor [weak self] in
                self?.receive(request)
            }
        }

        nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: (any Error)?) {
            guard activationState == .activated else { return }
            if let data = session.receivedApplicationContext["diagnosticSnapshot"] as? Data {
                WatchDiagnosticSnapshotStore.shared.receive(data)
            }
            Task { @MainActor [weak self] in
                self?.sendOffer()
            }
        }

        nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
            Task { @MainActor [weak self] in
                self?.sendOffer()
            }
        }

        nonisolated func sessionDidBecomeInactive(_ session: WCSession) {
            Task { @MainActor [weak self] in
                guard let self else { return }
                // The outgoing Watch's requests must not carry over to the
                // next active Watch on a phone with multiple pairings.
                let signedIn = offeredSession
                discardOffer()
                if let signedIn {
                    publishOffer(for: signedIn)
                }
            }
        }

        nonisolated func sessionDidDeactivate(_ session: WCSession) {
            session.activate()
        }
    }

    extension View {
        func gusWatchLinkApproval(appModel: AppModel) -> some View {
            modifier(WatchLinkApprovalModifier(appModel: appModel))
        }
    }

    private struct WatchLinkApprovalModifier: ViewModifier {
        let appModel: AppModel
        private let relay = WatchSessionRelay.shared

        func body(content: Content) -> some View {
            content
                .task { relay.activate() }
                .alert(
                    "Approve Apple Watch?",
                    isPresented: Binding(get: { relay.pendingRequest != nil }, set: {
                        if !$0 {
                            relay.decline()
                        }
                    }),
                    presenting: relay.pendingRequest,
                    actions: { request in
                        Button("Approve") { relay.approve(request) }
                        Button("Cancel", role: .cancel) { relay.decline() }
                    },
                    message: { request in
                        if let name = appModel.currentSession?.user.name {
                            Text("Allow Apple Watch to sign in as \(name) with code \(Text(request.code).speechSpellsOutCharacters())?")
                        }
                    }
                )
                .alert(
                    "Couldn’t Link Apple Watch",
                    isPresented: Binding(get: { relay.approvalFailed }, set: {
                        if !$0 {
                            relay.dismissFailure()
                        }
                    })
                ) {
                    Button("OK", role: .cancel) { relay.dismissFailure() }
                } message: {
                    Text("Start a new request in Gus on Apple Watch and try again.")
                }
        }
    }
#endif
